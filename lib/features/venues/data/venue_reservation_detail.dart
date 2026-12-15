import 'venue_reservation_list.dart';

enum VenueCancellationMode {
  normal('NORMAL', 'Olağan iptal'),
  exceptionalServiceUnavailable(
    'EXCEPTIONAL_SERVICE_UNAVAILABLE',
    'İstisnai hizmet verememe',
  );

  const VenueCancellationMode(this.apiValue, this.label);
  final String apiValue;
  final String label;

  static VenueCancellationMode? read(Object? value) => value == null
      ? null
      : values.singleWhere((mode) => mode.apiValue == value);
}

class VenueReservationDetail {
  factory VenueReservationDetail.fromJson(
    Map<String, dynamic> json, {
    required String requestId,
    required String reservationId,
  }) {
    final row = json['reservation'] as Map<String, dynamic>;
    if (json['ok'] != true ||
        json['requestId'] != requestId ||
        json['accessContext'] != 'VENUE' ||
        json['timeZone'] != 'Europe/Istanbul' ||
        row['reservationId'] != reservationId) {
      throw const FormatException('Invalid business reservation detail');
    }
    return VenueReservationDetail._(
      row,
      json['actions'] as Map<String, dynamic>,
    );
  }

  VenueReservationDetail._(
    Map<String, dynamic> row,
    Map<String, dynamic> actions,
  ) : reservation = VenueReservationRow.fromJson(row),
      venueName = row['venueName'] as String,
      contact = switch (row['contactSnapshot']) {
        {
          'firstName': final String first,
          'lastName': final String last,
          'phone': final String phone,
        } =>
          (name: '$first $last', phone: phone),
        null => null,
        _ => throw const FormatException('Invalid reservation contact'),
      },
      currentPhone = row['currentVerifiedPhone'] as String?,
      priceItems = List.unmodifiable([
        for (final price
            in (row['priceItems'] as List).cast<Map<String, dynamic>>())
          (
            name: price['name'] as String,
            quantity: price['quantity'] as int,
            totalKurus: price['totalKurus'] as int,
          ),
      ]),
      cancelledAt = switch (row['cancellation']) {
        {'cancelledAt': final String date} => VenueReservationRow.readInstant(
          date,
        ),
        _ => null,
      },
      cancellationReason = switch (row['cancellation']) {
        {'reason': final String reason} => reason,
        _ => null,
      },
      completedVenueCancellation = switch (row['cancellation']) {
        {'actorRole': 'VENUE', 'kind': final String kind} =>
          VenueCancellationMode.read(kind),
        _ => null,
      },
      normalCancellationUntil = VenueReservationRow.readInstant(
        actions['normalCancellationUntil'],
      ),
      cancellationMode = VenueCancellationMode.read(
        actions['venueCancellationMode'],
      );

  final VenueReservationRow reservation;
  final String venueName;
  final ({String name, String phone})? contact;
  final String? currentPhone;
  final List<({String name, int quantity, int totalKurus})> priceItems;
  final DateTime? cancelledAt;
  final String? cancellationReason;
  final VenueCancellationMode? completedVenueCancellation;
  final DateTime normalCancellationUntil;
  final VenueCancellationMode? cancellationMode;
}
