"""Durable document identity encoding.

Firestore document ids are a deterministic encoding of
``(sourceNamespace, sourceRecordKey)``. The payload always stores both fields
so clients never need to reverse the encoding.
"""

from __future__ import annotations

import hashlib
import re

_INSTALL_RE = re.compile(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$')
_EPOCH_RE = re.compile(r'^epoch_[A-Za-z0-9T._-]{1,64}$')


def format_namespace(install_id: str, allocation_epoch: str) -> str:
    install_id = str(install_id).strip()
    allocation_epoch = str(allocation_epoch).strip()
    if not _INSTALL_RE.fullmatch(install_id):
        raise ValueError(f'Invalid install_id: {install_id!r}')
    if not _EPOCH_RE.fullmatch(allocation_epoch):
        raise ValueError(f'Invalid allocation_epoch: {allocation_epoch!r}')
    return f'{install_id}:{allocation_epoch}'


def document_id_for(source_namespace: str, source_record_key: str) -> str:
    """Return a Firestore-safe deterministic document id.

    Encoding: lowercase hex SHA-256 of UTF-8 ``namespace + NUL + key``.
    """
    namespace = str(source_namespace)
    key = str(source_record_key)
    if not namespace or not key:
        raise ValueError('sourceNamespace and sourceRecordKey are required.')
    if '\0' in namespace or '\0' in key:
        raise ValueError('NUL is not allowed in namespace or key.')
    material = f'{namespace}\0{key}'.encode('utf-8')
    return hashlib.sha256(material).hexdigest()
