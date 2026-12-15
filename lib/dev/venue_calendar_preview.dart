import '../features/venues/data/venue_calendar_repository.dart';
import '../features/venues/data/venue_interval_operation.dart';
import '../features/venues/data/venue_reservation_detail.dart';
import '../features/venues/data/venue_reservation_list.dart';

/// Read-only fixtures for the opt-in debug build. Never uses the live client or journal.
class VenueCalendarPreview implements VenueCalendarRepository {
  static const _section = '4910d172-3d41-4cd0-9960-231045678003';
  static const _name = 'Bulut Köşkü';
  static const _sections = [
    {'sectionId': _section, 'name': 'Köşk Salonu'},
  ];
  final _today = DateTime.now().toUtc().add(const Duration(hours: 3));
  String _time(DateTime date, int hour, [int minute = 0]) => DateTime.utc(
    date.year,
    date.month,
    date.day,
    hour - 3,
    minute,
  ).toIso8601String();

  late final _examples = [
    for (final offset in [0, 1])
      {
        'reservationId': '11be2d7a-f515-42f1-a790-8d1378ef9e0$offset',
        'source': 'EXTERNAL',
        'status': 'CONFIRMED',
        'sectionName': 'Köşk Salonu',
        'sectionId': _section,
        'venueName': _name,
        'startsAt': _time(_today.add(Duration(days: offset)), 10 + offset * 4),
        'endsAt': _time(_today.add(Duration(days: offset)), 11 + offset * 4),
        'cleanupEndsAt': _time(
          _today.add(Duration(days: offset)),
          12 + offset * 4,
        ),
        'peopleCount': 20 + offset * 5,
        'priceItems': <Map<String, dynamic>>[],
      },
  ];
  List<Map<String, dynamic>> get _rows {
    final now = DateTime.now().toUtc();
    return [
      for (final row in _examples)
        {
          ...row,
          'timePhase': now.isBefore(DateTime.parse(row['startsAt'] as String))
              ? 'UPCOMING'
              : now.isBefore(DateTime.parse(row['endsAt'] as String))
              ? 'ONGOING'
              : 'PAST',
        },
    ];
  }

  @override
  Future<VenueCalendar> readDay(String ownerId, DateTime day) async {
    final date = _time(day, 12).substring(0, 10);
    return VenueCalendar.fromJson({
      'venue': {'name': _name},
      'sections': _sections,
      'openWindows': [
        {
          'openWindowId': '7371dfba-720c-4ff2-b534-3cbd417c397b',
          'sectionId': _section,
          'startsAt': _time(day, 9),
          'endsAt': _time(day, 19),
        },
      ],
      'reservations': [
        for (final row in _rows)
          if ((row['startsAt'] as String).startsWith(date)) row,
      ],
      'calendarBlocks': [
        if (date == _time(_today, 12).substring(0, 10))
          {
            'blockId': 'b9000000-0000-4000-8000-000000000205',
            'reasonType': 'MANUAL',
            'sectionId': _section,
            'startsAt': _time(day, 15, 15),
            'endsAt': _time(day, 15, 45),
          },
      ],
    });
  }

  @override
  Future<VenueReservationPage> listReservations(
    String ownerId, {
    required VenueReservationView view,
    required int offset,
    VenueReservationSource? source,
    String? sectionId,
    DateTime? rangeStart,
    DateTime? rangeEnd,
  }) async {
    final matches = _rows.where((row) {
      final start = DateTime.parse(row['startsAt'] as String);
      return (source == null || source.apiValue == row['source']) &&
          (view == VenueReservationView.all ||
              view.apiValue == row['timePhase']) &&
          (sectionId == null || sectionId == _section) &&
          (rangeStart == null || !start.isBefore(rangeStart)) &&
          (rangeEnd == null || start.isBefore(rangeEnd));
    });
    return VenueReservationPage.fromJson(
      {
        'ok': true,
        'requestId': 'preview',
        'timeZone': 'Europe/Istanbul',
        'sections': _sections,
        'page': {'limit': 20, 'offset': offset, 'hasMore': false},
        'items': matches.skip(offset).toList(),
      },
      requestId: 'preview',
      limit: 20,
      offset: offset,
    );
  }

  @override
  Future<VenueReservationDetail> readReservationDetail(
    String ownerId,
    String reservationId,
  ) async {
    final row = _rows.singleWhere((r) => r['reservationId'] == reservationId);
    return VenueReservationDetail.fromJson(
      {
        'ok': true,
        'requestId': 'preview',
        'timeZone': 'Europe/Istanbul',
        'accessContext': 'VENUE',
        'reservation': row,
        'actions': {
          'venueCancellationMode': null,
          'normalCancellationUntil': DateTime.parse(row['startsAt'] as String)
              .subtract(const Duration(hours: 12))
              .toIso8601String(),
        },
      },
      requestId: 'preview',
      reservationId: reservationId,
    );
  }

  @override
  Future<bool> hasAssignment(String ownerId) async => false;
  Never _readOnly() => throw UnsupportedError('Salt okunur önizleme');
  @override
  Future<void> removeOpenWindow(String ownerId, String openWindowId) =>
      _readOnly();
  @override
  Future<void> reopenCalendarBlock(String ownerId, String blockId) =>
      _readOnly();
  @override
  Future<void> cancelVenueReservation(
    String ownerId,
    String reservationId,
    VenueCancellationMode mode,
    String reason,
  ) => _readOnly();
  @override
  Future<VenueIntervalOutcome> createInterval(VenueIntervalRequest request) =>
      _readOnly();
  @override
  Future<VenueIntervalOutcome> readIntervalOutcome(
    VenueIntervalRequest request,
  ) => _readOnly();
}
