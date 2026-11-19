"""Confirmed HAR70+ labels and UTC daily totals for the local BLE demo."""
from collections import defaultdict
from datetime import datetime, time, timedelta
from statistics import median

from ..activity_history import (ACTIVE_MOBILITY_CLASSES, WAKING_ELIGIBLE_CLASSES,
                               MIN_VALID_WAKING_HOURS_PER_DAY, MIN_BASELINE_VALID_DAYS)
from ..output_decisions import ActivitySmoother, ActivityStateTracker, HAR70_LABELS
from .storage import WriteOp


class WearableActivity:
    def __init__(self):
        self.pending = []
        self.reset()

    def reset(self):
        self.smoother = ActivitySmoother(HAR70_LABELS, 5)
        self.tracker = ActivityStateTracker(2)
        self.previous = None

    def observe(self, stamp, probabilities):
        state = self.tracker.current_state
        if state and self.previous:
            self.pending.append((self.previous, stamp, state))
        result = self.smoother.process(probabilities)
        self.tracker.process(result['smoothed_class'])
        self.previous = stamp


def activity_root(uid, link=None):
    return f'relationships/{link}/bleActivityDays' if link else f'patients/{uid}/bleActivityDays'


def activity_writes(storage, uid, link, intervals=(), dismissal=None):
    days = defaultdict(list)
    for start, end, label in intervals:
        while start < end:
            stop = min(end, datetime.combine(start.date() + timedelta(days=1), time.min))
            days[start.date()].append((start, stop, label))
            start = stop
    if dismissal is not None:
        days[dismissal.date()]
    ops = []
    for scope in (None, link):
        for day, rows in days.items():
            path = f'{activity_root(uid, scope)}/{day.isoformat()}'
            doc = storage.get(path)
            data = dict(doc.data) if doc else {'patientId': uid, 'seconds': {}, 'dismissals': []}
            totals = dict(data['seconds'])
            cursor = datetime.fromisoformat(data['observedAt']) if data.get('observedAt') else None
            for start, end, label in rows:
                if cursor:
                    start = max(start, cursor)
                if start < end:
                    totals[label] = totals.get(label, 0) + (end-start).total_seconds()
                    cursor = end
                    data.update(lastActivity=label, observedAt=end.isoformat())
            data['seconds'] = totals
            if dismissal is not None and day == dismissal.date():
                data['dismissals'] = sorted(set([*data['dismissals'], dismissal.isoformat()]))
            if doc is None or doc.data != data:
                ops.append(WriteOp(path, data, require_absent=doc is None,
                                   expected_version=doc.version if doc else None))
    return ops


def activity_days(storage, uid, now, link):
    days = {}
    for offset in range(14):
        day = now.date() - timedelta(days=offset)
        doc = storage.get(f'{activity_root(uid, link)}/{day.isoformat()}')
        if doc and doc.data.get('patientId') == uid:
            days[day] = doc.data
    return days


def mobility_inputs(days, today):
    def ratio(day):
        totals = days.get(day, {}).get('seconds', {})
        waking = sum(totals.get(label, 0) for label in WAKING_ELIGIBLE_CLASSES)
        if waking >= MIN_VALID_WAKING_HOURS_PER_DAY * 3600:
            return sum(totals.get(label, 0) for label in ACTIVE_MOBILITY_CLASSES) / waking
    prior = [value for offset in range(1, 8)
             if (value := ratio(today - timedelta(days=offset))) is not None]
    baseline = median(prior) if len(prior) >= MIN_BASELINE_VALID_DAYS else None
    return dict(current_active_ratio=ratio(today), baseline_active_ratio=baseline, valid_baseline_days=len(prior))
