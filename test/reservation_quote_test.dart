import 'dart:async';

import 'package:bitirme_app/dev/booking_preparation_preview.dart';
import 'package:bitirme_app/features/auth/auth_session_controller.dart';
import 'package:bitirme_app/features/reservations/data/reservation_quote.dart';
import 'package:bitirme_app/features/reservations/reservation_checkout_screen.dart';
import 'package:bitirme_app/features/reservations/reservation_confirmation_coordinator.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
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

class _Session extends ChangeNotifier implements AuthSessionController {
  @override
  String get signedInUserId => 'test-owner';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Confirmation extends Fake implements ReservationConfirmationCoordinator {
  final requests = <(String, bool)>[];
  @override
  Future<ReservationConfirmationUpdate> submit(
    String quoteId, {
    required bool acknowledgeNoCustomerCancellation,
  }) {
    requests.add((quoteId, acknowledgeNoCustomerCancellation));
    return Completer<ReservationConfirmationUpdate>().future;
  }
}

void main() {
  testWidgets('local price examples reset approval when the total changes', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('tr'),
        supportedLocales: [Locale('tr')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: BookingPreparationPreviewEntry()),
      ),
    );
    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('Fiyat değişimini dene');
    final button = find.widgetWithText(FilledButton, 'Onayı dene');
    bool enabled() => tester.widget<FilledButton>(button).onPressed != null;
    expect(find.text('Önceki toplam 4.800,00 TL'), findsOneWidget);
    expect(find.text('200,00 TL arttı'), findsOneWidget);
    expect(enabled(), isFalse);
    await tap('5.000,00 TL tutarını onaylıyorum.');
    expect(enabled(), isTrue);
    await tap('Düşüş');
    expect(enabled(), isFalse);
    await tap('4.600,00 TL tutarını onaylıyorum.');
    await tap('Onayı dene');
    expect(
      find.text('4.600,00 TL onaylandı. Rezervasyon oluşturulmadı.'),
      findsOneWidget,
    );
    await tap('Aynı fiyat');
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(enabled(), isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final (previous, notice, cannotCancel) in const [
    (410000, '200,00 TL arttı', false),
    (450000, '200,00 TL azaldı', true),
    (430000, null, false),
    (null, null, true),
  ]) {
    testWidgets(
      'checkout approvals for previous total $previous and cancellation restriction $cannotCancel',
      (tester) async {
        final session = _Session();
        addTearDown(session.dispose);
        final confirmation = _Confirmation();
        final row = _example();
        if (cannotCancel) {
          row['createdAt'] = '2026-12-05T08:00:01Z';
          row['validUntil'] = '2026-12-05T08:10:01Z';
          (row['customerCancellation']
                  as Map<
                    String,
                    dynamic
                  >)['requiresNoCancellationAcknowledgement'] =
              true;
        }
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('tr'),
            supportedLocales: const [Locale('tr')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: ReservationCheckoutScreen(
              session: session,
              coordinator: confirmation,
              ownerId: session.signedInUserId,
              previousTotalKurus: previous,
              loadQuote: () async => _read(row),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final button = find.widgetWithText(
          FilledButton,
          'Rezervasyonu kesinleştir',
        );
        bool enabled() => tester.widget<FilledButton>(button).onPressed != null;
        Future<void> tap(Finder target) async {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        final price = find.text('4.300,00 TL tutarını onaylıyorum.');
        if (notice != null) {
          expect(find.text(notice), findsOneWidget);
          expect(enabled(), isFalse);
          await tap(button);
          expect(confirmation.requests, isEmpty);
          await tap(price);
          expect(enabled(), !cannotCancel);
          await tap(price);
          expect(enabled(), isFalse);
          await tap(price);
        } else {
          expect(price, findsNothing);
        }
        if (cannotCancel) {
          expect(enabled(), isFalse);
          await tap(
            find.text(
              'Bu rezervasyonu müşteri olarak iptal edemeyeceğimi anladım.',
            ),
          );
        }
        expect(enabled(), isTrue);
        expect(confirmation.requests, isEmpty);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pump();
        expect(confirmation.requests, [(_quoteId, cannotCancel)]);
      },
    );
  }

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
