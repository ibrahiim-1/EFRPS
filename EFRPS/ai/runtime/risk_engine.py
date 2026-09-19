"""Extracted from the tested Step 3D notebook; V1 behavior preserved."""
from .fall_events import SERIOUS_STATUSES, STATUS_DISMISSED

def recent_serious_event_score(events, now):
    ages_hours = []
    for event in events:
        if event.status not in SERIOUS_STATUSES:
            continue
        event_time = event.resolved_at if event.resolved_at is not None else event.started_at
        age_hours = (now - event_time).total_seconds() / 3600.0
        if age_hours >= 0 and age_hours <= 168:
            ages_hours.append(age_hours)
    if not ages_hours:
        return {'points': 0, 'most_recent_age_hours': None, 'serious_events_7d': 0}
    most_recent = min(ages_hours)
    if most_recent <= 24:
        points = 40
    elif most_recent <= 72:
        points = 30
    else:
        points = 20
    return {'points': points, 'most_recent_age_hours': round(float(most_recent), 6), 'serious_events_7d': len(ages_hours)}

def dismissed_possible_fall_score(events, now):
    count = 0
    for event in events:
        if event.status != STATUS_DISMISSED:
            continue
        event_time = event.resolved_at if event.resolved_at is not None else event.started_at
        age_hours = (now - event_time).total_seconds() / 3600.0
        if age_hours >= 0 and age_hours <= 24:
            count += 1
    if count == 0:
        points = 0
    elif count == 1:
        points = 3
    elif count == 2:
        points = 6
    elif count == 3:
        points = 10
    else:
        points = 15
    return {'points': points, 'dismissed_possible_falls_24h': count}

def shuffling_score(persistent_count, locomotion_count):
    persistent_count = int(persistent_count)
    locomotion_count = int(locomotion_count)
    if locomotion_count < 0:
        raise ValueError('locomotion_count cannot be negative.')
    if persistent_count < 0:
        raise ValueError('persistent_count cannot be negative.')
    if persistent_count > locomotion_count:
        raise ValueError('Persistent shuffling cannot exceed locomotion observations.')
    if locomotion_count == 0:
        return {'points': 0, 'ratio': None, 'available': False}
    ratio = persistent_count / locomotion_count
    ratio = round(ratio, 12)
    if ratio < 0.05:
        points = 0
    elif ratio < 0.1:
        points = 5
    elif ratio < 0.2:
        points = 10
    elif ratio <= 0.35:
        points = 18
    else:
        points = 25
    return {'points': points, 'ratio': float(ratio), 'available': True}

def mobility_decline_score(current_active_ratio, baseline_active_ratio, valid_baseline_days):
    if valid_baseline_days < 3:
        return {'points': 0, 'available': False, 'decline_ratio': None, 'reason': 'BASELINE_NOT_ESTABLISHED'}
    if current_active_ratio is None:
        return {'points': 0, 'available': False, 'decline_ratio': None, 'reason': 'CURRENT_ACTIVITY_UNAVAILABLE'}
    if baseline_active_ratio is None:
        return {'points': 0, 'available': False, 'decline_ratio': None, 'reason': 'BASELINE_UNAVAILABLE'}
    current_active_ratio = float(current_active_ratio)
    baseline_active_ratio = float(baseline_active_ratio)
    if baseline_active_ratio <= 0:
        return {'points': 0, 'available': False, 'decline_ratio': None, 'reason': 'BASELINE_TOO_LOW'}
    decline = (baseline_active_ratio - current_active_ratio) / baseline_active_ratio
    decline = max(0.0, decline)
    decline = round(decline, 12)
    if decline < 0.1:
        points = 0
    elif decline < 0.2:
        points = 5
    elif decline < 0.35:
        points = 10
    elif decline <= 0.5:
        points = 15
    else:
        points = 20
    return {'points': points, 'available': True, 'decline_ratio': float(decline), 'reason': None}

class EFRPSRiskEngine:

    def calculate(self, *, events, now, persistent_shuffling_observations, locomotion_observations, current_active_ratio, baseline_active_ratio, valid_baseline_days):
        serious = recent_serious_event_score(events, now)
        possible_falls = dismissed_possible_fall_score(events, now)
        shuffling = shuffling_score(persistent_shuffling_observations, locomotion_observations)
        mobility = mobility_decline_score(current_active_ratio, baseline_active_ratio, valid_baseline_days)
        raw_score = int(serious['points'] + shuffling['points'] + possible_falls['points'] + mobility['points'])
        final_score = raw_score
        overrides = []
        most_recent_age = serious['most_recent_age_hours']
        if most_recent_age is not None and most_recent_age <= 24 and (final_score < 60):
            final_score = 60
            overrides.append('SERIOUS_EVENT_WITHIN_24H_MINIMUM_60')
        if serious['serious_events_7d'] >= 2 and final_score < 80:
            final_score = 80
            overrides.append('TWO_OR_MORE_SERIOUS_EVENTS_7D_MINIMUM_80')
        if final_score <= 29:
            risk_level = 'LOW'
        elif final_score <= 59:
            risk_level = 'MODERATE'
        else:
            risk_level = 'HIGH'
        reasons = []
        if serious['points'] > 0:
            age = serious['most_recent_age_hours']
            if age <= 24:
                reasons.append('A serious fall-related emergency occurred within the last 24 hours.')
            elif age <= 72:
                reasons.append('A serious fall-related emergency occurred within the last 3 days.')
            else:
                reasons.append('A serious fall-related emergency occurred within the last 7 days.')
        dismissed_count = possible_falls['dismissed_possible_falls_24h']
        if dismissed_count > 0:
            reasons.append(f'{dismissed_count} dismissed Possible Fall Event(s) occurred within the last 24 hours.')
        if shuffling['available'] and shuffling['points'] > 0:
            reasons.append(f"Persistent shuffling was observed during {shuffling['ratio'] * 100:.1f}% of recent locomotion observations.")
        if mobility['available'] and mobility['points'] > 0:
            reasons.append(f"Active mobility decreased by {mobility['decline_ratio'] * 100:.1f}% relative to the personal baseline.")
        if not mobility['available']:
            reasons.append('Personal mobility-decline scoring is currently unavailable.')
        if len(reasons) == 0:
            reasons.append('No meaningful recent fall-related or mobility risk indicators were detected.')
        return {'raw_score': raw_score, 'final_score': int(final_score), 'risk_level': risk_level, 'components': {'recent_serious_fall_event': {'points': serious['points'], 'maximum': 40, 'most_recent_age_hours': serious['most_recent_age_hours'], 'serious_events_7d': serious['serious_events_7d']}, 'persistent_shuffling': {'points': shuffling['points'], 'maximum': 25, 'ratio': shuffling['ratio'], 'available': shuffling['available']}, 'possible_fall_frequency': {'points': possible_falls['points'], 'maximum': 15, 'dismissed_events_24h': possible_falls['dismissed_possible_falls_24h']}, 'mobility_decline': {'points': mobility['points'], 'maximum': 20, 'decline_ratio': mobility['decline_ratio'], 'available': mobility['available']}}, 'safety_overrides': overrides, 'reasons': reasons}
