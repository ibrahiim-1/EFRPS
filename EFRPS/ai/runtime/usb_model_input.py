"""Fresh USB session -> strict canonical model input; no serial or publication.

Construction requires the mount's model-readiness gate BEFORE reading samples.
Current on-disk proposed profiles refuse that gate. A caller must discard its
model/filter state after any adapter error or disconnect; sessions cannot resume.
"""

from datetime import datetime, timedelta

from .mounted_imu_stream import PREFIX, StreamPreview
from .mpu6500_calibration import HEADER


class USBModelInput:
    def __init__(self, *, session, metadata, header, mount, bias, origin):
        mount.require_model_ready()
        if not isinstance(origin, datetime) or origin.tzinfo is not None:
            raise ValueError('explicit_naive_acquisition_origin_required')
        if metadata.rstrip('\r\n') != PREFIX + session:
            raise ValueError('wrong_or_stale_usb_session')
        if header.rstrip('\r\n') != ','.join(HEADER):
            raise ValueError('wrong_usb_chip_header')
        self.parser = StreamPreview(session, mount, bias)
        self.origin = origin
        self.state = 'active'

    def feed(self, line):
        if self.state != 'active':
            raise ValueError('usb_session_cannot_resume')
        try:
            sample = self.parser.accept(line)
            # Abort before an invalid sample reaches preprocessing/interpolation.
            if self.parser.abnormal or self.parser.near_range:
                raise ValueError('usb_timing_or_range_refused')
            timestamp = self.origin + timedelta(microseconds=sample.t_us - self.parser.first_us)
            return timestamp, sample.values
        except (ValueError, OverflowError):
            self.state = 'refused'
            raise

    def finish(self, marker):
        if self.state != 'active':
            raise ValueError('usb_session_cannot_resume')
        try:
            result = self.parser.finish(marker)
            if result['status'] != 'preview_completed':
                raise ValueError('usb_completion_quality_refused')
        except ValueError:
            self.state = 'refused'
            raise
        self.state = 'complete'
        return result

    def disconnect(self):
        self.state = 'disconnected'
