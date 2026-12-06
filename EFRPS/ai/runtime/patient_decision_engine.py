"""Extracted from the tested Step 3D notebook; V1 behavior preserved."""
from dataclasses import dataclass
from datetime import datetime
from .activity_history import ActivityHistoryEngine, ActivitySegment
from .fall_events import ConfirmableFallEvent, FallConfirmationEngine
from .risk_engine import EFRPSRiskEngine

@dataclass
class ShufflingObservation:
    timestamp: datetime
    locomotion_observation: bool
    persistent_shuffling: bool

class EFRPSPatientDecisionEngine:

    def __init__(self, patient_id):
        self.patient_id = str(patient_id)
        self.activity_history = ActivityHistoryEngine()
        self.events = []
        self.shuffling_observations = []
        self.confirmation_engine = FallConfirmationEngine()
        self.risk_engine = EFRPSRiskEngine()

    def add_activity_segment(self, activity, start_time, end_time):
        segment = ActivitySegment(activity=activity, start_time=start_time, end_time=end_time)
        self.activity_history.add_segment(segment)
        return segment

    def add_shuffling_observation(self, timestamp, *, locomotion_observation, persistent_shuffling):
        locomotion_observation = bool(locomotion_observation)
        persistent_shuffling = bool(persistent_shuffling)
        if persistent_shuffling and (not locomotion_observation):
            raise ValueError('Persistent shuffling requires a locomotion observation.')
        observation = ShufflingObservation(timestamp=timestamp, locomotion_observation=locomotion_observation, persistent_shuffling=persistent_shuffling)
        self.shuffling_observations.append(observation)
        return observation

    def create_possible_fall_event(self, *, event_id, started_at, peak_probability, positive_window_count):
        if not 0.0 <= peak_probability <= 1.0:
            raise ValueError('peak_probability must be in [0,1].')
        if positive_window_count < 1:
            raise ValueError('positive_window_count must be >= 1.')
        return self._add_possible_event(event_id, started_at, float(peak_probability), int(positive_window_count))

    def create_possible_bench_impact_event(self, *, event_id, started_at):
        return self._add_possible_event(event_id, started_at, None, None)

    def _add_possible_event(self, event_id, started_at, peak, positive_count):
        if any(event.event_id == event_id for event in self.events):
            raise ValueError(f'Duplicate event ID: {event_id}')
        event = ConfirmableFallEvent(event_id, started_at, peak, positive_count)
        self.events.append(event)
        return event

    def resolve_fall_event(self, event_id, action, resolved_at):
        matching = [event for event in self.events if event.event_id == event_id]
        if len(matching) != 1:
            raise ValueError(f'Could not uniquely find event {event_id}.')
        return self.confirmation_engine.resolve(matching[0], action, resolved_at)

    def recent_shuffling_summary(self, now):
        locomotion_count = 0
        persistent_count = 0
        for observation in self.shuffling_observations:
            age_hours = (now - observation.timestamp).total_seconds() / 3600.0
            if not 0 <= age_hours <= 24:
                continue
            if observation.locomotion_observation:
                locomotion_count += 1
            if observation.persistent_shuffling:
                persistent_count += 1
        return {'locomotion_observations_24h': locomotion_count, 'persistent_shuffling_observations_24h': persistent_count}

    def calculate_risk(self, now):
        mobility_inputs = self.activity_history.mobility_risk_inputs(now.date())
        shuffle_inputs = self.recent_shuffling_summary(now)
        result = self.risk_engine.calculate(events=self.events, now=now, persistent_shuffling_observations=shuffle_inputs['persistent_shuffling_observations_24h'], locomotion_observations=shuffle_inputs['locomotion_observations_24h'], current_active_ratio=mobility_inputs['current_active_ratio'], baseline_active_ratio=mobility_inputs['baseline_active_ratio'], valid_baseline_days=mobility_inputs['valid_baseline_days'])
        return {'patient_id': self.patient_id, 'calculated_at': now.isoformat(), 'risk': result, 'mobility_inputs': mobility_inputs, 'shuffling_inputs': shuffle_inputs, 'total_fall_events': len(self.events)}

    def export_state(self):
        return {'patient_id': self.patient_id, 'activity_segments': [{'activity': segment.activity, 'start_time': segment.start_time.isoformat(), 'end_time': segment.end_time.isoformat(), 'source': segment.source} for segment in self.activity_history.segments], 'fall_events': [{'event_id': event.event_id, 'started_at': event.started_at.isoformat(), 'peak_fall_probability': event.peak_fall_probability, 'positive_window_count': event.positive_window_count, 'status': event.status, 'resolved_at': event.resolved_at.isoformat() if event.resolved_at is not None else None, 'confirmation_result': event.confirmation_result} for event in self.events], 'shuffling_observations': [{'timestamp': observation.timestamp.isoformat(), 'locomotion_observation': observation.locomotion_observation, 'persistent_shuffling': observation.persistent_shuffling} for observation in self.shuffling_observations]}

    @classmethod
    def from_state(cls, state):
        engine = cls(patient_id=state['patient_id'])
        for item in state['activity_segments']:
            engine.add_activity_segment(activity=item['activity'], start_time=datetime.fromisoformat(item['start_time']), end_time=datetime.fromisoformat(item['end_time']))
        for item in state['fall_events']:
            peak, positive_count = item['peak_fall_probability'], item['positive_window_count']
            event = ConfirmableFallEvent(event_id=item['event_id'], started_at=datetime.fromisoformat(item['started_at']),
                peak_fall_probability=None if peak is None else float(peak),
                positive_window_count=None if positive_count is None else int(positive_count),
                status=item['status'], resolved_at=datetime.fromisoformat(item['resolved_at']) if item['resolved_at'] is not None else None,
                confirmation_result=item['confirmation_result'])
            engine.events.append(event)
        for item in state['shuffling_observations']:
            engine.add_shuffling_observation(timestamp=datetime.fromisoformat(item['timestamp']), locomotion_observation=item['locomotion_observation'], persistent_shuffling=item['persistent_shuffling'])
        return engine
