import '../../reservations/data/reservation_operation.dart';

enum VenueReservationView {
  all('ALL', 'Tümü'),
  upcoming('UPCOMING', 'Yaklaşan'),
  ongoing('ONGOING', 'Devam eden'),
  past('PAST', 'Geçmiş'),
  cancelled('CANCELLED', 'İptal edilen');

  const VenueReservationView(this.apiValue, this.label);
  final String apiValue;
  final String label;
}

enum VenueReservationSource {
  app('APP', 'Uygulama rezervasyonu'),
  external('EXTERNAL', 'Dış rezervasyon');

  const VenueReservationSource(this.apiValue, this.label);
  final String apiValue;
  final String label;
}

class VenueReservationPage {
  VenueReservationPage.fromJson(
    Map<String, dynamic> json, {
    required String requestId,
    required int limit,
    required int offset,
  }) : sections = Map.unmodifiable({
         for (final section
             in (json['sections'] as List).cast<Map<String, dynamic>>())
           readReservationUuid(section['sectionId']): section['name'] as String,
       }),
       items = List.unmodifiable(
         (json['items'] as List).cast<Map<String, dynamic>>().map(
           VenueReservationRow.fromJson,
         ),
       ) {
    final page = json['page'] as Map;
    if (json['ok'] != true ||
        json['requestId'] != requestId ||
        json['timeZone'] != 'Europe/Istanbul' ||
        page['limit'] != limit ||
        page['offset'] != offset ||
        items.length > limit) {
      throw const FormatException('Invalid venue reservation page');
    }
    hasMore = page['hasMore'] as bool;
    if (hasMore && items.length != limit) {
      throw const FormatException('Incomplete venue reservation page');
    }
  }

  final Map<String, String> sections;
  final List<VenueReservationRow> items;
  late final bool hasMore;
}

class VenueReservationRow {
  VenueReservationRow.fromJson(Map<String, dynamic> json)
    : id = readReservationUuid(json['reservationId']),
      sectionName = json['sectionName'] as String,
      source = VenueReservationSource.values.singleWhere(
        (source) => source.apiValue == json['source'],
      ),
      startsAt = readInstant(json['startsAt']),
      endsAt = readInstant(json['endsAt']),
      cleanupEndsAt = readInstant(json['cleanupEndsAt']),
      status = readBookingStatus(json['status']),
      phase = VenueReservationView.values.singleWhere(
        (view) =>
            view != VenueReservationView.all &&
            view.apiValue == json['timePhase'],
      ),
      peopleCount = json['peopleCount'] as int?,
      totalKurus = json['totalKurus'] as int?;

  final String id;
  final String sectionName;
  final VenueReservationSource source;
  final DateTime startsAt;
  final DateTime endsAt;
  final DateTime cleanupEndsAt;
  final BookingStatus status;
  final VenueReservationView phase;
  final int? peopleCount;
  final int? totalKurus;

  String get statusLabel => switch (status) {
    BookingStatus.confirmed => phase.label,
    BookingStatus.cancelledByCustomer => 'Müşteri tarafından iptal edildi',
    BookingStatus.cancelledByVenue => 'İşletme tarafından iptal edildi',
  };

  static DateTime readInstant(Object? value) {
    final instant = value is String ? DateTime.tryParse(value) : null;
    if (instant != null && instant.isUtc) return instant;
    throw const FormatException('Expected a reservation time with an offset');
  }
}
