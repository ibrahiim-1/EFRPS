"""Tested Step 3A decisions, unchanged; contract checked by the bridge."""
from dataclasses import dataclass
from collections import deque, Counter
import numpy as np

SMOOTHING_WINDOW = 5

HAR70_LABELS = {0: 'WALKING', 1: 'WALKING_UPSTAIRS', 2: 'WALKING_DOWNSTAIRS', 3: 'SITTING', 4: 'STANDING', 5: 'LAYING', 6: 'SHUFFLING'}

UCI_LABELS = {0: 'WALKING', 1: 'WALKING_UPSTAIRS', 2: 'WALKING_DOWNSTAIRS', 3: 'SITTING', 4: 'STANDING', 5: 'LAYING'}

LOCOMOTION_CLASSES = {'WALKING', 'WALKING_UPSTAIRS', 'WALKING_DOWNSTAIRS'}

@dataclass
class PossibleFallEvent:
    event_id: str
    started_at_s: float
    last_positive_at_s: float
    peak_fall_probability: float
    positive_window_count: int = 1
    status: str = 'POSSIBLE_FALL'
    ended_at_s: float | None = None

class FallEventAggregator:

    def __init__(self, threshold, merge_gap_seconds):
        self.threshold = float(threshold)
        self.merge_gap_seconds = float(merge_gap_seconds)
        self.events = []
        self.current_event = None
        self.event_counter = 0
        self.last_input_time = None

    def _next_event_id(self):
        self.event_counter += 1
        return f'PFE_{self.event_counter:04d}'

    def process(self, timestamp_s, probability):
        timestamp_s = float(timestamp_s)
        probability = float(probability)
        if self.last_input_time is not None and timestamp_s < self.last_input_time:
            raise ValueError('SisFall timestamps must be monotonic.')
        self.last_input_time = timestamp_s
        if not np.isfinite(probability):
            raise ValueError('Fall probability is NaN/Inf.')
        if not 0.0 <= probability <= 1.0:
            raise ValueError('Fall probability must be in [0,1].')
        if probability < self.threshold:
            return {'timestamp_s': timestamp_s, 'probability': probability, 'positive': False, 'action': 'NON_FALL_WINDOW', 'event_id': None}
        create_new_event = False
        if self.current_event is None:
            create_new_event = True
        else:
            gap = timestamp_s - self.current_event.last_positive_at_s
            if gap > self.merge_gap_seconds:
                self.current_event.ended_at_s = self.current_event.last_positive_at_s
                create_new_event = True
        if create_new_event:
            event = PossibleFallEvent(event_id=self._next_event_id(), started_at_s=timestamp_s, last_positive_at_s=timestamp_s, peak_fall_probability=probability)
            self.events.append(event)
            self.current_event = event
            return {'timestamp_s': timestamp_s, 'probability': probability, 'positive': True, 'action': 'NEW_POSSIBLE_FALL_EVENT', 'event_id': event.event_id}
        self.current_event.last_positive_at_s = timestamp_s
        self.current_event.positive_window_count += 1
        self.current_event.peak_fall_probability = max(self.current_event.peak_fall_probability, probability)
        return {'timestamp_s': timestamp_s, 'probability': probability, 'positive': True, 'action': 'MERGED_WITH_EXISTING_EVENT', 'event_id': self.current_event.event_id}

    def finalize(self, current_time_s):
        if self.current_event is None:
            return
        gap = float(current_time_s) - self.current_event.last_positive_at_s
        if gap > self.merge_gap_seconds:
            self.current_event.ended_at_s = self.current_event.last_positive_at_s
            self.current_event = None

class ActivitySmoother:

    def __init__(self, labels, window_size=5):
        self.labels = dict(labels)
        self.num_classes = len(labels)
        self.window_size = int(window_size)
        self.buffer = deque(maxlen=self.window_size)

    def process(self, probabilities):
        probabilities = np.asarray(probabilities, dtype=np.float64)
        if probabilities.shape != (self.num_classes,):
            raise ValueError(f'Expected probability vector shape ({self.num_classes},), received {probabilities.shape}')
        if not np.isfinite(probabilities).all():
            raise ValueError('Activity probabilities contain NaN/Inf.')
        raw_class_id = int(np.argmax(probabilities))
        raw_class_name = self.labels[raw_class_id]
        self.buffer.append({'class_id': raw_class_id, 'probabilities': probabilities.copy()})
        if len(self.buffer) < self.window_size:
            return {'raw_class': raw_class_name, 'raw_class_id': raw_class_id, 'smoothed_class': None, 'smoothed_class_id': None, 'buffer_size': len(self.buffer), 'ready': False}
        class_ids = [item['class_id'] for item in self.buffer]
        vote_counts = Counter(class_ids)
        highest_vote_count = max(vote_counts.values())
        tied_classes = [class_id for class_id, count in vote_counts.items() if count == highest_vote_count]
        if len(tied_classes) == 1:
            chosen_class = tied_classes[0]
            tie_break_used = False
        else:
            stacked_probabilities = np.stack([item['probabilities'] for item in self.buffer], axis=0)
            mean_probabilities = stacked_probabilities.mean(axis=0)
            chosen_class = max(tied_classes, key=lambda class_id: mean_probabilities[class_id])
            tie_break_used = True
        return {'raw_class': raw_class_name, 'raw_class_id': raw_class_id, 'smoothed_class': self.labels[chosen_class], 'smoothed_class_id': chosen_class, 'buffer_size': len(self.buffer), 'votes': {self.labels[class_id]: int(count) for class_id, count in vote_counts.items()}, 'tie_break_used': tie_break_used, 'ready': True}

    def recent_raw_classes(self):
        return [self.labels[item['class_id']] for item in self.buffer]

class ActivityStateTracker:

    def __init__(self, confirmation_count=2):
        self.confirmation_count = int(confirmation_count)
        self.current_state = None
        self.candidate_state = None
        self.candidate_count = 0

    def process(self, smoothed_class):
        if smoothed_class is None:
            return {'stable_activity': self.current_state, 'changed': False, 'candidate': self.candidate_state, 'candidate_count': self.candidate_count}
        if smoothed_class == self.current_state:
            self.candidate_state = None
            self.candidate_count = 0
            return {'stable_activity': self.current_state, 'changed': False, 'candidate': None, 'candidate_count': 0}
        if smoothed_class == self.candidate_state:
            self.candidate_count += 1
        else:
            self.candidate_state = smoothed_class
            self.candidate_count = 1
        if self.candidate_count >= self.confirmation_count:
            previous_state = self.current_state
            self.current_state = self.candidate_state
            self.candidate_state = None
            self.candidate_count = 0
            return {'stable_activity': self.current_state, 'changed': True, 'previous_activity': previous_state, 'candidate': None, 'candidate_count': 0}
        return {'stable_activity': self.current_state, 'changed': False, 'candidate': self.candidate_state, 'candidate_count': self.candidate_count}

def persistent_shuffling_decision(har70_smoother, latest_uci_smoothed_class):
    har_recent = har70_smoother.recent_raw_classes()
    if len(har_recent) < SMOOTHING_WINDOW:
        return {'persistent_shuffling': False, 'reason': 'HAR70_HISTORY_NOT_READY'}
    shuffle_count = har_recent.count('SHUFFLING')
    har_requirement_met = shuffle_count >= 3
    uci_context_valid = latest_uci_smoothed_class in LOCOMOTION_CLASSES
    persistent = har_requirement_met and uci_context_valid
    return {'persistent_shuffling': persistent, 'har70_shuffling_votes': shuffle_count, 'har70_requirement_met': har_requirement_met, 'uci_smoothed_context': latest_uci_smoothed_class, 'uci_locomotion_context': uci_context_valid}
