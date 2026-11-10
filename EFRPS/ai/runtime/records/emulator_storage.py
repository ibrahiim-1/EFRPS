"""Fail-closed Firestore emulator adapter (not a production client).

Requires an explicit local emulator endpoint and an allowed demo project id
before any network call. Does not load Application Default Credentials or
initialize a production Firestore client.

Writes use Firestore ``currentDocument`` preconditions so creates/updates are
enforced on the server (not check-then-write races). Emulator privileged access
uses the emulator admin bearer ``owner`` only — never cloud credentials.
"""

from __future__ import annotations

import json
import urllib.error
import urllib.request
from copy import deepcopy
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any, Optional
from urllib.parse import quote, urlparse

from .errors import PublicationValidationError
from .storage import PreconditionFailed, StoredDocument, WriteOp

ALLOWED_DEMO_PROJECTS = frozenset({'demo-efrps-accounts', 'demo-efrps-records'})
_LOOPBACK_HOSTS = frozenset({'localhost', '127.0.0.1', '::1'})


@dataclass(frozen=True)
class FirestoreTimestamp:
    """RFC3339 timestamp for Firestore REST ``timestampValue`` encoding."""

    rfc3339: str

    @classmethod
    def utc_now(cls) -> 'FirestoreTimestamp':
        return cls(
            datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.%f')[:-3] + 'Z'
        )

    @classmethod
    def from_datetime(cls, value: datetime) -> 'FirestoreTimestamp':
        if value.tzinfo is None:
            value = value.replace(tzinfo=timezone.utc)
        else:
            value = value.astimezone(timezone.utc)
        return cls(value.strftime('%Y-%m-%dT%H:%M:%S.%f')[:-3] + 'Z')


def _normalize_hostname(host: str) -> str:
    host = host.strip().lower()
    if host.startswith('[') and host.endswith(']'):
        host = host[1:-1]
    return host


def require_emulator_destination(
    *,
    project_id: str,
    emulator_host: str,
) -> tuple[str, str, int]:
    """Validate destination before connecting. Fail closed on anything else.

    Returns ``(project_id, hostname, port)`` with an exact supported loopback
    hostname and explicit port. Does not open a network connection.
    """
    project_id = str(project_id or '').strip()
    raw = str(emulator_host or '').strip()
    if not project_id:
        raise PublicationValidationError('Firestore project_id is required.')
    if project_id not in ALLOWED_DEMO_PROJECTS:
        raise PublicationValidationError(
            f'Project {project_id!r} is not an allowed demo emulator project. '
            f'Allowed: {sorted(ALLOWED_DEMO_PROJECTS)}'
        )
    if not raw:
        raise PublicationValidationError(
            'Explicit local Firestore emulator host is required '
            '(e.g. 127.0.0.1:8080).'
        )

    # Force a URL form so urlparse handles userinfo/path/query/fragment.
    if '://' not in raw:
        candidate = f'http://{raw}'
    else:
        candidate = raw

    parsed = urlparse(candidate)
    if parsed.scheme not in {'http'}:
        raise PublicationValidationError(
            f'Unsupported scheme {parsed.scheme!r}; only http:// to a local '
            'emulator is allowed.'
        )
    if parsed.username is not None or parsed.password is not None:
        raise PublicationValidationError(
            'Userinfo is not allowed in the emulator destination.'
        )
    if parsed.path not in {'', '/'}:
        raise PublicationValidationError(
            'Paths are not allowed in the emulator destination.'
        )
    if parsed.params or parsed.query or parsed.fragment:
        raise PublicationValidationError(
            'Query/fragment parameters are not allowed in the emulator destination.'
        )
    if not parsed.hostname:
        raise PublicationValidationError('Emulator destination hostname is required.')
    if parsed.port is None:
        raise PublicationValidationError(
            'An explicit port is required (e.g. 127.0.0.1:8080).'
        )
    if not (1 <= int(parsed.port) <= 65535):
        raise PublicationValidationError(f'Invalid emulator port: {parsed.port}')

    hostname = _normalize_hostname(parsed.hostname)
    if hostname not in _LOOPBACK_HOSTS:
        raise PublicationValidationError(
            f'Emulator host must be an exact loopback address '
            f'(localhost / 127.0.0.1 / ::1), got {parsed.hostname!r}'
        )
    return project_id, hostname, int(parsed.port)


def format_emulator_netloc(hostname: str, port: int) -> str:
    if hostname == '::1':
        return f'[::1]:{port}'
    return f'{hostname}:{port}'


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):  # noqa: N802
        raise urllib.error.HTTPError(
            req.full_url,
            code,
            f'Redirects are not allowed for emulator traffic (→ {newurl})',
            headers,
            fp,
        )


def _to_firestore_value(value: Any) -> dict:
    if value is None:
        return {'nullValue': None}
    if isinstance(value, FirestoreTimestamp):
        return {'timestampValue': value.rfc3339}
    if isinstance(value, datetime):
        return {'timestampValue': FirestoreTimestamp.from_datetime(value).rfc3339}
    if isinstance(value, bool):
        return {'booleanValue': value}
    if isinstance(value, int) and not isinstance(value, bool):
        return {'integerValue': str(value)}
    if isinstance(value, float):
        return {'doubleValue': value}
    if isinstance(value, str):
        return {'stringValue': value}
    if isinstance(value, list):
        return {'arrayValue': {'values': [_to_firestore_value(v) for v in value]}}
    if isinstance(value, dict):
        return {
            'mapValue': {
                'fields': {k: _to_firestore_value(v) for k, v in value.items()}
            }
        }
    raise TypeError(f'Unsupported Firestore value type: {type(value)!r}')


def _from_firestore_value(node: dict) -> Any:
    if 'nullValue' in node:
        return None
    if 'booleanValue' in node:
        return bool(node['booleanValue'])
    if 'integerValue' in node:
        return int(node['integerValue'])
    if 'doubleValue' in node:
        return float(node['doubleValue'])
    if 'stringValue' in node:
        return node['stringValue']
    if 'arrayValue' in node:
        values = node['arrayValue'].get('values') or []
        return [_from_firestore_value(v) for v in values]
    if 'mapValue' in node:
        fields = node['mapValue'].get('fields') or {}
        return {k: _from_firestore_value(v) for k, v in fields.items()}
    if 'timestampValue' in node:
        return node['timestampValue']
    raise TypeError(f'Unsupported Firestore value node: {node!r}')


def _encode_document(data: dict) -> dict:
    return {'fields': {k: _to_firestore_value(v) for k, v in data.items()}}


def _decode_document(payload: dict) -> dict:
    fields = payload.get('fields') or {}
    return {k: _from_firestore_value(v) for k, v in fields.items()}


class EmulatorFirestoreStorage:
    """Privileged writer against the local Firestore emulator via REST.

    Authenticated client writes remain denied by Security Rules. This adapter
    uses the emulator admin bearer ``owner`` only (no cloud credentials).
    Proxies and redirects are disabled so traffic cannot leave the validated
    local destination.
    """

    def __init__(self, *, project_id: str, emulator_host: str):
        project_id, hostname, port = require_emulator_destination(
            project_id=project_id, emulator_host=emulator_host
        )
        self.project_id = project_id
        self.hostname = hostname
        self.port = port
        self.emulator_host = format_emulator_netloc(hostname, port)
        self._base = (
            f'http://{self.emulator_host}/v1/projects/{project_id}/'
            f'databases/(default)/documents'
        )
        # Disable system/environment proxies; reject redirects.
        self._opener = urllib.request.build_opener(
            urllib.request.ProxyHandler({}),
            _NoRedirect,
        )
        self.lose_commit_response = False
        # Test-only local fault injection: raise before HTTP dispatch.
        self.fail_before_commit = None
        # Observability for server-side precondition tests.
        self.commit_attempts = 0
        self.last_commit_http_status: int | None = None

    def _request(
        self,
        method: str,
        url: str,
        *,
        body: dict | None = None,
    ) -> tuple[int, dict | list | None]:
        # Hard-bind requests to the validated netloc.
        parsed = urlparse(url)
        expected = f'http://{self.emulator_host}'
        if not url.startswith(expected + '/') and url != expected:
            raise PublicationValidationError(
                f'Refused non-local request URL {url!r} (expected {expected!r})'
            )
        if parsed.hostname and _normalize_hostname(parsed.hostname) not in _LOOPBACK_HOSTS:
            raise PublicationValidationError(
                f'Refused request hostname {parsed.hostname!r}'
            )
        data = None
        headers = {
            'Content-Type': 'application/json',
            # Firestore emulator privileged/admin bypass — not a cloud credential.
            'Authorization': 'Bearer owner',
        }
        if body is not None:
            data = json.dumps(body).encode('utf-8')
        request = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with self._opener.open(request, timeout=30) as response:
                raw = response.read().decode('utf-8')
                return response.status, (json.loads(raw) if raw else None)
        except urllib.error.HTTPError as exc:
            raw = exc.read().decode('utf-8')
            try:
                payload = json.loads(raw) if raw else None
            except json.JSONDecodeError:
                payload = {'raw': raw}
            return exc.code, payload

    def get(self, path: str) -> Optional[StoredDocument]:
        url = f'{self._base}/{quote(path, safe="/")}'
        status, payload = self._request('GET', url)
        if status == 404:
            return None
        if status != 200 or not payload:
            raise RuntimeError(f'Emulator GET failed ({status}): {payload}')
        update_time = payload.get('updateTime')
        if not update_time:
            raise RuntimeError(f'Emulator GET missing updateTime for {path}')
        return StoredDocument(data=_decode_document(payload), version=str(update_time))

    def recent_emergency_alerts(self, caretaker_id: str) -> list[tuple[str, StoredDocument]]:
        """Fixed, bounded owner query; no scans, caller paths or cloud credentials."""
        from .validation import require_safe_patient_id
        caretaker_id = require_safe_patient_id(caretaker_id)
        status, payload = self._request('POST', self._base + ':runQuery', body={
            'structuredQuery': {
                'from': [{'collectionId': 'emergencyAlerts', 'allDescendants': True}],
                'where': {'fieldFilter': {'field': {'fieldPath': 'caretakerId'},
                                          'op': 'EQUAL', 'value': {'stringValue': caretaker_id}}},
                'orderBy': [{'field': {'fieldPath': field}, 'direction': 'DESCENDING'}
                            for field in ('createdAt', '__name__')],
                'limit': 20,
            },
        })
        if status != 200 or not isinstance(payload, list):
            raise RuntimeError('Emulator recent-alert query failed.')
        prefix = f'projects/{self.project_id}/databases/(default)/documents/'
        out, seen = [], set()
        for row in payload:
            if not isinstance(row, dict):
                raise ValueError('Invalid recent-alert query result.')
            if 'document' not in row:
                continue  # Firestore's empty-result/read-time row.
            doc = row['document']
            name = doc.get('name') if isinstance(doc, dict) else None
            if not isinstance(name, str) or not name.startswith(prefix) or not doc.get('updateTime'):
                raise ValueError('Invalid recent-alert document resource.')
            path = name[len(prefix):]
            parts = path.split('/')
            data = _decode_document(doc)
            if (len(parts) != 4 or parts[0] != 'relationships' or parts[2] != 'emergencyAlerts'
                    or data.get('caretakerId') != caretaker_id or path in seen or len(out) >= 20):
                raise ValueError('Invalid recent-alert document binding.')
            seen.add(path)
            out.append((path, StoredDocument(data=data, version=str(doc['updateTime']))))
        return out

    def pending_caretaker_link_requests(self, caretaker_id):
        return self._pending_caretaker_requests(caretaker_id, 'linkRequests')

    def search_caretaker_directory(self, prefix):
        from .validation import require_safe_patient_id
        filters = [{'fieldFilter': {'field': {'fieldPath': field}, 'op': op, 'value': {'stringValue': value}}}
                   for field, op, value in (('status', 'EQUAL', 'active'),
                       ('emailSource', 'EQUAL', 'verified_id_token'),
                       ('nameKey', 'GREATER_THAN_OR_EQUAL', prefix), ('nameKey', 'LESS_THAN_OR_EQUAL', prefix + '\uf8ff'))]
        status, payload = self._request('POST', self._base + ':runQuery', body={'structuredQuery': {
            'from': [{'collectionId': 'caretakerDirectory'}],
            'where': {'compositeFilter': {'op': 'AND', 'filters': filters}},
            'orderBy': [{'field': {'fieldPath': field}, 'direction': 'ASCENDING'} for field in ('nameKey', '__name__')],
            'limit': 20,
        }})
        if status != 200 or not isinstance(payload, list):
            raise RuntimeError('Local caretaker directory query failed.')
        root = f'projects/{self.project_id}/databases/(default)/documents/caretakerDirectory/'
        rows, seen = [], set()
        for row in payload:
            if not isinstance(row, dict):
                raise ValueError('Invalid directory query.')
            if 'document' not in row:
                continue
            doc = row['document']
            name = doc.get('name') if isinstance(doc, dict) else None
            if not isinstance(name, str) or not name.startswith(root) or not doc.get('updateTime'):
                raise ValueError('Invalid directory resource.')
            uid = require_safe_patient_id(name[len(root):])
            data = _decode_document(doc)
            if uid in seen or len(rows) >= 20 or data.get('caretakerId') != uid:
                raise ValueError('Invalid directory owner.')
            seen.add(uid)
            rows.append((uid, StoredDocument(data, str(doc['updateTime']))))
        return rows

    def patient_session_preparations(self):
        from .validation import require_safe_patient_id
        status, payload = self._request('POST', self._base + ':runQuery', body={'structuredQuery': {
            'from': [{'collectionId': 'patientSessionPreparations'}],
            'orderBy': [{'field': {'fieldPath': '__name__'}, 'direction': 'ASCENDING'}], 'limit': 20,
        }})
        if status != 200 or not isinstance(payload, list):
            raise RuntimeError('Local preparation queue unavailable.')
        root = f'projects/{self.project_id}/databases/(default)/documents/patientSessionPreparations/'
        rows, seen = [], set()
        for row in payload:
            if not isinstance(row, dict):
                raise ValueError('Invalid preparation query.')
            if 'document' not in row:
                continue
            doc = row['document']
            name = doc.get('name') if isinstance(doc, dict) else None
            if not isinstance(name, str) or not name.startswith(root) or not doc.get('updateTime'):
                raise ValueError('Invalid preparation resource.')
            uid = require_safe_patient_id(name[len(root):])
            data = _decode_document(doc)
            if uid in seen or len(rows) >= 20 or data.get('ownerUid') != uid:
                raise ValueError('Invalid preparation owner.')
            seen.add(uid)
            rows.append((uid, StoredDocument(data, str(doc['updateTime']))))
        return rows

    def active_caretaker_relationships(self, caretaker_id):
        from .validation import require_safe_patient_id
        from .fall_response import require_safe_document_id
        require_safe_patient_id(caretaker_id)
        filters = [{'fieldFilter': {'field': {'fieldPath': field}, 'op': 'EQUAL',
                                   'value': {'stringValue': value}}}
                   for field, value in (('caretakerId', caretaker_id), ('status', 'active'))]
        status, payload = self._request('POST', self._base + ':runQuery', body={'structuredQuery': {
            'from': [{'collectionId': 'relationships'}],
            'where': {'compositeFilter': {'op': 'AND', 'filters': filters}},
            'orderBy': [{'field': {'fieldPath': '__name__'}, 'direction': 'DESCENDING'}], 'limit': 20,
        }})
        if status != 200 or not isinstance(payload, list):
            raise RuntimeError('Local relationship query failed.')
        prefix = f'projects/{self.project_id}/databases/(default)/documents/relationships/'
        rows, seen = [], set()
        for row in payload:
            if not isinstance(row, dict):
                raise ValueError('Invalid relationship query.')
            if 'document' not in row:
                continue
            doc = row['document']
            name = doc.get('name') if isinstance(doc, dict) else None
            if not isinstance(name, str) or not name.startswith(prefix) or not doc.get('updateTime'):
                raise ValueError('Invalid relationship resource.')
            key = require_safe_document_id(name[len(prefix):], field='linkId')
            data = _decode_document(doc)
            if (key in seen or len(rows) >= 20 or data.get('linkId') != key
                    or data.get('caretakerId') != caretaker_id or data.get('status') != 'active'):
                raise ValueError('Invalid relationship owner.')
            seen.add(key)
            rows.append((key, StoredDocument(data, str(doc['updateTime']))))
        return rows

    def pending_caretaker_unlink_requests(self, caretaker_id):
        return self._pending_caretaker_requests(caretaker_id, 'unlinkRequests')

    def _pending_caretaker_requests(self, caretaker_id, collection):
        from .validation import require_safe_patient_id
        from .fall_response import require_safe_document_id
        require_safe_patient_id(caretaker_id)
        filters = [{'fieldFilter': {'field': {'fieldPath': field}, 'op': 'EQUAL',
                                   'value': {'stringValue': value}}}
                   for field, value in (('caretakerId', caretaker_id), ('status', 'pending'))]
        status, payload = self._request('POST', self._base + ':runQuery', body={'structuredQuery': {
            'from': [{'collectionId': collection}],
            'where': {'compositeFilter': {'op': 'AND', 'filters': filters}},
            'orderBy': [{'field': {'fieldPath': field}, 'direction': 'DESCENDING'}
                        for field in ('createdAt', '__name__')], 'limit': 20,
        }})
        if status != 200 or not isinstance(payload, list):
            raise RuntimeError('Local link request query failed.')
        prefix = f'projects/{self.project_id}/databases/(default)/documents/{collection}/'
        rows, seen = [], set()
        for row in payload:
            if not isinstance(row, dict):
                raise ValueError('Invalid link request query.')
            if 'document' not in row:
                continue
            doc = row['document']
            name = doc.get('name') if isinstance(doc, dict) else None
            if not isinstance(name, str) or not name.startswith(prefix) or not doc.get('updateTime'):
                raise ValueError('Invalid link request resource.')
            key = require_safe_document_id(name[len(prefix):], field='requestId')
            data = _decode_document(doc)
            if (key in seen or len(rows) >= 20 or data.get('requestId') != key
                    or data.get('caretakerId') != caretaker_id or data.get('status') != 'pending'):
                raise ValueError('Invalid link request owner.')
            seen.add(key)
            rows.append((key, StoredDocument(data, str(doc['updateTime']))))
        return rows

    def patient_emergency_candidates(self, patient_id: str) -> list[tuple[str, StoredDocument]]:
        from .validation import require_safe_patient_id
        from .fall_response import require_safe_document_id
        patient_id = require_safe_patient_id(patient_id)
        collection = f'patients/{patient_id}/fallResponseWorkflows'
        status, payload = self._request('POST', self._base + f'/patients/{quote(patient_id, safe="")}:runQuery', body={
            'structuredQuery': {
                'from': [{'collectionId': 'fallResponseWorkflows'}],
                'where': {'fieldFilter': {'field': {'fieldPath': 'status'}, 'op': 'EQUAL',
                                          'value': {'stringValue': 'completed'}}},
                'orderBy': [{'field': {'fieldPath': field}, 'direction': 'DESCENDING'}
                            for field in ('updatedAt', '__name__')],
                'limit': 20,
            },
        })
        if status != 200 or not isinstance(payload, list):
            raise RuntimeError('Emulator Patient history query failed.')
        prefix = f'projects/{self.project_id}/databases/(default)/documents/{collection}/'
        result, seen = [], set()
        for row in payload:
            if not isinstance(row, dict):
                raise ValueError('Invalid Patient history result.')
            if 'document' not in row:
                continue
            doc = row['document']
            name = doc.get('name') if isinstance(doc, dict) else None
            if not isinstance(name, str) or not name.startswith(prefix) or not doc.get('updateTime'):
                raise ValueError('Invalid Patient history resource.')
            fall_id = require_safe_document_id(name[len(prefix):], field='fallDocumentId')
            data = _decode_document(doc)
            if (fall_id in seen or len(result) >= 20 or data.get('patientId') != patient_id
                    or data.get('fallDocumentId') != fall_id or data.get('status') != 'completed'):
                raise ValueError('Invalid Patient history owner.')
            seen.add(fall_id)
            result.append((fall_id, StoredDocument(data=data, version=str(doc['updateTime']))))
        return result

    def hospital_run_candidates(self, hospital_id: str | None) -> list[tuple[str, StoredDocument]]:
        """Bounded local query, filtered by the server-derived hospital binding."""
        query = {'from': [{'collectionId': 'hospitalDemoRuns'}], 'limit': 20,
                 'orderBy': [{'field': {'fieldPath': 'dispatchedAt'}, 'direction': 'ASCENDING'},
                             {'field': {'fieldPath': '__name__'}, 'direction': 'DESCENDING'}]}
        if hospital_id is not None:
            from .hospital_demo_directory import HospitalDemoDirectory
            HospitalDemoDirectory._path(hospital_id)
            query['where'] = {'fieldFilter': {
                'field': {'fieldPath': 'assignedHospital'}, 'op': 'EQUAL',
                'value': {'stringValue': hospital_id},
            }}
        status, payload = self._request('POST', self._base + ':runQuery', body={'structuredQuery': query})
        if status != 200 or not isinstance(payload, list):
            raise RuntimeError('Emulator hospital-run query failed.')
        prefix = f'projects/{self.project_id}/databases/(default)/documents/hospitalDemoRuns/'
        result, seen = [], set()
        for row in payload:
            if not isinstance(row, dict):
                raise ValueError('Invalid hospital-run result.')
            if 'document' not in row:
                continue
            doc = row['document']
            name = doc.get('name') if isinstance(doc, dict) else None
            if not isinstance(name, str) or not name.startswith(prefix) or not doc.get('updateTime'):
                raise ValueError('Invalid hospital-run resource.')
            run_id = name[len(prefix):]
            from .hospital_demo_workflow import demo_patient_id
            demo_patient_id(run_id)
            data = _decode_document(doc)
            if (run_id in seen or len(result) >= 20 or
                    hospital_id is not None and data.get('assignedHospital') != hospital_id):
                raise ValueError('Invalid hospital-run assignment.')
            seen.add(run_id)
            result.append((run_id, StoredDocument(data=data, version=str(doc['updateTime']))))
        return result

    def list_documents(self, collection_path: str) -> list[tuple[str, StoredDocument]]:
        """List one collection level via Firestore REST (paginated)."""
        collection_path = collection_path.strip('/')
        out: list[tuple[str, StoredDocument]] = []
        page_token: str | None = None
        while True:
            url = (
                f'{self._base}/{quote(collection_path, safe="/")}'
                f'?pageSize=100'
            )
            if page_token:
                url += f'&pageToken={quote(page_token, safe="")}'
            status, payload = self._request('GET', url)
            if status == 404:
                return out
            if status != 200 or payload is None:
                raise RuntimeError(
                    f'Emulator LIST failed ({status}): {payload}'
                )
            for doc in payload.get('documents') or []:
                name = str(doc.get('name') or '')
                doc_id = name.rsplit('/', 1)[-1]
                update_time = doc.get('updateTime')
                if not doc_id or not update_time:
                    raise RuntimeError(
                        f'Emulator LIST missing id/updateTime in {doc!r}'
                    )
                out.append(
                    (
                        doc_id,
                        StoredDocument(
                            data=_decode_document(doc), version=str(update_time)
                        ),
                    )
                )
            page_token = payload.get('nextPageToken')
            if not page_token:
                break
        out.sort(key=lambda item: item[0])
        return out

    def commit(self, ops: list[WriteOp]) -> None:
        """Commit writes with server-enforced ``currentDocument`` preconditions."""
        if not ops:
            return
        if self.fail_before_commit is not None:
            self.fail_before_commit(ops)
        writes = []
        for op in ops:
            op.validate_merge()
            name = (
                f'projects/{self.project_id}/databases/(default)/documents/{op.path}'
            )
            write: dict[str, Any] = {
                'update': {
                    'name': name,
                    **_encode_document(op.data),
                }
            }
            if op.require_absent:
                write['currentDocument'] = {'exists': False}
            elif op.expected_version is not None:
                write['currentDocument'] = {'updateTime': op.expected_version}
            else:
                raise ValueError(
                    'WriteOp must set require_absent or expected_version'
                )
            if op.merge_fields is not None:
                write['updateMask'] = {'fieldPaths': list(op.merge_fields)}
            writes.append(write)

        commit_url = (
            f'http://{self.emulator_host}/v1/projects/{self.project_id}/'
            f'databases/(default)/documents:commit'
        )
        self.commit_attempts += 1
        status, payload = self._request('POST', commit_url, body={'writes': writes})
        self.last_commit_http_status = status
        if status in (409, 412) or (
            status == 400
            and payload
            and 'already exists' in json.dumps(payload).lower()
        ):
            raise PreconditionFailed(f'Emulator precondition failed ({status}): {payload}')
        # Failed-precondition gRPC style wrappers
        if status == 400 and payload:
            err = json.dumps(payload).lower()
            if 'failed_precondition' in err or 'already exists' in err:
                raise PreconditionFailed(
                    f'Emulator precondition failed ({status}): {payload}'
                )
        if status not in (200, 201):
            raise RuntimeError(f'Emulator commit failed ({status}): {payload}')
        if self.lose_commit_response:
            self.lose_commit_response = False
            raise RuntimeError(
                'labeled fault injection: commit succeeded but response was lost'
            )


def patient_records_root(patient_id: str) -> str:
    return f'patients/{patient_id}'
