"""Opt-in bearer-only Hospital/Admin listener, 18275; no provider sends.

Real Firebase identity, operator-emulator roles/bindings, local incident data.
The older 18274 operator/patient fixture is separate and is not authenticated.
"""

import json
import os
import sys
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from ai.runtime.records.authenticated_hospital_access import AuthenticatedHospitalAccess
from ai.runtime.records.authenticated_patient_monitoring import AuthenticatedPatientMonitoring
from ai.runtime.records.authenticated_account_links import AuthenticatedAccountLinks
from ai.runtime.records.authenticated_demo_accounts import AuthenticatedDemoAccounts
from ai.runtime.records.demo_account_removal import AuthLogin, DemoAccountRemoval
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.fall_response import SystemUtcClock
from ai.runtime.records.hospital_demo_directory import HospitalDemoRefused
from ai.runtime.records.hospital_demo_workflow import HospitalDemoWorkflow
from ai.runtime.records.production_auth_verifier import (
    PRODUCTION_AUTH_HTTP_TIMEOUT_SECONDS, PRODUCTION_AUTH_PROJECT_ID, ProductionFirebaseIdTokenVerifier,
)
from ai.runtime.records.fcm_http_v1 import load_service_account_info, service_account_readiness
from ai.verification.authenticated_enrollment_local import EMULATOR_PROJECT, parse_options, require_firestore_host
from ai.verification import serve_authenticated_enrollment as enrollment

PORT = 18275
PATH = '/v1/hospital-access'
PATIENT_PATH = '/v1/patient-monitoring'
LINKS_PATH = '/v1/account-links'
ACCOUNTS_PATH = '/v1/demo-accounts'


@dataclass(frozen=True)
class HospitalAccessPlan:
    credential: Path
    run: str | None
    shared: bool
    delete_credential: Path | None = None


def parse_args(argv):
    args = list(argv)
    all_runs = '--all-runs' in args
    if all_runs:
        args.remove('--all-runs')
    shared = '--shared-run' in args
    if shared:
        args.remove('--shared-run')
    if all_runs and shared:
        raise ValueError('namespace_not_required')
    values = {'--auth-credentials'} if all_runs else {'--auth-credentials', '--run'}
    if all_runs and '--auth-delete-credentials' in args:
        values.add('--auth-delete-credentials')
    options = parse_options(args, switches={'--real-auth'}, values=values)
    credential = enrollment._external_path(options['--auth-credentials'])
    delete_path = options.get('--auth-delete-credentials')
    delete_credential = enrollment._external_path(delete_path) if delete_path else None
    if delete_credential == credential:
        raise ValueError('separate_auth_delete_credentials_required')
    run = options.get('--run')
    if run is not None:
        HospitalDemoWorkflow(None, run, clock=lambda: None, shared_emergency=shared)
    return HospitalAccessPlan(credential, run, shared, delete_credential)


def auth_removal(reader_app, writer_app):
    from firebase_admin import auth
    from firebase_admin.exceptions import PermissionDeniedError

    def lookup(uid):
        try:
            user = auth.get_user(uid, app=reader_app)
        except auth.UserNotFoundError:
            return None
        return AuthLogin(user.email, user.user_metadata.creation_timestamp)

    def delete(uid):
        try:
            auth.delete_user(uid, app=writer_app)
        except auth.UserNotFoundError:
            return
        except (PermissionDeniedError, auth.InsufficientPermissionError):
            raise HospitalDemoRefused('auth_delete_permission_required', 503) from None

    return DemoAccountRemoval(lookup, delete if writer_app is not None else None)


class HospitalAccessHandler(BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def do_GET(self):
        self._send(404, {'error': 'not_found'})

    def do_POST(self):
        handlers = {PATH: 'service', PATIENT_PATH: 'patient_service',
                    LINKS_PATH: 'links_service', ACCOUNTS_PATH: 'accounts_service'}
        if self.path not in handlers:
            self._send(404, {'error': 'not_found'})
            return
        try:
            auth = self.headers.get_all('Authorization') or []
            if (len(auth) != 1 or not auth[0].startswith('Bearer ')
                    or not 0 < len(auth[0][7:]) <= 8192 or any(c.isspace() for c in auth[0][7:])):
                self._send(401, {'error': 'unauthenticated'})
                return
            lengths = self.headers.get_all('Content-Length') or []
            length = int(lengths[0]) if len(lengths) == 1 else 0
            if (not 0 < length <= 8192 or self.headers.get('Transfer-Encoding') is not None
                    or self.headers.get_content_type() != 'application/json'):
                raise ValueError
            raw = self.rfile.read(length)
            body = json.loads(raw)
            if len(raw) != length or not isinstance(body, dict):
                raise ValueError
            service = getattr(self.server, handlers[self.path], None)
            if service is None:
                self._send(404, {'error': 'not_found'})
                return
            status, result = service.handle(auth[0][7:], body)
        except (ValueError, RecursionError):
            self._send(400, {'error': 'invalid_request'})
        except Exception:
            self._send(503, {'error': 'access_unavailable'})
        else:
            self._send(status, result)

    def _send(self, status, payload):
        encoded = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(encoded)))
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Connection', 'close')
        self.end_headers()
        self.close_connection = True
        try:
            self.wfile.write(encoded)
        except OSError:
            pass


class HospitalAccessServer(ThreadingHTTPServer):
    def __init__(self, service, workflow, *, port=PORT):
        self.service, self.workflow = service, workflow
        super().__init__(('127.0.0.1', port), HospitalAccessHandler)

    def service_actions(self):
        if self.workflow is None:
            return  # Patient/shared worker owns ongoing location/routing; reads also advance offers.
        try:
            self.workflow.execute(actor='admin', action='view')  # Internal automatic routing tick.
        except Exception:
            pass

    def handle_error(self, *_args):
        pass


def main(argv=None):
    try:
        plan = parse_args(sys.argv[1:] if argv is None else argv)
        host = require_firestore_host(os.environ.get('FIRESTORE_EMULATOR_HOST', ''))
        if os.environ.get('FIREBASE_AUTH_EMULATOR_HOST', '').strip():
            raise ValueError('auth_emulator_rejected')
        storage = EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=host)
        clock = SystemUtcClock()
        workflow = None
        if plan.run is not None:
            workflow = HospitalDemoWorkflow(storage, plan.run, clock=clock.now, shared_emergency=plan.shared)
            stored = storage.get(workflow.path)
            if stored is None or stored.data.get('patientId') != workflow.patient_id:
                raise ValueError('run_unavailable')
        # Bind before credential access, so an occupied port cannot cause a key read.
        with HospitalAccessServer(None, workflow) as server:
            enrollment._require_fresh_auth_app()
            info = load_service_account_info(plan.credential)
            if service_account_readiness(info) != 'ready':
                raise ValueError('credential_unavailable')
            import firebase_admin
            from firebase_admin import credentials
            verifier = ProductionFirebaseIdTokenVerifier(credentials.Certificate(info))
            server.service = AuthenticatedHospitalAccess(storage, verifier, plan.run, clock=clock.now,
                                                         shared_emergency=plan.shared)
            writer_app = None
            try:
                if plan.delete_credential is not None:
                    writer_info = load_service_account_info(plan.delete_credential)
                    if (service_account_readiness(writer_info) != 'ready'
                            or writer_info['client_email'].casefold() == info['client_email'].casefold()):
                        raise ValueError('auth_delete_credential_unavailable')
                    writer_app = firebase_admin.initialize_app(credentials.Certificate(writer_info), {
                        'projectId': PRODUCTION_AUTH_PROJECT_ID,
                        'httpTimeout': PRODUCTION_AUTH_HTTP_TIMEOUT_SECONDS,
                    }, name='efrps-development-auth-delete')
                if plan.run is None:
                    server.patient_service = AuthenticatedPatientMonitoring(storage, verifier, clock=clock.now)
                    server.links_service = AuthenticatedAccountLinks(storage, verifier, clock=clock.now)
                    server.accounts_service = AuthenticatedDemoAccounts(
                        storage, verifier, removal=auth_removal(verifier.app, writer_app),
                    )
                print(f'authenticated_hospital_ready port={PORT} run_id={plan.run or "all"}', flush=True)
                print('identity=real_firebase role_source=operator_emulator_fixture not_production_role_verification no_send', flush=True)
                if plan.run is None:
                    print(f'firebase_auth_deletion={"credential_configured" if writer_app is not None else "reader_only"}',
                          flush=True)
                server.serve_forever()
            finally:
                if writer_app is not None:
                    firebase_admin.delete_app(writer_app)
                enrollment._delete_owned_auth_app()
    except KeyboardInterrupt:
        pass
    except Exception:
        print('FAIL authenticated_hospital_unavailable', file=sys.stderr)
        raise SystemExit(2) from None


if __name__ == '__main__':
    main()
