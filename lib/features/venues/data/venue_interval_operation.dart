import '../../reservations/data/reservation_operation.dart';

enum VenueIntervalKind {
  opening(
    'ADD_SECTION_OPEN_WINDOW',
    'add_section_open_window',
    'openWindow',
    'Açık saat',
  ),
  manualBlock(
    'CREATE_MANUAL_CALENDAR_BLOCK',
    'create_manual_calendar_block',
    'calendarBlock',
    'Manuel kapatma',
  ),
  externalReservation(
    'CREATE_EXTERNAL_RESERVATION',
    'create_external_reservation',
    'reservation',
    'Dış rezervasyon',
  );

  const VenueIntervalKind(
    this.operationType,
    this.rpc,
    this.resultKey,
    this.label,
  );

  final String operationType;
  final String rpc;
  final String resultKey;
  final String label;
}

class VenueIntervalRequest {
  VenueIntervalRequest({
    required this.ownerId,
    required this.requestId,
    required this.sectionId,
    required this.startsAt,
    required this.endsAt,
    required this.kind,
    this.peopleCount,
  }) {
    readReservationUuid(requestId);
    readReservationUuid(sectionId);
    if (!startsAt.isUtc || !endsAt.isUtc || !endsAt.isAfter(startsAt)) {
      throw const FormatException('Invalid venue interval');
    }
    if (peopleCount case final count?
        when kind != VenueIntervalKind.externalReservation ||
            count < 1 ||
            count > 2147483647) {
      throw const FormatException('Invalid venue reservation people count');
    }
  }

  final String ownerId;
  final String requestId;
  final String sectionId;
  final DateTime startsAt;
  final DateTime endsAt;
  final VenueIntervalKind kind;
  final int? peopleCount;

  Map<String, Object?> get rpcParameters => {
    'p_client_request_id': requestId,
    'p_section_id': sectionId,
    'p_starts_at': startsAt.toIso8601String(),
    'p_ends_at': endsAt.toIso8601String(),
    if (kind == VenueIntervalKind.externalReservation)
      'p_people_count': peopleCount,
  };
}

enum VenueIntervalOutcome {
  unknown,
  active,
  inactive,
  rejected,
  invalidInterval,
  capacity,
  missingCoverage,
  conflict,
}

VenueIntervalOutcome readVenueIntervalOutcome(
  VenueIntervalRequest request,
  Map<String, dynamic>? row,
) {
  if (row != null &&
      row['ok'] == true &&
      row['clientRequestId'] == request.requestId) {
    if (row['resultState'] == 'NOT_YET_KNOWN') {
      return VenueIntervalOutcome.unknown;
    }
    if (row['operation']
        case {
          'type': final String operationType,
          'outcome': final String outcome,
        }
        when row['resultState'] == 'KNOWN' &&
            operationType == request.kind.operationType) {
      if (outcome == 'REJECTED') {
        final operation = row['operation'] as Map;
        return switch (operation['reasonCode']) {
          'INVALID_INTERVAL' => VenueIntervalOutcome.invalidInterval,
          'CAPACITY_NOT_SATISFIED' => VenueIntervalOutcome.capacity,
          'OPEN_COVERAGE_REQUIRED' => VenueIntervalOutcome.missingCoverage,
          'TIME_CONFLICT' => VenueIntervalOutcome.conflict,
          _ => VenueIntervalOutcome.rejected,
        };
      }
      if (row[request.kind.resultKey]
          case {
            'sectionId': final String sectionId,
            'startsAt': final String startsAt,
            'endsAt': final String endsAt,
            'active': final bool active,
          }
          when outcome == 'SUCCEEDED') {
        if (sectionId == request.sectionId &&
            DateTime.tryParse(startsAt) == request.startsAt &&
            DateTime.tryParse(endsAt) == request.endsAt &&
            (request.kind != VenueIntervalKind.externalReservation ||
                (row['reservation'] as Map)['peopleCount'] ==
                    request.peopleCount)) {
          return active
              ? VenueIntervalOutcome.active
              : VenueIntervalOutcome.inactive;
        }
      }
    }
  }
  throw const FormatException('Unexpected venue interval result');
}
