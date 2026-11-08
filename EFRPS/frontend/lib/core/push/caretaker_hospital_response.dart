import '../../features/hospital/data/hospital_response_status.dart';
import '../emergency_alerts/emergency_alert_parsing.dart';

/// Bounded, read-only hospital information for the already authorized incident.
class CaretakerHospitalResponse {
  const CaretakerHospitalResponse._({
    required this.assignedHospital,
    required this.routingStatus,
    required this.latestResponse,
    required this.dispatchedAt,
  });

  factory CaretakerHospitalResponse.parse(
    Object? value, {
    required String patientId,
    required String incidentId,
  }) {
    final data = _map(value, const {
      'patientId',
      'incidentId',
      'assignedHospital',
      'routingStatus',
      'latestResponse',
      'dispatchedAt',
    });
    if (data['patientId'] != patientId ||
        data['incidentId'] != incidentId ||
        !const {
          'unassigned',
          'waiting_for_location',
          'awaiting_response',
          'acknowledged',
          'ambulance_dispatched',
          'no_hospital_accepted',
        }.contains(data['routingStatus'])) {
      throw const FormatException(
        'Hospital response does not match the incident.',
      );
    }
    final assigned = data['assignedHospital'] == null
        ? null
        : CaretakerHospitalIdentity.parse(data['assignedHospital']);
    final latest = data['latestResponse'] == null
        ? null
        : CaretakerHospitalReport.parse(data['latestResponse']);
    final dispatched = data['dispatchedAt'] == null
        ? null
        : _timestamp(data['dispatchedAt']);
    final routing = data['routingStatus'] as String;
    final hasOffer = const {
      'awaiting_response',
      'acknowledged',
      'ambulance_dispatched',
    }.contains(routing);
    if (hasOffer != (assigned != null) ||
        (routing == 'ambulance_dispatched') != (dispatched != null) ||
        (const {'acknowledged', 'ambulance_dispatched'}.contains(routing) &&
            latest == null)) {
      throw const FormatException('Inconsistent hospital response.');
    }
    if (latest != null) {
      if (latest.status == HospitalResponseStatus.unableToRespond) {
        if (assigned?.id == latest.hospitalId ||
            !const {
              'awaiting_response',
              'no_hospital_accepted',
            }.contains(routing)) {
          throw const FormatException('Invalid hospital handoff.');
        }
      } else if (assigned?.id != latest.hospitalId ||
          assigned?.name != latest.hospitalName ||
          (latest.status == HospitalResponseStatus.ambulanceDispatched
              ? routing != 'ambulance_dispatched' ||
                    dispatched != latest.recordedAt
              : routing != 'acknowledged')) {
        throw const FormatException('Invalid current hospital response.');
      }
    }
    return CaretakerHospitalResponse._(
      assignedHospital: assigned,
      routingStatus: routing,
      latestResponse: latest,
      dispatchedAt: dispatched,
    );
  }

  final CaretakerHospitalIdentity? assignedHospital;
  final String routingStatus;
  final CaretakerHospitalReport? latestResponse;
  final String? dispatchedAt;

  String get routingLabel => switch (routingStatus) {
    'waiting_for_location' => 'Waiting for patient location',
    'awaiting_response' => 'Awaiting hospital response',
    'acknowledged' => 'Hospital acknowledged',
    'ambulance_dispatched' => 'Ambulance Dispatched (hospital-reported)',
    'no_hospital_accepted' => 'No hospital has accepted',
    _ => 'Not assigned',
  };
}

class CaretakerHospitalIdentity {
  const CaretakerHospitalIdentity._(this.id, this.name);
  factory CaretakerHospitalIdentity.parse(Object? value) {
    final data = _map(value, const {'id', 'name'});
    return CaretakerHospitalIdentity._(
      _hospitalId(data['id']),
      _name(data['name']),
    );
  }
  final String id;
  final String name;
}

class CaretakerHospitalReport {
  const CaretakerHospitalReport._(
    this.hospitalId,
    this.hospitalName,
    this.status,
    this.recordedAt,
  );
  factory CaretakerHospitalReport.parse(Object? value) {
    final data = _map(value, const {
      'hospitalId',
      'hospitalName',
      'status',
      'recordedAt',
    });
    final status = switch (data['status']) {
      'acknowledged' => HospitalResponseStatus.acknowledged,
      'preparing_response' => HospitalResponseStatus.preparingResponse,
      'unable_to_respond' => HospitalResponseStatus.unableToRespond,
      'ambulance_dispatched' => HospitalResponseStatus.ambulanceDispatched,
      _ => throw const FormatException('Unknown hospital response.'),
    };
    return CaretakerHospitalReport._(
      _hospitalId(data['hospitalId']),
      _name(data['hospitalName']),
      status,
      _timestamp(data['recordedAt']),
    );
  }
  final String hospitalId;
  final String hospitalName;
  final HospitalResponseStatus status;
  final String recordedAt;
}

Map<String, dynamic> _map(Object? value, Set<String> keys) {
  if (value is! Map<String, dynamic> ||
      value.length != keys.length ||
      value.keys.any((key) => !keys.contains(key))) {
    throw const FormatException('Unexpected hospital fields.');
  }
  return value;
}

String _hospitalId(Object? value) {
  if (value is! String ||
      !RegExp(r'^(city|riverside|hreg-[a-z0-9-]{1,80})$').hasMatch(value)) {
    throw const FormatException('Invalid hospital identity.');
  }
  return value;
}

String _name(Object? value) {
  if (value is! String ||
      value.trim() != value ||
      value.isEmpty ||
      value.runes.length > 100) {
    throw const FormatException('Invalid hospital name.');
  }
  return value;
}

String _timestamp(Object? value) => requireFixedPrecisionUtcCreatedAt(value).$1;
