import 'package:flutter/foundation.dart';

import 'reservation_operation.dart';

class ReservationQuoteRequest {
  ReservationQuoteRequest({
    required this.sectionId,
    required this.startsAt,
    required this.endsAt,
    required this.peopleCount,
    this.mealPackageId,
    List<String> extraServiceIds = const [],
  }) : extraServiceIds = List.unmodifiable(extraServiceIds);

  final String sectionId;
  final DateTime startsAt;
  final DateTime endsAt;
  final int peopleCount;
  final String? mealPackageId;
  final List<String> extraServiceIds;

  Map<String, Object?> rpcParameters(String requestId) => {
    'p_quote_request_id': requestId,
    'p_section_id': sectionId,
    'p_starts_at': startsAt.toUtc().toIso8601String(),
    'p_ends_at': endsAt.toUtc().toIso8601String(),
    'p_people_count': peopleCount,
    'p_meal_package_id': mealPackageId,
    'p_extra_service_ids': extraServiceIds,
  };
}

enum QuotePriceKind { sectionHour, foodPackage, decoration, photography }

typedef QuotePriceItem = ({
  QuotePriceKind kind,
  String? serviceId,
  String name,
  String? description,
  DateTime? startsAt,
  DateTime? endsAt,
  int quantity,
  int unitPriceKurus,
  int totalKurus,
});

class QuoteContact {
  const QuoteContact({
    required this.firstName,
    required this.lastName,
    required this.phone,
  });

  final String firstName;
  final String lastName;
  final String phone;
}

class ReservationQuote {
  const ReservationQuote._({
    required this.id,
    required this.createdAt,
    required this.validUntil,
    required this.venueName,
    required this.sectionName,
    required this.startsAt,
    required this.endsAt,
    required this.cleaningEndsAt,
    required this.peopleCount,
    required this.totalKurus,
    required this.priceItems,
    required this.contact,
    required this.cancelUntil,
    required this.requiresNoCancellationAcknowledgement,
  });

  factory ReservationQuote.fromJson({
    required String requestId,
    required ReservationQuoteRequest request,
    required Map<String, dynamic> row,
  }) {
    if (row['quoteRequestId'] != requestId ||
        row['timeZone'] != 'Europe/Istanbul') {
      throw const FormatException('Unexpected quote response');
    }

    final selection = _object(row['selection']);
    final startsAt = _time(selection['startsAt']);
    final endsAt = _time(selection['endsAt']);
    final cleaningEnd = _time(selection['cleaningEndsAt']);
    final people = _integer(selection['peopleCount']);
    final meal = selection['mealPackage'];
    final extras = _array(selection['extraServices']);
    final extraIds =
        extras.map((item) => readReservationUuid(_object(item)['id'])).toList()
          ..sort();
    final requestedExtras = request.extraServiceIds.toList()..sort();
    if (selection['sectionId'] != request.sectionId ||
        !startsAt.isAtSameMomentAs(request.startsAt) ||
        !endsAt.isAtSameMomentAs(request.endsAt) ||
        cleaningEnd.difference(endsAt) != const Duration(hours: 1) ||
        people != request.peopleCount ||
        (meal == null ? null : _object(meal)['id']) != request.mealPackageId ||
        !listEquals(extraIds, requestedExtras)) {
      throw const FormatException('Quote describes a different selection');
    }

    final price = _object(row['priceBreakdown']);
    final total = _integer(price['totalKurus']);
    final items = _array(price['items']).map(_readPriceItem).toList();
    final lineTotal = items.fold(
      BigInt.zero,
      (sum, item) => sum + BigInt.from(item.totalKurus),
    );
    if (price['currency'] != 'TRY' ||
        items.isEmpty ||
        lineTotal != BigInt.from(total)) {
      throw const FormatException('Inconsistent quote price');
    }
    final extrasInPrice =
        items
            .where(
              (item) =>
                  item.kind == QuotePriceKind.decoration ||
                  item.kind == QuotePriceKind.photography,
            )
            .map((item) => item.serviceId!)
            .toList()
          ..sort();
    final mealsInPrice = items.where(
      (item) => item.kind == QuotePriceKind.foodPackage,
    );
    final mealMatches = request.mealPackageId == null
        ? mealsInPrice.isEmpty
        : mealsInPrice.length == 1 &&
              mealsInPrice.single.serviceId == request.mealPackageId &&
              mealsInPrice.single.quantity == people;
    final hours = items.where(
      (item) => item.kind == QuotePriceKind.sectionHour,
    );
    var nextHour = startsAt;
    for (final item in hours) {
      if (item.startsAt != nextHour ||
          item.endsAt != nextHour.add(const Duration(hours: 1))) {
        throw const FormatException('Inconsistent hourly price lines');
      }
      nextHour = item.endsAt!;
    }
    if (!mealMatches ||
        !listEquals(extrasInPrice, requestedExtras) ||
        nextHour != endsAt) {
      throw const FormatException('Quote is missing requested price lines');
    }

    final contact = _object(row['contactSnapshot']);
    final phone = _text(contact['phone']);
    if (!RegExp(r'^\+[1-9][0-9]{1,14}$').hasMatch(phone)) {
      throw const FormatException('Invalid quote contact');
    }
    final createdAt = _time(row['createdAt']);
    final validUntil = _time(row['validUntil']);
    final cancellation = _object(row['customerCancellation']);
    final cancelUntil = _time(cancellation['cancelUntil']);
    final needsAcknowledgement =
        cancellation['requiresNoCancellationAcknowledgement'];
    if (validUntil.difference(createdAt) != const Duration(minutes: 10) ||
        !startsAt.isAfter(createdAt) ||
        cancellation['policyVersion'] != 1 ||
        startsAt.difference(cancelUntil) != const Duration(hours: 12) ||
        needsAcknowledgement != createdAt.isAfter(cancelUntil)) {
      throw const FormatException(
        'Invalid quote validity or cancellation terms',
      );
    }

    return ReservationQuote._(
      id: readReservationUuid(row['quoteId']),
      createdAt: createdAt,
      validUntil: validUntil,
      venueName: _text(selection['venueName']),
      sectionName: _text(selection['sectionName']),
      startsAt: startsAt,
      endsAt: endsAt,
      cleaningEndsAt: cleaningEnd,
      peopleCount: people,
      totalKurus: total,
      priceItems: List.unmodifiable(items),
      contact: QuoteContact(
        firstName: _text(contact['firstName']),
        lastName: _text(contact['lastName']),
        phone: phone,
      ),
      cancelUntil: cancelUntil,
      requiresNoCancellationAcknowledgement: needsAcknowledgement as bool,
    );
  }

  final String id;
  final DateTime createdAt;
  final DateTime validUntil;
  final String venueName;
  final String sectionName;
  final DateTime startsAt;
  final DateTime endsAt;
  final DateTime cleaningEndsAt;
  final int peopleCount;
  final int totalKurus;
  final List<QuotePriceItem> priceItems;
  final QuoteContact contact;
  final DateTime cancelUntil;
  final bool requiresNoCancellationAcknowledgement;
}

QuotePriceItem _readPriceItem(Object? value) {
  final row = _object(value);
  final kind = switch (row['type']) {
    'SECTION_HOUR' => QuotePriceKind.sectionHour,
    'FOOD_PACKAGE' => QuotePriceKind.foodPackage,
    'DECORATION' => QuotePriceKind.decoration,
    'PHOTOGRAPHY' => QuotePriceKind.photography,
    _ => throw const FormatException('Unknown price item'),
  };
  final isHour = kind == QuotePriceKind.sectionHour;
  final quantity = _integer(row['quantity']);
  final unitPrice = _integer(row['unitPriceKurus']);
  final total = _integer(row['totalKurus']);
  if (quantity <= 0 ||
      (kind != QuotePriceKind.foodPackage && quantity != 1) ||
      BigInt.from(unitPrice) * BigInt.from(quantity) != BigInt.from(total)) {
    throw const FormatException('Inconsistent price item');
  }
  return (
    kind: kind,
    serviceId: isHour ? null : readReservationUuid(row['serviceId']),
    name: _text(row['name']),
    description: row['description'] as String?,
    startsAt: isHour ? _time(row['startsAt']) : null,
    endsAt: isHour ? _time(row['endsAt']) : null,
    quantity: quantity,
    unitPriceKurus: unitPrice,
    totalKurus: total,
  );
}

Map<String, dynamic> _object(Object? value) {
  if (value is Map<String, dynamic>) return value;
  throw const FormatException('Expected a quote object');
}

List<dynamic> _array(Object? value) {
  if (value is List<dynamic>) return value;
  throw const FormatException('Expected a quote list');
}

String _text(Object? value) {
  if (value is String && value.trim().isNotEmpty) return value;
  throw const FormatException('Expected quote text');
}

int _integer(Object? value) {
  if (value is int && value >= 0) return value;
  throw const FormatException('Expected a non-negative quote integer');
}

DateTime _time(Object? value) {
  final timestamp = DateTime.tryParse(_text(value));
  if (timestamp != null && timestamp.isUtc) return timestamp;
  throw const FormatException('Expected a quote time with an offset');
}
