/// Runtime-aligned confirmation actions and outcomes for the local demo.
///
/// Labels match [ai/runtime/fall_events.py]. This demo does not replace the
/// Python fall-decision engine.
enum FallConfirmationAction {
  imOk('IM_OK'),
  callForHelp('CALL_FOR_HELP'),
  noResponse('NO_RESPONSE');

  const FallConfirmationAction(this.code);

  /// Frozen runtime action code.
  final String code;
}

/// Event status codes matching the Python reference runtime.
enum FallConfirmationStatus {
  possibleFall('POSSIBLE_FALL'),
  dismissed('DISMISSED'),
  emergencyUserRequested('EMERGENCY_USER_REQUESTED'),
  emergencyNoResponse('EMERGENCY_NO_RESPONSE');

  const FallConfirmationStatus(this.code);

  /// Frozen runtime status code.
  final String code;

  bool get isFinal =>
      this == FallConfirmationStatus.dismissed ||
      this == FallConfirmationStatus.emergencyUserRequested ||
      this == FallConfirmationStatus.emergencyNoResponse;

  bool get isEmergency =>
      this == FallConfirmationStatus.emergencyUserRequested ||
      this == FallConfirmationStatus.emergencyNoResponse;
}

FallConfirmationStatus statusForAction(FallConfirmationAction action) {
  switch (action) {
    case FallConfirmationAction.imOk:
      return FallConfirmationStatus.dismissed;
    case FallConfirmationAction.callForHelp:
      return FallConfirmationStatus.emergencyUserRequested;
    case FallConfirmationAction.noResponse:
      return FallConfirmationStatus.emergencyNoResponse;
  }
}
