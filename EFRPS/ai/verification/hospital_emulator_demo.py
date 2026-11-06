"""Prepare or serve an isolated Hospital/Admin fixture in the local emulator."""

import json
import math
import os
import sys
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.fall_response import SystemUtcClock
from ai.runtime.records.hospital_demo_workflow import (
    ADMIN, HospitalDemoRefused, HospitalDemoWorkflow, demo_patient_id,
)
from ai.verification.authenticated_enrollment_local import (
    EMULATOR_PROJECT, HOST, AuthenticatedEnrollmentRefused, require_firestore_host,
)
from ai.verification.synthetic_emergency_fixture import prepare_synthetic_emergency

PORT = 18274
PATH = '/v1/hospital-demo'
_FAKE_PATIENT_LOCATION = (33.700, 73.050)
# Both entries represent approved, active demo registrations.
_APPROVED_HOSPITAL_LOCATIONS = {
    'riverside': (33.740, 73.080),
    'city': (33.710, 73.055),
}
_FIELDS = {
    'view': {'actor', 'action'},
    'assign': {'actor', 'action', 'runId', 'hospital'},
    'acknowledge': {'actor', 'action', 'runId'},
    'prepare': {'actor', 'action', 'runId'},
}


def _distance_key(location):
    lat, lon = map(math.radians, location)
    patient_lat, patient_lon = map(math.radians, _FAKE_PATIENT_LOCATION)
    return (
        math.sin((lat - patient_lat) / 2) ** 2
        + math.cos(lat) * math.cos(patient_lat) * math.sin((lon - patient_lon) / 2) ** 2
    )


def prepare_run(storage, *, run_id, clock, automatic=False):
    fall_id = prepare_synthetic_emergency(
        storage, patient_id=demo_patient_id(run_id), run_id=run_id,
        install_id='hospital_demo', clock=clock,
    )
    candidates = (
        tuple(sorted(_APPROVED_HOSPITAL_LOCATIONS, key=lambda hospital: (
            _distance_key(_APPROVED_HOSPITAL_LOCATIONS[hospital]), hospital,
        )))
        if automatic else None
    )
    HospitalDemoWorkflow(storage, run_id, clock=clock.now).create(fall_id, candidates=candidates)
    return fall_id


class HospitalDemoHandler(BaseHTTPRequestHandler):
    def setup(self):
        self.request.settimeout(5)
        super().setup()

    def log_message(self, *_args):
        pass

    def do_POST(self):
        if self.path != PATH:
            self._send(404, {'error': 'not_found'})
            return
        try:
            payload = self._read_body()
            result = self.server.workflow.execute(
                actor=payload['actor'], action=payload['action'],
                run_id=payload.get('runId'), hospital=payload.get('hospital'),
            )
        except HospitalDemoRefused as exc:
            self._send(exc.status, {'error': str(exc)})
        except PublicationValidationError:
            self._send(409, {'error': 'incident_unavailable'})
        except Exception:
            self._send(503, {'error': 'demo_unavailable'})
        else:
            self._send(200, result)

    def _read_body(self):
        try:
            lengths = self.headers.get_all('Content-Length') or []
            length = int(lengths[0]) if len(lengths) == 1 else 0
            if (
                not 0 < length <= 512
                or self.headers.get('Transfer-Encoding') is not None
                or self.headers.get_content_type() != 'application/json'
            ):
                raise ValueError
            raw = self.rfile.read(length)
            payload = json.loads(raw.decode('utf-8'))
            if (
                len(raw) != length
                or not isinstance(payload, dict)
                or any(not isinstance(value, str) for value in payload.values())
                or set(payload) != _FIELDS.get(payload.get('action'))
            ):
                raise ValueError
        except (ValueError, OSError, RecursionError):
            raise HospitalDemoRefused('invalid_request') from None
        return payload

    def _send(self, status, payload):
        encoded = json.dumps(payload, separators=(',', ':')).encode('utf-8')
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(encoded)))
        self.send_header('Cache-Control', 'no-store')
        self.end_headers()
        try:
            self.wfile.write(encoded)
        except OSError:
            pass


class HospitalDemoServer(ThreadingHTTPServer):
    def __init__(self, workflow, *, port=PORT):
        self.workflow = workflow
        self.automatic_dispatch = False
        self._next_dispatch_tick = 0
        super().__init__((HOST, port), HospitalDemoHandler)

    def service_actions(self):
        now = time.monotonic()
        if not self.automatic_dispatch or now < self._next_dispatch_tick:
            return
        self._next_dispatch_tick = now + 1
        try:
            self.workflow.execute(actor=ADMIN, action='view')
        except Exception as exc:
            print(f'hospital_dispatch_tick_failed error={type(exc).__name__}', file=sys.stderr)


def main():
    args = sys.argv[1:]
    preparing = args in (['--prepare'], ['--prepare-auto'])
    serving = len(args) == 3 and args[:2] == ['--serve', '--run']
    if not (preparing or serving):
        print('usage: --prepare | --prepare-auto | --serve --run RUN_ID', file=sys.stderr)
        raise SystemExit(2)
    try:
        host = require_firestore_host(os.environ.get('FIRESTORE_EMULATOR_HOST', ''))
        storage = EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=host)
        clock = SystemUtcClock()
        if preparing:
            run_id = uuid.uuid4().hex
            automatic = args == ['--prepare-auto']
            fall_id = prepare_run(storage, run_id=run_id, clock=clock, automatic=automatic)
            print('fixture=synthetic_fall processor=real storage=local_emulator')
            if automatic:
                print('dispatch=automatic location=fake response_window_seconds=60')
            print(f'run_id={run_id}')
            print(f'incident_id={fall_id}')
            return
        workflow = HospitalDemoWorkflow(storage, args[2], clock=clock.now)
        with HospitalDemoServer(workflow) as server:
            initial = workflow.execute(actor=ADMIN, action='view')
            server.automatic_dispatch = 'dispatchStatus' in initial
            print(f'hospital_demo_ready host={HOST} port={PORT} run_id={workflow.run_id}', flush=True)
            server.serve_forever()
    except (AuthenticatedEnrollmentRefused, HospitalDemoRefused) as exc:
        print(f'FAIL {exc}', file=sys.stderr)
        raise SystemExit(2) from None
    except KeyboardInterrupt:
        pass
    except Exception:
        print('FAIL hospital_demo_unavailable', file=sys.stderr)
        raise SystemExit(2) from None


if __name__ == '__main__':
    main()
