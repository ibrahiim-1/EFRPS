"""Connect timestamped model probabilities to the tested patient engine.

Inputs are already preprocessed model outputs for synchronized activity windows.
The adapter never fits scalers, changes thresholds, or processes dataset Test data.
"""
from dataclasses import asdict
from datetime import datetime, timedelta
import copy
import numpy as np

from .runtime_contract import load_runtime_contract
from .patient_decision_engine import EFRPSPatientDecisionEngine
from .output_decisions import (
    FallEventAggregator, PossibleFallEvent, ActivitySmoother,
    ActivityStateTracker, HAR70_LABELS, UCI_LABELS, LOCOMOTION_CLASSES,
    persistent_shuffling_decision,
)


def probabilities(values, size):
    """Validate probabilities without renormalizing or altering their values."""
    values = np.asarray(values, dtype=np.float64)
    if values.shape == (1, size):
        values = values[0]
    if values.shape != (size,) or not np.isfinite(values).all():
        raise ValueError(f'Expected {size} finite model probabilities.')
    if (values < 0).any() or (values > 1).any():
        raise ValueError('Model probabilities must be in [0,1].')
    if size > 1 and not np.isclose(values.sum(), 1.0, atol=1e-5, rtol=0):
        raise ValueError('Activity probabilities must sum to one.')
    return values


class ModelOutputBridge:
    """One patient and one chronological output stream per instance.

    `mode='replay'` explicitly allows prepared UCI outputs for offline verification.
    Default live mode rejects paired activity until the physical mapping is locked.
    """

    def __init__(self, patient, *, contract=None, mode='live'):
        if mode not in ('live', 'replay'):
            raise ValueError('mode must be live or replay.')
        self.patient = patient
        self.contract = copy.deepcopy(contract if contract is not None else load_runtime_contract())
        self.mode = mode
        decision = self.contract['activity_decision_layer']
        if (decision['rolling_prediction_count'] != 5 or
                decision['segment_change_confirmation'] != 2 or
                decision['primary_smoothing'] != 'majority_vote' or
                decision['tie_breaker'] != 'highest_mean_probability_among_tied_classes' or
                decision['persistent_shuffling']['har70plus_requirement'] != 'at_least_3_of_latest_5_predictions_are_SHUFFLING' or
                decision['persistent_shuffling']['uci_context_required'] is not True or
                set(decision['persistent_shuffling']['accepted_uci_context']) != LOCOMOTION_CLASSES):
            raise ValueError('Activity contract differs from tested Step 3A behavior.')
        for key, labels in [('har70plus', HAR70_LABELS), ('uci_har', UCI_LABELS)]:
            if {int(k): v for k, v in self.contract[key]['labels'].items()} != labels:
                raise ValueError(f'{key} class order differs from tested Step 3A.')
        fall = self.contract['sisfall']['decision']
        self.falls = FallEventAggregator(fall['fall_probability_threshold'], fall['event_merge_gap_seconds'])
        # Avoid overwriting historical events when attaching to a reloaded patient.
        self.falls.event_counter = max([0] + [int(e.event_id[4:]) for e in patient.events
                                            if e.event_id.startswith('PFE_') and e.event_id[4:].isdigit()])
        self.epoch = None
        self.last_fall_time = None
        self.last_activity_time = None
        self._reset_activity()

    def _reset_activity(self):
        self.har = ActivitySmoother(HAR70_LABELS, 5)
        self.uci = ActivitySmoother(UCI_LABELS, 5)
        self.tracker = ActivityStateTracker(2)
        self.segment_cursor = None

    @staticmethod
    def _timestamp(timestamp, previous):
        if not isinstance(timestamp, datetime) or timestamp.tzinfo is not None:
            raise ValueError('Use consistent naive datetime timestamps, as in Step 3D.')
        if previous is not None and timestamp <= previous:
            raise ValueError('Prediction timestamps must strictly increase per stream.')

    def process_fall(self, timestamp, probability):
        self._timestamp(timestamp, self.last_fall_time)
        probability = float(probabilities(np.asarray(probability).reshape(-1), 1)[0])
        if self.epoch is None:
            self.epoch = timestamp
        result = self.falls.process((timestamp - self.epoch).total_seconds(), probability)
        self.last_fall_time = timestamp
        if result['positive']:
            aggregate = self.falls.current_event
            if result['action'] == 'NEW_POSSIBLE_FALL_EVENT':
                self.patient.create_possible_fall_event(
                    event_id=aggregate.event_id,
                    started_at=self.epoch + timedelta(seconds=aggregate.started_at_s),
                    peak_probability=aggregate.peak_fall_probability,
                    positive_window_count=aggregate.positive_window_count,
                )
            else:
                event = next(e for e in self.patient.events if e.event_id == aggregate.event_id)
                event.peak_fall_probability = aggregate.peak_fall_probability
                event.positive_window_count = aggregate.positive_window_count
                # A merged window updates evidence, never undoes a user's resolution.
        return {**result, 'snapshot': self.patient.calculate_risk(timestamp)}

    def process_activity(self, timestamp, har70_probabilities, uci_probabilities, *, continuous_window=False):
        self._timestamp(timestamp, self.last_activity_time)
        if self.mode == 'live' and self.contract['uci_har']['axis_mapping']['status'] != 'LOCKED':
            raise RuntimeError('Live UCI HAR requires confirmed physical Y/Z mapping in the contract.')
        har_probs = probabilities(har70_probabilities, 7)
        uci_probs = probabilities(uci_probabilities, 6)
        # Inputs must represent the same 50 Hz window. A missed output breaks history.
        interval = self.contract['har70plus']['prediction_interval_seconds']
        if not continuous_window and self.last_activity_time is not None and (timestamp - self.last_activity_time).total_seconds() > interval + 1e-6:
            self._reset_activity()
        # Credit only elapsed classified time, never overlapping 2.56-second windows.
        if self.segment_cursor is not None and timestamp > self.segment_cursor:
            self.patient.add_activity_segment(self.tracker.current_state, self.segment_cursor, timestamp)
        har_result = self.har.process(har_probs)
        uci_result = self.uci.process(uci_probs)
        state = self.tracker.process(har_result['smoothed_class'])
        shuffle = persistent_shuffling_decision(self.har, uci_result['smoothed_class'])
        if har_result['ready'] and uci_result['ready']:
            # UCI locomotion is the context required by the locked shuffling rule.
            self.patient.add_shuffling_observation(
                timestamp, locomotion_observation=uci_result['smoothed_class'] in LOCOMOTION_CLASSES,
                persistent_shuffling=shuffle['persistent_shuffling'],
            )
        self.segment_cursor = timestamp if state['stable_activity'] is not None else None
        self.last_activity_time = timestamp
        return {'har70plus': har_result, 'uci_har': uci_result, 'activity': state, 'shuffling': shuffle}

    def stream_gap(self):
        """Call on upstream invalidation. Keep fall/emergency and patient history."""
        self._reset_activity()

    def export_state(self):
        """Separate bridge envelope; the existing patient JSON schema is unchanged."""
        def buffer(smoother):
            return [{'class_id': x['class_id'], 'probabilities': x['probabilities'].tolist()}
                    for x in smoother.buffer]
        return {
            'version': 1, 'mode': self.mode, 'contract': self.contract,
            'patient': self.patient.export_state(),
            'epoch': self.epoch.isoformat() if self.epoch else None,
            'last_fall_time': self.last_fall_time.isoformat() if self.last_fall_time else None,
            'last_activity_time': self.last_activity_time.isoformat() if self.last_activity_time else None,
            'segment_cursor': self.segment_cursor.isoformat() if self.segment_cursor else None,
            'fall_events': [asdict(e) for e in self.falls.events],
            'fall_current_id': self.falls.current_event.event_id if self.falls.current_event else None,
            'fall_counter': self.falls.event_counter, 'fall_last_input_time': self.falls.last_input_time,
            'har_buffer': buffer(self.har), 'uci_buffer': buffer(self.uci),
            'tracker': dict(vars(self.tracker)),
        }

    @classmethod
    def from_state(cls, state, *, contract=None):
        if state['version'] != 1:
            raise ValueError('Unsupported bridge-state version.')
        contract = contract if contract is not None else load_runtime_contract()
        if state['contract'] != contract:
            raise ValueError('Saved bridge contract differs from the runtime contract.')
        result = cls(EFRPSPatientDecisionEngine.from_state(state['patient']), contract=contract, mode=state['mode'])
        for name in ('epoch', 'last_fall_time', 'last_activity_time', 'segment_cursor'):
            setattr(result, name, datetime.fromisoformat(state[name]) if state[name] else None)
        result.falls.events = [PossibleFallEvent(**e) for e in state['fall_events']]
        result.falls.current_event = next((e for e in result.falls.events if e.event_id == state['fall_current_id']), None)
        result.falls.event_counter = state['fall_counter']
        result.falls.last_input_time = state['fall_last_input_time']
        for smoother, key in [(result.har, 'har_buffer'), (result.uci, 'uci_buffer')]:
            for item in state[key]:
                smoother.buffer.append({'class_id': item['class_id'], 'probabilities': np.asarray(item['probabilities'], dtype=np.float64)})
        vars(result.tracker).update(state['tracker'])
        return result
