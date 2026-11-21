"""Evidence-bound BLE bench authorization, not a production/worn-device approval."""
from dataclasses import dataclass
import hashlib
from pathlib import Path

SCOPE = 'bench_verified_ble_fake_only'
AXES = ((0, 1), (1, -1), (2, -1))


def checked_bytes(path, expected=None, *, limit=8_000_000):
    path = Path(path)
    if not 0 < path.stat().st_size <= limit:
        raise ValueError('bench_mount_artifact_size_refused')
    value = path.read_bytes()
    if len(value) > limit or (expected is not None and hashlib.sha256(value).hexdigest() != expected):
        raise ValueError('bench_mount_artifact_changed')
    return value


@dataclass(frozen=True)
class BenchVerifiedBLEMount:
    proposed: object
    artifacts: tuple
    fixed_bias: tuple
    address: str
    allow_test_family_email: bool = False

    @property
    def mount_id(self): return self.proposed.mount_id

    @property
    def axes(self): return self.proposed.axes

    @property
    def status(self): return SCOPE

    def require_model_ready(self):
        if self.axes != AXES or self.proposed.status != 'proposed_unverified':
            raise ValueError('bench_mount_configuration_refused')
        # Recheck at claim/open/publication, not 200 times/sec. Running frames use
        # immutable fixed bias/mapping; no configuration file is reloaded midstream.
        for path, digest in self.artifacts:
            checked_bytes(path, digest)

    def require_ble_input(self, bias):
        self.require_model_ready()
        if tuple(bias) != self.fixed_bias:
            raise ValueError('bench_mount_fixed_bias_changed')

    def require_test_family_email(self):
        self.require_model_ready()
        if not self.allow_test_family_email:
            raise ValueError('bench_test_family_email_not_authorized')

    def preview(self, values, bias):
        if tuple(bias) != self.fixed_bias:
            raise ValueError('bench_mount_fixed_bias_changed')
        return self.proposed.preview(values, bias)
