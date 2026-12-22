import 'package:supabase_flutter/supabase_flutter.dart';

import '../../reservations/data/reservation_operation.dart';
import 'venue_interval_operation.dart';
import 'venue_reservation_detail.dart';
import 'venue_reservation_list.dart';

class VenueCalendarRepository {
  const VenueCalendarRepository(this._client);

  final SupabaseClient _client;

  Future<bool> hasAssignment(String ownerId) async {
    final row = await _call(ownerId, 'get_my_venue_assignment', const {});
    if (row == null) return false;
    readReservationUuid(row['venueId']);
    return true;
  }

  Future<void> cancelVenueReservation(
    String ownerId,
    String reservationId,
    VenueCancellationMode mode,
    String reason,
  ) async {
    final requestId = newReservationRequestId();
    final row = await _call(ownerId, 'cancel_venue_reservation', {
      'p_request_id': requestId,
      'p_reservation_id': reservationId,
      'p_cancellation_kind': mode.apiValue,
      'p_reason': reason,
      'p_confirm_cancellation': true,
    });
    if (row == null ||
        row['ok'] != true ||
        row['requestId'] != requestId ||
        (row['effect'] != 'CANCELLED' &&
            row['effect'] != 'ALREADY_CANCELLED')) {
      throw const FormatException('Invalid venue cancellation response');
    }
    final reservation = row['reservation'];
    if (reservation is! Map<String, dynamic> ||
        reservation['reservationId'] != reservationId ||
        readBookingStatus(reservation['status']) == BookingStatus.confirmed) {
      throw const FormatException('Venue cancellation response does not match');
    }
  }

  Future<VenueReservationDetail> readReservationDetail(
    String ownerId,
    String reservationId,
  ) async {
    final requestId = newReservationRequestId();
    final row = await _call(ownerId, 'get_reservation_detail', {
      'p_request_id': requestId,
      'p_reservation_id': reservationId,
      'p_access_context': 'VENUE',
    });
    if (row == null) {
      throw const FormatException('Venue reservation detail is missing');
    }
    return VenueReservationDetail.fromJson(
      row,
      requestId: requestId,
      reservationId: reservationId,
    );
  }

  Future<VenueReservationPage> listReservations(
    String ownerId, {
    required VenueReservationView view,
    required int offset,
    VenueReservationSource? source,
    String? sectionId,
    DateTime? rangeStart,
    DateTime? rangeEnd,
  }) async {
    const limit = 20;
    final requestId = newReservationRequestId();
    final row = await _call(ownerId, 'list_venue_reservations', {
      'p_request_id': requestId,
      'p_view': view.apiValue,
      'p_limit': limit,
      'p_offset': offset,
      'p_source': source?.apiValue,
      'p_section_id': sectionId,
      'p_range_start': rangeStart?.toIso8601String(),
      'p_range_end': rangeEnd?.toIso8601String(),
    });
    if (row == null) {
      throw const FormatException('Venue reservation list is missing');
    }
    return VenueReservationPage.fromJson(
      row,
      requestId: requestId,
      limit: limit,
      offset: offset,
    );
  }

  Future<VenueIntervalOutcome> createInterval(
    VenueIntervalRequest request,
  ) async => readVenueIntervalOutcome(
    request,
    await _call(request.ownerId, request.kind.rpc, request.rpcParameters),
  );

  Future<VenueIntervalOutcome> readIntervalOutcome(
    VenueIntervalRequest request,
  ) async => readVenueIntervalOutcome(
    request,
    await _call(request.ownerId, 'get_venue_operation_result', {
      'p_client_request_id': request.requestId,
    }),
  );

  Future<void> removeOpenWindow(String ownerId, String openWindowId) =>
      _deactivateInterval(ownerId, openWindowId, reopen: false);

  Future<void> reopenCalendarBlock(String ownerId, String blockId) =>
      _deactivateInterval(ownerId, blockId, reopen: true);

  Future<void> _deactivateInterval(
    String ownerId,
    String intervalId, {
    required bool reopen,
  }) async {
    final requestId = newReservationRequestId();
    final function = reopen
        ? 'reopen_calendar_block'
        : 'remove_section_open_window';
    final parameter = reopen ? 'p_block_id' : 'p_open_window_id';
    final effects = reopen
        ? const {'REOPENED', 'ALREADY_REOPENED'}
        : const {'REMOVED', 'ALREADY_REMOVED'};
    final row = await _call(ownerId, function, {
      'p_request_id': requestId,
      parameter: intervalId,
    });
    if (row == null ||
        row['ok'] != true ||
        row['requestId'] != requestId ||
        !effects.contains(row['effect'])) {
      throw const FormatException('Unexpected calendar interval response');
    }
    final interval = row[reopen ? 'calendarBlock' : 'openWindow'];
    if (interval is! Map<String, dynamic> ||
        interval[reopen ? 'blockId' : 'openWindowId'] != intervalId ||
        interval[reopen ? 'reopenedAt' : 'removedAt'] is! String) {
      throw const FormatException('Calendar interval response does not match');
    }
  }

  Future<VenueCalendar> readDay(String ownerId, DateTime day) async {
    final requestId = newReservationRequestId();
    // The date picker holds a calendar date, independent of the device offset.
    final startsAt = DateTime.utc(
      day.year,
      day.month,
      day.day,
    ).subtract(const Duration(hours: 3));
    final row = await _call(ownerId, 'get_venue_calendar', {
      'p_request_id': requestId,
      'p_range_start': startsAt.toIso8601String(),
      'p_range_end': startsAt.add(const Duration(days: 1)).toIso8601String(),
    });
    if (row == null ||
        row['requestId'] != requestId ||
        row['ok'] != true ||
        row['timeZone'] != 'Europe/Istanbul') {
      throw const FormatException('Unexpected venue calendar response');
    }
    return VenueCalendar.fromJson(row);
  }

  Future<Map<String, dynamic>?> _call(
    String ownerId,
    String function, [
    Map<String, Object?>? parameters,
  ]) async {
    final session = _sessionFor(ownerId);
    final response = await _client
        .rpc<Map<String, dynamic>?>(function, params: parameters)
        .setHeader('Authorization', 'Bearer ${session.accessToken}')
        .retry(enabled: false)
        .timeout(const Duration(seconds: 15));
    _sessionFor(ownerId);
    return response;
  }

  Session _sessionFor(String ownerId) {
    final session = _client.auth.currentSession;
    if (session == null || session.isExpired || session.user.id != ownerId) {
      throw StateError('Venue calendar session is unavailable');
    }
    return session;
  }
}

class VenueCalendar {
  VenueCalendar.fromJson(Map<String, dynamic> row)
    : venueId = (row['venue'] as Map<String, dynamic>)['venueId'] as String?,
      venueName = _readString((row['venue'] as Map<String, dynamic>)['name']),
      sectionNames = Map.unmodifiable({
        for (final section in _rows(row['sections']))
          readReservationUuid(section['sectionId']): _readString(
            section['name'],
          ),
      }),
      openWindows = _intervals(
        row['openWindows'],
        (_) => 'Açık saat',
        idKey: 'openWindowId',
      ),
      reservations = _intervals(
        row['reservations'],
        _reservationLabel,
        idKey: 'reservationId',
      ),
      blocks = _intervals(
        row['calendarBlocks'],
        (block) => switch (block['reasonType']) {
          'MANUAL' => 'Manuel kapatma',
          'VENUE_CANCELLATION' => 'İşletme iptali sonrası kapatma',
          _ => throw const FormatException('Unknown calendar block reason'),
        },
        idKey: 'blockId',
      );

  final String? venueId;
  final String venueName;
  final Map<String, String> sectionNames;
  final List<VenueCalendarInterval> openWindows;
  final List<VenueCalendarInterval> reservations;
  final List<VenueCalendarInterval> blocks;

  static String _reservationLabel(Map<String, dynamic> row) =>
      switch (readBookingStatus(row['status'])) {
        BookingStatus.confirmed => switch (row['source']) {
          'APP' => 'Uygulama rezervasyonu',
          'EXTERNAL' => 'Dış rezervasyon',
          _ => throw const FormatException('Unknown reservation source'),
        },
        BookingStatus.cancelledByCustomer => 'Müşteri tarafından iptal edildi',
        BookingStatus.cancelledByVenue => 'İşletme tarafından iptal edildi',
      };

  static List<VenueCalendarInterval> _intervals(
    Object? value,
    String Function(Map<String, dynamic>) label, {
    required String idKey,
  }) => List.unmodifiable([
    for (final row in _rows(value))
      VenueCalendarInterval._(
        row,
        label(row),
        id: readReservationUuid(row[idKey]),
      ),
  ]);

  static Iterable<Map<String, dynamic>> _rows(Object? value) =>
      (value as List<dynamic>).cast<Map<String, dynamic>>();

  static String _readString(Object? value) {
    if (value is String && value.trim().isNotEmpty) return value;
    throw const FormatException('Expected a calendar label');
  }
}

class VenueCalendarInterval {
  VenueCalendarInterval._(
    Map<String, dynamic> row,
    this.label, {
    required this.id,
  }) : sectionId = readReservationUuid(row['sectionId']),
       startsAt = _readTime(row['startsAt']),
       endsAt = _readTime(row['endsAt']),
       cleanupEndsAt = row['status'] == 'CONFIRMED'
           ? _readTime(row['cleanupEndsAt'])
           : null;

  final String sectionId;
  final String id;
  final String label;
  final DateTime startsAt;
  final DateTime endsAt;
  final DateTime? cleanupEndsAt;

  static DateTime _readTime(Object? value) {
    final time = value is String ? DateTime.tryParse(value) : null;
    if (time != null && time.isUtc) return time;
    throw const FormatException('Expected a calendar time with an offset');
  }
}
