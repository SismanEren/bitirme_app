import 'reservation_operation.dart';

enum ReservationTimePhase { upcoming, ongoing, past, cancelled }

class CustomerReservation {
  CustomerReservation.fromJson(Map<String, dynamic> row)
    : id = readReservationUuid(row['reservationId']),
      venueName = _readName(row['venueName']),
      sectionName = _readName(row['sectionName']),
      startsAt = _readTime(row['startsAt']),
      endsAt = _readTime(row['endsAt']),
      peopleCount = _readInteger(row['peopleCount']),
      totalKurus = _readInteger(row['totalKurus']),
      status = readBookingStatus(row['status']),
      timePhase = switch (row['timePhase']) {
        'UPCOMING' => ReservationTimePhase.upcoming,
        'ONGOING' => ReservationTimePhase.ongoing,
        'PAST' => ReservationTimePhase.past,
        'CANCELLED' => ReservationTimePhase.cancelled,
        _ => throw const FormatException('Unknown reservation phase'),
      } {
    if (row['source'] != 'APP' ||
        row['currency'] != 'TRY' ||
        peopleCount < 1 ||
        totalKurus < 0 ||
        !endsAt.isAfter(startsAt) ||
        (status == BookingStatus.confirmed) ==
            (timePhase == ReservationTimePhase.cancelled)) {
      throw const FormatException('Invalid customer reservation');
    }
  }

  CustomerReservation.withCancellation(
    CustomerReservation original,
    this.status,
  ) : id = original.id,
      venueName = original.venueName,
      sectionName = original.sectionName,
      startsAt = original.startsAt,
      endsAt = original.endsAt,
      peopleCount = original.peopleCount,
      totalKurus = original.totalKurus,
      timePhase = ReservationTimePhase.cancelled;

  final String id;
  final String venueName;
  final String sectionName;
  final DateTime startsAt;
  final DateTime endsAt;
  final int peopleCount;
  final int totalKurus;
  final BookingStatus status;
  final ReservationTimePhase timePhase;

  DateTime get cancellationDeadline =>
      startsAt.subtract(const Duration(hours: 12));

  bool canCancelAt(DateTime evaluatedAt) =>
      status == BookingStatus.confirmed &&
      !evaluatedAt.isAfter(cancellationDeadline);
}

class CustomerReservationPage {
  CustomerReservationPage.fromJson({
    required String requestId,
    required int limit,
    required this.offset,
    required Map<String, dynamic> row,
  }) : items = List.unmodifiable(_readItems(row['items'])),
       hasMore = _readPage(row['page'], limit, offset),
       evaluatedAt = _readTime(row['evaluatedAt']) {
    if (row['ok'] != true ||
        row['requestId'] != requestId ||
        row['timeZone'] != 'Europe/Istanbul' ||
        items.length > limit ||
        (hasMore && items.length != limit)) {
      throw const FormatException('Unexpected reservation list response');
    }
  }

  final List<CustomerReservation> items;
  final int offset;
  final bool hasMore;
  final DateTime evaluatedAt;

  static List<CustomerReservation> _readItems(Object? items) {
    if (items is! List) throw const FormatException('Expected reservations');
    return [
      for (final item in items)
        if (item is Map<String, dynamic>)
          CustomerReservation.fromJson(item)
        else
          throw const FormatException('Expected a reservation'),
    ];
  }

  static bool _readPage(Object? page, int limit, int offset) {
    if (page
        case {
          'limit': int returnedLimit,
          'offset': int returnedOffset,
          'hasMore': bool hasMore,
        }
        when limit == returnedLimit && offset == returnedOffset) {
      return hasMore;
    }
    throw const FormatException('Unexpected reservation page');
  }
}

class CustomerVenueCancellation {
  factory CustomerVenueCancellation.fromJson({
    required String requestId,
    required String reservationId,
    required Map<String, dynamic> row,
  }) {
    if (row['ok'] != true ||
        row['requestId'] != requestId ||
        row['accessContext'] != 'CUSTOMER' ||
        row['timeZone'] != 'Europe/Istanbul' ||
        row['reservation'] is! Map<String, dynamic>) {
      throw const FormatException('Unexpected cancellation detail response');
    }

    final reservation = row['reservation'] as Map<String, dynamic>;
    if (readReservationUuid(reservation['reservationId']) != reservationId ||
        reservation['source'] != 'APP' ||
        reservation['status'] != 'CANCELLED_BY_VENUE') {
      throw const FormatException('Unexpected cancelled reservation');
    }

    return switch (reservation['cancellation']) {
      {
        'actorRole': 'VENUE',
        'kind': final String kind,
        'reason': final String reason,
        'cancelledAt': final String date,
      }
          when (kind == 'NORMAL' ||
                  kind == 'EXCEPTIONAL_SERVICE_UNAVAILABLE') &&
              reason.trim().isNotEmpty =>
        CustomerVenueCancellation._(
          reason: reason,
          cancelledAt: _readTime(date),
          exceptional: kind == 'EXCEPTIONAL_SERVICE_UNAVAILABLE',
        ),
      {
        'actorRole': 'VENUE',
        'kind': null,
        'reason': null,
        'cancelledAt': null,
      } =>
        const CustomerVenueCancellation._(),
      _ => throw const FormatException('Invalid venue cancellation details'),
    };
  }

  const CustomerVenueCancellation._({
    this.reason,
    this.cancelledAt,
    this.exceptional = false,
  });

  final String? reason;
  final DateTime? cancelledAt;
  final bool exceptional;
}

class CustomerCancellationResult {
  CustomerCancellationResult.fromJson({
    required String requestId,
    required String reservationId,
    required Map<String, dynamic> row,
  }) : evaluatedAt = _readTime(row['evaluatedAt']),
       status = _readStatus(row, requestId, reservationId);

  final DateTime evaluatedAt;

  /// Null when the server rejected the cancellation because the window closed.
  final BookingStatus? status;

  static BookingStatus? _readStatus(
    Map<String, dynamic> row,
    String requestId,
    String reservationId,
  ) {
    if (row['requestId'] == requestId) {
      if (row['ok'] == false &&
          row['code'] == 'CUSTOMER_CANCELLATION_WINDOW_CLOSED') {
        return null;
      }
      final reservation = row['reservation'];
      if (row['ok'] == true &&
          reservation is Map<String, dynamic> &&
          readReservationUuid(reservation['reservationId']) == reservationId) {
        final status = readBookingStatus(reservation['status']);
        if ((row['effect'] == 'ALREADY_CANCELLED' &&
                status != BookingStatus.confirmed) ||
            (row['effect'] == 'CANCELLED' &&
                status == BookingStatus.cancelledByCustomer)) {
          return status;
        }
      }
    }
    throw const FormatException('Unexpected reservation cancellation response');
  }
}

String _readName(Object? value) {
  if (value is String && value.trim().isNotEmpty) return value;
  throw const FormatException('Expected a name');
}

DateTime _readTime(Object? value) {
  final instant = value is String ? DateTime.tryParse(value) : null;
  if (instant != null && instant.isUtc) return instant;
  throw const FormatException('Expected a time with an offset');
}

int _readInteger(Object? value) {
  if (value is int) return value;
  throw const FormatException('Expected an integer');
}
