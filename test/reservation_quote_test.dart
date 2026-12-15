import 'package:bitirme_app/features/reservations/data/reservation_quote.dart';
import 'package:flutter_test/flutter_test.dart';

const _requestId = 'b7100000-0000-4000-8000-000000000001';
const _quoteId = 'b7100000-0000-4000-8000-000000000002';
const _sectionId = 'b7100000-0000-4000-8000-000000000003';
const _mealId = 'b7100000-0000-4000-8000-000000000004';
const _extraId = 'b7100000-0000-4000-8000-000000000005';
const _otherId = 'b7100000-0000-4000-8000-000000000006';
final _selection = ReservationQuoteRequest(
  sectionId: _sectionId,
  startsAt: DateTime.utc(2026, 12, 5, 20),
  endsAt: DateTime.utc(2026, 12, 5, 22),
  peopleCount: 20,
  mealPackageId: _mealId,
  extraServiceIds: [_extraId],
);

void main() {
  test('reads the confirmed selection across midnight and its complete price breakdown', () {
    final quote = _read(_example());
    expect(quote.id, _quoteId);
    expect(quote.startsAt, _selection.startsAt);
    expect(quote.endsAt, _selection.endsAt);
    expect(quote.cleaningEndsAt, DateTime.utc(2026, 12, 5, 23));
    expect(quote.peopleCount, 20);
    expect(quote.totalKurus, 430000);
    expect(quote.priceItems.map((item) => item.totalKurus), [
      100000,
      70000,
      200000,
      60000,
    ]);
    expect(quote.contact.phone, '+12025550123');
    expect(
      quote.validUntil.difference(quote.createdAt),
      const Duration(minutes: 10),
    );
  });

  test(
    'rejects a response for another request, section or service selection',
    () {
      final otherRequest = _example()..['quoteRequestId'] = _otherId;
      expect(() => _read(otherRequest), throwsFormatException);
      final otherSection = _example();
      (otherSection['selection'] as Map<String, dynamic>)['sectionId'] =
          _otherId;
      expect(() => _read(otherSection), throwsFormatException);
      final missingService = _example();
      (missingService['selection'] as Map<String, dynamic>)['extraServices'] =
          [];
      expect(() => _read(missingService), throwsFormatException);
    },
  );

  test('rejects mismatched totals and missing hourly price coverage', () {
    final wrongTotal = _example();
    (wrongTotal['priceBreakdown'] as Map<String, dynamic>)['totalKurus'] =
        440000;
    expect(() => _read(wrongTotal), throwsFormatException);
    final wrongHour = _example();
    final price = wrongHour['priceBreakdown'] as Map<String, dynamic>;
    final items = price['items'] as List<Map<String, dynamic>>;
    items.removeAt(0);
    price['totalKurus'] = 330000;
    expect(() => _read(wrongHour), throwsFormatException);
  });

  test('keeps the inclusive twelve-hour cancellation boundary', () {
    final atCutoff = _example()
      ..['createdAt'] = '2026-12-05T08:00:00Z'
      ..['validUntil'] = '2026-12-05T08:10:00Z';
    expect(_read(atCutoff).requiresNoCancellationAcknowledgement, isFalse);
    final justAfter = _example()
      ..['createdAt'] = '2026-12-05T08:00:01Z'
      ..['validUntil'] = '2026-12-05T08:10:01Z';
    expect(() => _read(justAfter), throwsFormatException);
    (justAfter['customerCancellation']
            as Map<String, dynamic>)['requiresNoCancellationAcknowledgement'] =
        true;
    expect(_read(justAfter).requiresNoCancellationAcknowledgement, isTrue);
  });

  test('the outbound quote contains the selection and correlation ID only', () {
    expect(_selection.rpcParameters(_requestId), {
      'p_quote_request_id': _requestId,
      'p_section_id': _sectionId,
      'p_starts_at': '2026-12-05T20:00:00.000Z',
      'p_ends_at': '2026-12-05T22:00:00.000Z',
      'p_people_count': 20,
      'p_meal_package_id': _mealId,
      'p_extra_service_ids': [_extraId],
    });
  });
}

ReservationQuote _read(Map<String, dynamic> row) => ReservationQuote.fromJson(
  requestId: _requestId,
  request: _selection,
  row: row,
);

Map<String, dynamic> _example() => {
  'quoteId': _quoteId,
  'quoteRequestId': _requestId,
  'createdAt': '2026-12-03T14:00:00+00:00',
  'validUntil': '2026-12-03T14:10:00+00:00',
  'timeZone': 'Europe/Istanbul',
  'selection': {
    'venueName': 'Kâğıt Uçak Salonu',
    'sectionId': _sectionId,
    'sectionName': 'Uçak Salonu',
    'startsAt': '2026-12-05T23:00:00+03:00',
    'endsAt': '2026-12-06T01:00:00+03:00',
    'cleaningEndsAt': '2026-12-06T02:00:00+03:00',
    'peopleCount': 20,
    'mealPackage': {'id': _mealId},
    'extraServices': [
      {'id': _extraId},
    ],
  },
  'priceBreakdown': {
    'currency': 'TRY',
    'totalKurus': 430000,
    'items': <Map<String, dynamic>>[
      {
        'type': 'SECTION_HOUR',
        'name': 'Uçak Salonu',
        'startsAt': '2026-12-05T20:00:00+00:00',
        'endsAt': '2026-12-05T21:00:00+00:00',
        'quantity': 1,
        'unitPriceKurus': 100000,
        'totalKurus': 100000,
      },
      {
        'type': 'SECTION_HOUR',
        'name': 'Uçak Salonu',
        'startsAt': '2026-12-05T21:00:00+00:00',
        'endsAt': '2026-12-05T22:00:00+00:00',
        'quantity': 1,
        'unitPriceKurus': 70000,
        'totalKurus': 70000,
      },
      {
        'type': 'FOOD_PACKAGE',
        'serviceId': _mealId,
        'name': 'Deneme menüsü',
        'description': 'Kurgusal yemek içeriği',
        'quantity': 20,
        'unitPriceKurus': 10000,
        'totalKurus': 200000,
      },
      {
        'type': 'DECORATION',
        'serviceId': _extraId,
        'name': 'Deneme süslemesi',
        'description': 'Kurgusal süsleme içeriği',
        'quantity': 1,
        'unitPriceKurus': 60000,
        'totalKurus': 60000,
      },
    ],
  },
  'contactSnapshot': {
    'firstName': 'Deneme',
    'lastName': 'Katılımcı',
    'phone': '+12025550123',
  },
  'customerCancellation': {
    'policyVersion': 1,
    'cancelUntil': '2026-12-05T08:00:00+00:00',
    'requiresNoCancellationAcknowledgement': false,
  },
};
