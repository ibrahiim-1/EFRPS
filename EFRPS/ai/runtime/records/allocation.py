"""Patient-bound allocation state for durable sourceNamespace epochs."""

from __future__ import annotations

import json
import secrets
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional

from .errors import RecordProjectionError
from .identity import format_namespace


def _utc_now_token() -> str:
    # Epoch labels are opaque tokens; wall clock is only used to mint uniqueness.
    stamp = datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%S')
    return f'epoch_{stamp}_{secrets.token_hex(3)}'


@dataclass(frozen=True)
class NamespaceBinding:
    patient_id: str
    install_id: str
    allocation_epoch: str

    @property
    def source_namespace(self) -> str:
        return format_namespace(self.install_id, self.allocation_epoch)


@dataclass
class AllocationState:
    patient_id: str
    install_id: str
    allocation_epoch: str
    risk_sequence: int = 0

    def binding(self) -> NamespaceBinding:
        return NamespaceBinding(
            patient_id=self.patient_id,
            install_id=self.install_id,
            allocation_epoch=self.allocation_epoch,
        )

    def next_risk_sequence(self) -> int:
        self.risk_sequence += 1
        return self.risk_sequence

    def to_dict(self) -> dict:
        return {
            'patient_id': self.patient_id,
            'install_id': self.install_id,
            'allocation_epoch': self.allocation_epoch,
            'risk_sequence': int(self.risk_sequence),
        }

    @classmethod
    def from_dict(cls, data: dict) -> 'AllocationState':
        return cls(
            patient_id=str(data['patient_id']),
            install_id=str(data['install_id']),
            allocation_epoch=str(data['allocation_epoch']),
            risk_sequence=int(data.get('risk_sequence', 0)),
        )


class AllocationStore:
    """JSON allocation store bound to one synthetic emulator Patient UID.

    A fresh runtime counter allocation mints a new epoch. Ordinary resume of the
    same store keeps the epoch so previously allocated record identities remain
    stable. Historical namespaces are never rewritten.
    """

    def __init__(self, path: str | Path):
        self.path = Path(path)

    def load(self) -> Optional[AllocationState]:
        if not self.path.exists():
            return None
        with self.path.open(encoding='utf-8') as handle:
            return AllocationState.from_dict(json.load(handle))

    def save(self, state: AllocationState) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(self.path.suffix + '.tmp')
        with tmp.open('w', encoding='utf-8') as handle:
            json.dump(state.to_dict(), handle, indent=2, sort_keys=True)
            handle.write('\n')
        tmp.replace(self.path)

    def open_session(
        self,
        *,
        patient_id: str,
        install_id: str | None = None,
        fresh_allocation: bool = False,
        persist: bool = True,
    ) -> AllocationState:
        """Open or resume patient-bound allocation state.

        ``fresh_allocation=True`` always mints a new epoch (new monitoring
        session / counter reset). ``False`` resumes the stored epoch when the
        patient binding matches.

        When ``persist=False``, a freshly minted state is returned without
        writing the store (callers that must save a matching replay bundle
        first use this and then call :meth:`save`).
        """
        patient_id = str(patient_id).strip()
        if not patient_id:
            raise RecordProjectionError('patient_id is required.')
        if patient_id.startswith('EFRPS_DEMO_'):
            raise RecordProjectionError(
                'Demo clinical ids are not Auth UIDs and cannot bind allocation.'
            )

        existing = self.load()
        if existing is not None and existing.patient_id != patient_id:
            raise RecordProjectionError(
                f'Allocation store is bound to patient {existing.patient_id!r}, '
                f'not {patient_id!r}.'
            )

        if fresh_allocation or existing is None:
            install = (
                str(install_id).strip()
                if install_id
                else (existing.install_id if existing else f'install_{secrets.token_hex(4)}')
            )
            if existing is not None and not install_id:
                install = existing.install_id
            state = AllocationState(
                patient_id=patient_id,
                install_id=install,
                allocation_epoch=_utc_now_token(),
                risk_sequence=0,
            )
            if persist:
                self.save(state)
            return state

        if install_id and existing.install_id != str(install_id).strip():
            raise RecordProjectionError(
                'install_id does not match the persisted allocation store.'
            )
        return existing
