/// Hospital response-update status labels for presentation forms.
///
/// These are hospital operational labels only. They are not Python fall-event
/// states (for example EMERGENCY_USER_REQUESTED) and must not replace or
/// alter an incident's original emergency reason.
enum HospitalResponseStatus {
  acknowledged('Acknowledged'),
  preparingResponse('Preparing Response'),
  ambulanceDispatched('Ambulance Dispatched'),
  unableToRespond('Unable to Respond');

  const HospitalResponseStatus(this.label);

  /// Exact UI label shown in the response-status dropdown.
  final String label;

  /// Agreed dropdown options in display order.
  static const List<HospitalResponseStatus> dropdownValues =
      HospitalResponseStatus.values;
}
