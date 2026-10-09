"""Naive occurrence-timestamp helpers for record projections."""

from __future__ import annotations

import re
from datetime import datetime

# Canonical naive form with optional fractional seconds (up to microseconds).
_NAIVE_TS_RE = re.compile(
    r'^'
    r'(?P<y>\d{4})-(?P<m>\d{2})-(?P<d>\d{2})'
    r'T'
    r'(?P<H>\d{2}):(?P<M>\d{2}):(?P<S>\d{2})'
    r'(?:\.(?P<frac>\d{1,6}))?'
    r'$'
)


def format_naive_timestamp(value: datetime) -> str:
    """Format a naive datetime for occurrence fields; preserve microseconds."""
    if not isinstance(value, datetime):
        raise TypeError('timestamp must be datetime')
    if value.tzinfo is not None:
        raise ValueError('Occurrence timestamps must be naive (no timezone).')
    if value.microsecond:
        text = value.isoformat(timespec='microseconds')
        head, frac = text.split('.', 1)
        frac = frac.rstrip('0')
        return f'{head}.{frac}' if frac else head
    return value.isoformat(timespec='seconds')


def validate_naive_timestamp_text(text: str, *, field: str = 'timestamp') -> str:
    if not isinstance(text, str) or not text:
        raise ValueError(f'Missing or malformed {field}.')
    if text.endswith('Z') or re.search(r'[+-]\d{2}:?\d{2}$', text):
        raise ValueError(f'{field} must be a naive monitoring-clock string.')
    match = _NAIVE_TS_RE.fullmatch(text)
    if match is None:
        raise ValueError(f'{field} must match YYYY-MM-DDTHH:mm:ss[.fraction].')
    year = int(match.group('y'))
    month = int(match.group('m'))
    day = int(match.group('d'))
    hour = int(match.group('H'))
    minute = int(match.group('M'))
    second = int(match.group('S'))
    frac = match.group('frac') or ''
    microsecond = int(frac.ljust(6, '0')) if frac else 0
    try:
        datetime(year, month, day, hour, minute, second, microsecond)
    except ValueError as exc:
        raise ValueError(f'{field} is not a valid calendar/clock value.') from exc
    return text


def parse_naive_timestamp_text(text: str, *, field: str = 'timestamp') -> datetime:
    validate_naive_timestamp_text(text, field=field)
    if '.' in text:
        head, frac = text.split('.', 1)
        microsecond = int(frac.ljust(6, '0'))
        base = datetime.fromisoformat(head)
        return base.replace(microsecond=microsecond)
    return datetime.fromisoformat(text)
