"""Emergency demo: read-only incident mode or opt-in real FCM enrollment.

HTTP 18273, same explicitly selected Firestore emulator 8280. The older
18272 listener and its routes remain unchanged. No dispatch endpoint.
"""

import os
import sys
from http.server import ThreadingHTTPServer

from firebase_admin import credentials

from ai.runtime.records.authorized_emergency_incident import (
    AuthorizedEmergencyIncidentService, READ_ACTION, READ_PATH,
    BINDING_READ_ACTION, BINDING_READ_PATH,
    RECENT_ACTION, RECENT_PATH,
)
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.fcm_http_v1 import load_service_account_info, service_account_readiness
from ai.runtime.records.production_auth_verifier import (
    PRODUCTION_AUTH_PROJECT_ID, ProductionAuthRejected, ProductionFirebaseIdTokenVerifier,
)
from ai.runtime.records.production_registration_confirmation import verified_enrollment_uid
from ai.verification import serve_authenticated_enrollment as enrollment
from ai.verification.authenticated_enrollment_local import (
    EMULATOR_PROJECT, HOST, AuthenticatedEnrollmentRefused, parse_options, require_caretaker_uid,
    require_active_emulator_profile,
)

PORT = 18273


class EmergencyDemoHandler(enrollment.AuthenticatedEnrollmentHandler):
    actions = {**enrollment.AuthenticatedEnrollmentHandler.actions,
               READ_PATH: READ_ACTION, BINDING_READ_PATH: BINDING_READ_ACTION,
               RECENT_PATH: RECENT_ACTION}


class EmergencyDemoServer(enrollment.AuthenticatedEnrollmentServer):
    def __init__(self):
        ThreadingHTTPServer.__init__(self, (HOST, PORT), EmergencyDemoHandler)


class IncidentReadOnlyHandler(enrollment.AuthenticatedEnrollmentHandler):
    actions = {READ_PATH: READ_ACTION, RECENT_PATH: RECENT_ACTION}


class IncidentReadOnlyServer(enrollment.AuthenticatedEnrollmentServer):
    def __init__(self):
        ThreadingHTTPServer.__init__(self, (HOST, PORT), IncidentReadOnlyHandler)


class IncidentReadIdentity:
    project_id = PRODUCTION_AUTH_PROJECT_ID

    def __init__(self, verifier, caretaker_uid):
        self.verifier = enrollment.SelectedCaretakerVerifier(verifier, caretaker_uid)

    def _verified_uid(self, id_token):
        return verified_enrollment_uid(self.verifier, id_token)

    def handle(self, action, *, id_token, body):
        return 404, {'error': 'not_found'}


def run_incident_read_only(args, environment):
    options = parse_options(args, switches={'--real-auth', '--read-only'},
                            values={'--auth-credentials', '--caretaker-uid'})
    credential_path = enrollment._external_path(options['--auth-credentials'])
    uid = require_caretaker_uid(options['--caretaker-uid'])
    host = enrollment.require_environment(environment)
    storage = EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=host)
    with IncidentReadOnlyServer() as server:
        require_active_emulator_profile(storage, uid)
        enrollment._require_fresh_auth_app()
        info = load_service_account_info(credential_path)
        if service_account_readiness(info) != 'ready':
            raise AuthenticatedEnrollmentRefused('credential_unavailable')
        verifier = ProductionFirebaseIdTokenVerifier(credentials.Certificate(info))
        server.service = AuthorizedEmergencyIncidentService(IncidentReadIdentity(verifier, uid), storage)
        print('authenticated_caretaker_history_ready port=18273 mode=read_only', flush=True)
        try:
            server.serve_forever()
        finally:
            enrollment._delete_owned_auth_app()


def main(argv=None):
    try:
        args = list(sys.argv[1:] if argv is None else argv)
        if '--read-only' in args:
            run_incident_read_only(args, os.environ)
            return
        plan = enrollment.parse_authenticated_args(args)
        enrollment.run_authenticated_enrollment(
            plan, os.environ, server_factory=EmergencyDemoServer,
            service_wrapper=AuthorizedEmergencyIncidentService,
        )
    except KeyboardInterrupt:
        return
    except AuthenticatedEnrollmentRefused as exc:
        print(f'FAIL {exc.code}', file=sys.stderr)
        raise SystemExit(2) from None
    except ProductionAuthRejected as exc:
        print(f'FAIL auth_{exc.code}', file=sys.stderr)
        raise SystemExit(2) from None
    except Exception:
        print('FAIL startup_failed', file=sys.stderr)
        raise SystemExit(2) from None


if __name__ == '__main__':
    main()
