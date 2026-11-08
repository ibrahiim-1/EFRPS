"""Opt-in emergency demo: real Auth/FCM enrollment, read-only local incidents.

HTTP 18273, same explicitly selected Firestore emulator 8280. The older
18272 listener and its routes remain unchanged. No dispatch endpoint.
"""

import os
import sys
from http.server import ThreadingHTTPServer

from ai.runtime.records.authorized_emergency_incident import (
    AuthorizedEmergencyIncidentService, READ_ACTION, READ_PATH,
    BINDING_READ_ACTION, BINDING_READ_PATH,
    RECENT_ACTION, RECENT_PATH,
)
from ai.runtime.records.production_auth_verifier import ProductionAuthRejected
from ai.verification import serve_authenticated_enrollment as enrollment
from ai.verification.authenticated_enrollment_local import HOST, AuthenticatedEnrollmentRefused

PORT = 18273


class EmergencyDemoHandler(enrollment.AuthenticatedEnrollmentHandler):
    actions = {**enrollment.AuthenticatedEnrollmentHandler.actions,
               READ_PATH: READ_ACTION, BINDING_READ_PATH: BINDING_READ_ACTION,
               RECENT_PATH: RECENT_ACTION}


class EmergencyDemoServer(enrollment.AuthenticatedEnrollmentServer):
    def __init__(self):
        ThreadingHTTPServer.__init__(self, (HOST, PORT), EmergencyDemoHandler)


def main(argv=None):
    try:
        plan = enrollment.parse_authenticated_args(list(sys.argv[1:] if argv is None else argv))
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
