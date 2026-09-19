"""Extracted from the tested Step 3D notebook; V1 behavior preserved."""
from dataclasses import dataclass
from datetime import datetime, date, time, timedelta
from collections import defaultdict
from typing import Optional
import numpy as np

VALID_ACTIVITIES = {'WALKING', 'WALKING_UPSTAIRS', 'WALKING_DOWNSTAIRS', 'SITTING', 'STANDING', 'LAYING', 'SHUFFLING'}

ACTIVE_MOBILITY_CLASSES = {'WALKING', 'WALKING_UPSTAIRS', 'WALKING_DOWNSTAIRS'}

WAKING_ELIGIBLE_CLASSES = {'WALKING', 'WALKING_UPSTAIRS', 'WALKING_DOWNSTAIRS', 'SITTING', 'STANDING', 'SHUFFLING'}

MIN_VALID_WAKING_HOURS_PER_DAY = 4.0

MIN_BASELINE_VALID_DAYS = 3

PREFERRED_BASELINE_VALID_DAYS = 7

@dataclass
class ActivitySegment:
    activity: str
    start_time: datetime
    end_time: datetime
    source: str = 'EFRPS_DECISION_LAYER'

    @property
    def duration_seconds(self):
        return (self.end_time - self.start_time).total_seconds()

@dataclass
class DailyActivitySummary:
    date: str
    total_monitored_seconds: float
    waking_eligible_seconds: float
    active_mobility_seconds: float
    walking_seconds: float
    upstairs_seconds: float
    downstairs_seconds: float
    sitting_seconds: float
    standing_seconds: float
    laying_seconds: float
    shuffling_seconds: float
    active_mobility_ratio: Optional[float]
    valid_for_baseline: bool

class ActivityHistoryEngine:

    def __init__(self, min_valid_waking_hours=MIN_VALID_WAKING_HOURS_PER_DAY):
        self.min_valid_waking_hours = float(min_valid_waking_hours)
        self.segments = []

    def add_segment(self, segment):
        if not isinstance(segment, ActivitySegment):
            raise TypeError('segment must be ActivitySegment.')
        if segment.activity not in VALID_ACTIVITIES:
            raise ValueError(f'Unknown activity: {segment.activity}')
        if segment.end_time <= segment.start_time:
            raise ValueError('Activity segment must have positive duration.')
        if self.segments:
            previous = self.segments[-1]
            if segment.start_time < previous.end_time:
                raise ValueError('Activity-history segments overlap.')
        self.segments.append(segment)

    @staticmethod
    def split_segment_by_day(segment):
        parts = []
        cursor = segment.start_time
        while cursor < segment.end_time:
            next_midnight = datetime.combine(cursor.date() + timedelta(days=1), time.min)
            part_end = min(next_midnight, segment.end_time)
            parts.append({'date': cursor.date(), 'activity': segment.activity, 'duration_seconds': float((part_end - cursor).total_seconds())})
            cursor = part_end
        return parts

    def _daily_accumulator(self):
        daily = defaultdict(lambda: defaultdict(float))
        for segment in self.segments:
            for part in self.split_segment_by_day(segment):
                daily[part['date']][part['activity']] += part['duration_seconds']
        return daily

    def available_dates(self):
        return sorted(self._daily_accumulator().keys())

    def daily_summary(self, target_date):
        if isinstance(target_date, str):
            target_date = date.fromisoformat(target_date)
        daily = self._daily_accumulator()
        values = daily.get(target_date, {})
        walking = float(values.get('WALKING', 0.0))
        upstairs = float(values.get('WALKING_UPSTAIRS', 0.0))
        downstairs = float(values.get('WALKING_DOWNSTAIRS', 0.0))
        sitting = float(values.get('SITTING', 0.0))
        standing = float(values.get('STANDING', 0.0))
        laying = float(values.get('LAYING', 0.0))
        shuffling = float(values.get('SHUFFLING', 0.0))
        active_seconds = walking + upstairs + downstairs
        waking_seconds = active_seconds + sitting + standing + shuffling
        total_seconds = waking_seconds + laying
        if waking_seconds > 0:
            active_ratio = active_seconds / waking_seconds
            active_ratio = round(float(active_ratio), 12)
        else:
            active_ratio = None
        valid = bool(waking_seconds >= self.min_valid_waking_hours * 3600.0)
        return DailyActivitySummary(date=target_date.isoformat(), total_monitored_seconds=total_seconds, waking_eligible_seconds=waking_seconds, active_mobility_seconds=active_seconds, walking_seconds=walking, upstairs_seconds=upstairs, downstairs_seconds=downstairs, sitting_seconds=sitting, standing_seconds=standing, laying_seconds=laying, shuffling_seconds=shuffling, active_mobility_ratio=active_ratio, valid_for_baseline=valid)

    def baseline_before(self, target_date):
        if isinstance(target_date, str):
            target_date = date.fromisoformat(target_date)
        previous_dates = [d for d in self.available_dates() if d < target_date]
        previous_dates = sorted(previous_dates, reverse=True)
        summaries = []
        for day in previous_dates:
            summary = self.daily_summary(day)
            if not summary.valid_for_baseline:
                continue
            if summary.active_mobility_ratio is None:
                continue
            summaries.append(summary)
            if len(summaries) >= PREFERRED_BASELINE_VALID_DAYS:
                break
        count = len(summaries)
        ratios = [summary.active_mobility_ratio for summary in summaries]
        if count < MIN_BASELINE_VALID_DAYS:
            return {'available': False, 'baseline_active_ratio': None, 'valid_days_count': count, 'days_used': [summary.date for summary in summaries], 'ratios_used': ratios}
        baseline = float(np.median(np.asarray(ratios, dtype=np.float64)))
        baseline = round(baseline, 12)
        return {'available': True, 'baseline_active_ratio': baseline, 'valid_days_count': count, 'days_used': [summary.date for summary in summaries], 'ratios_used': ratios}

    def mobility_risk_inputs(self, target_date):
        current = self.daily_summary(target_date)
        baseline = self.baseline_before(target_date)
        current_ratio = current.active_mobility_ratio if current.valid_for_baseline else None
        return {'current_active_ratio': current_ratio, 'baseline_active_ratio': baseline['baseline_active_ratio'], 'valid_baseline_days': baseline['valid_days_count'], 'current_day_valid': current.valid_for_baseline, 'current_day_waking_hours': round(current.waking_eligible_seconds / 3600.0, 4), 'baseline_available': baseline['available'], 'baseline_days_used': baseline['days_used']}
