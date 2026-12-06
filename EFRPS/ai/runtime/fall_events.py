"""Extracted from the tested Step 3D notebook; V1 behavior preserved."""
from dataclasses import dataclass
from datetime import datetime
from typing import Optional

STATUS_POSSIBLE_FALL = 'POSSIBLE_FALL'

STATUS_DISMISSED = 'DISMISSED'

STATUS_EMERGENCY_USER = 'EMERGENCY_USER_REQUESTED'

STATUS_EMERGENCY_NO_RESPONSE = 'EMERGENCY_NO_RESPONSE'

SERIOUS_STATUSES = {STATUS_EMERGENCY_USER, STATUS_EMERGENCY_NO_RESPONSE}

FINAL_STATUSES = {STATUS_DISMISSED, STATUS_EMERGENCY_USER, STATUS_EMERGENCY_NO_RESPONSE}

@dataclass
class ConfirmableFallEvent:
    event_id: str
    started_at: datetime
    peak_fall_probability: float | None
    positive_window_count: int | None
    status: str = STATUS_POSSIBLE_FALL
    resolved_at: Optional[datetime] = None
    confirmation_result: Optional[str] = None

class FallConfirmationEngine:

    def resolve(self, event, action, resolved_at):
        if event.status in FINAL_STATUSES:
            raise ValueError(f'{event.event_id} already resolved.')
        if event.status != STATUS_POSSIBLE_FALL:
            raise ValueError('Only POSSIBLE_FALL events can be resolved.')
        if resolved_at < event.started_at:
            raise ValueError('Resolution cannot precede event.')
        action = str(action).upper()
        if action == 'IM_OK':
            event.status = STATUS_DISMISSED
            event.confirmation_result = 'IM_OK'
        elif action == 'CALL_FOR_HELP':
            event.status = STATUS_EMERGENCY_USER
            event.confirmation_result = 'CALL_FOR_HELP'
        elif action == 'NO_RESPONSE':
            event.status = STATUS_EMERGENCY_NO_RESPONSE
            event.confirmation_result = 'NO_RESPONSE'
        else:
            raise ValueError('Use IM_OK, CALL_FOR_HELP, or NO_RESPONSE.')
        event.resolved_at = resolved_at
        return event
