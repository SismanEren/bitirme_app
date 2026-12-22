import 'dart:async';

import 'package:bitirme_app/features/auth/auth_session_controller.dart';
import 'package:bitirme_app/features/reservations/data/reservation_journal.dart';
import 'package:bitirme_app/features/reservations/data/reservation_operation.dart';
import 'package:bitirme_app/features/reservations/data/reservation_quote.dart';
import 'package:bitirme_app/features/reservations/data/reservation_rpc_repository.dart';
import 'package:bitirme_app/features/reservations/reservation_checkout_screen.dart';
import 'package:bitirme_app/features/reservations/reservation_confirmation_coordinator.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

const _owner = 'b1000000-0000-4000-8000-000000000001';
const _other = 'b1000000-0000-4000-8000-000000000002';
const _quote = 'b1000000-0000-4000-8000-000000000003';
const _reservation = 'b1000000-0000-4000-8000-000000000004';

void main() {
  late _TestSession session;
  late _MemoryJournal journal;
  late _Gateway gateway;
  late ReservationConfirmationCoordinator coordinator;

  setUp(() {
    session = _TestSession();
    journal = _MemoryJournal();
    gateway = _Gateway(journal);
    coordinator = ReservationConfirmationCoordinator(
      journal,
      gateway,
      session: session,
    );
    addTearDown(session.dispose);
    addTearDown(coordinator.dispose);
  });

  Widget operations() => MaterialApp(
    home: ReservationCheckoutScreen(
      ownerId: _owner,
      session: session,
      coordinator: coordinator,
    ),
  );

  testWidgets(
    'lookup keeps pending entry until a known result is acknowledged',
    (tester) async {
      final record = await journal.record(
        _owner,
        _quote,
        acknowledgeNoCustomerCancellation: false,
      );
      await tester.pumpWidget(operations());
      await tester.pumpAndSettle();
      expect(find.text('Bekleyen işlemler (1)'), findsOneWidget);
      await tester.tap(find.text('Sonucu sorgula'));
      await tester.pumpAndSettle();
      expect(find.text('Aynı işlemi tekrar dene'), findsOneWidget);
      expect(find.text('Tamam'), findsNothing);
      expect(journal.entries, contains(record.entry));
      gateway.resultKnown = true;
      await tester.tap(find.text('Sonucu sorgula'));
      await tester.pumpAndSettle();
      expect(find.text('Rezervasyon kesinleşti.'), findsOneWidget);
      expect(gateway.sent, isEmpty);
      expect(gateway.checked, [record.entry.requestId, record.entry.requestId]);
      expect(journal.entries, contains(record.entry));
      await tester.tap(find.text('Tamam'));
      await tester.pumpAndSettle();
      expect(journal.entries, isEmpty);
      expect(find.text('Bekleyen işlemin yok'), findsOneWidget);
    },
  );

  testWidgets(
    'failed lookup permits read only recovery and hides data after an account change',
    (tester) async {
      await journal.record(
        _owner,
        _quote,
        acknowledgeNoCustomerCancellation: false,
      );
      gateway.failLookup = true;
      await tester.pumpWidget(operations());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sonucu sorgula'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Sonuç alınamadı'), findsOneWidget);
      expect(find.text('Aynı işlemi tekrar dene'), findsNothing);
      gateway.failLookup = false;
      gateway.resultKnown = true;
      await tester.tap(find.text('Sonucu sorgula'));
      await tester.pumpAndSettle();
      expect(gateway.sent, isEmpty);
      expect(find.text('Rezervasyon kesinleşti.'), findsOneWidget);
      session.switchTo(_other);
      await tester.pumpAndSettle();
      expect(find.text('Rezervasyon kesinleşti.'), findsNothing);
      expect(find.byType(SelectableText), findsNothing);
      expect(journal.entries, hasLength(1));
    },
  );

  testWidgets('quote shows hourly prices and changed total on a small screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('tr'),
        supportedLocales: const [Locale('tr')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.3)),
          child: child!,
        ),
        home: ReservationCheckoutScreen(
          session: session,
          coordinator: coordinator,
          ownerId: _owner,
          previousTotalKurus: 110000,
          loadQuote: () async => _DisplayQuote(acknowledge: false),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('14:00 – 15:00'), findsOneWidget);
    expect(find.text('15:00 – 16:00'), findsOneWidget);
    expect(find.textContaining('600,00 TL'), findsNWidgets(2));
    expect(find.text('Önceki toplam 1.100,00 TL'), findsOneWidget);
    // Both the itemized breakdown and the approval must show the same amount.
    expect(find.text('Toplam 1.200,00 TL'), findsNWidgets(2));
    expect(find.text('100,00 TL arttı'), findsOneWidget);
    expect(find.textContaining('İptal için son saat'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsOneWidget);
    final confirm = find.widgetWithText(FilledButton, 'Rezervasyonu kesinleştir');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    final accept = find.text('1.200,00 TL tutarını onaylıyorum.');
    await tester.ensureVisible(accept);
    await tester.pumpAndSettle();
    await tester.tap(accept);
    await tester.pumpAndSettle();
    await tester.ensureVisible(confirm);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    expect(confirm.hitTestable(), findsOneWidget);
    expect(gateway.sent, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'checkout requires the final acknowledgement and presents one reservation',
    (tester) async {
      gateway.resultKnown = true;
      await tester.pumpWidget(
        MaterialApp(
          home: ReservationCheckoutScreen(
            session: session,
            coordinator: coordinator,
            ownerId: _owner,
            loadQuote: () async => _DisplayQuote(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final confirm = find.widgetWithText(
        FilledButton,
        'Rezervasyonu kesinleştir',
      );
      await tester.ensureVisible(confirm);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      expect(gateway.sent, isEmpty);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();

      expect(gateway.sent, hasLength(1));
      expect(gateway.sent.single.acknowledgeNoCustomerCancellation, isTrue);
      expect(journal.entries, hasLength(1));
      expect(find.text('Rezervasyon kesinleşti.'), findsOneWidget);
      expect(confirm, findsNothing);

      session.switchTo(_other);
      await tester.pumpAndSettle();
      expect(find.text('Rezervasyon kesinleşti.'), findsNothing);
      expect(find.text('Deneme Katılımcı'), findsNothing);
      expect(journal.entries, hasLength(1));
    },
  );

  test(
    'does not send before the journal commits and blocks a parallel tap',
    () async {
      final commit = Completer<void>();
      journal.beforeCommit = () => commit.future;
      final pending = coordinator.submit(
        _quote,
        acknowledgeNoCustomerCancellation: true,
      );
      expect(gateway.sent, isEmpty);
      await expectLater(
        coordinator.submit(_quote, acknowledgeNoCustomerCancellation: false),
        throwsA(ReservationConfirmationProblem.busy),
      );
      commit.complete();
      final update = await pending;
      expect(gateway.sent, [update.entry]);
      expect(
        update.entry.rpcParameters['p_acknowledge_no_customer_cancellation'],
        isTrue,
      );
    },
  );

  test('a failed journal commit leaves the server untouched', () async {
    journal.beforeCommit = () async => throw StateError('test disk failure');
    await expectLater(
      coordinator.submit(_quote, acknowledgeNoCustomerCancellation: false),
      throwsStateError,
    );
    expect(gateway.sent, isEmpty);
    expect(gateway.checked, isEmpty);
  });

  test('looks up a lost response before repeating the original body', () async {
    gateway.timeoutFirstSend = true;
    final first = await coordinator.submit(
      _quote,
      acknowledgeNoCustomerCancellation: true,
    );
    expect(first.result.state, ReservationOperationState.unknown);
    expect(gateway.checked, [first.entry.requestId]);
    await expectLater(
      coordinator.markPresented(first),
      throwsA(ReservationConfirmationProblem.resultUnknown),
    );
    await coordinator.submit(_quote, acknowledgeNoCustomerCancellation: false);
    expect(gateway.sent, hasLength(1));

    gateway.resultKnown = true;
    final recovered = await coordinator.retry(first.entry.requestId);
    expect(gateway.sent, hasLength(1));
    expect(recovered.result.reservationId, _reservation);
    expect(await coordinator.listPending(), [first.entry]);
    await coordinator.markPresented(recovered);
    expect(await coordinator.listPending(), isEmpty);
  });

  test('explicit repeat uses the same pending request, including its acknowledgement', () async {
    final first = await coordinator.submit(
      _quote,
      acknowledgeNoCustomerCancellation: true,
    );
    final retry = await coordinator.retry(first.entry.requestId);
    expect(retry.entry, first.entry);
    expect(gateway.sent.map((request) => request.rpcParameters), [
      first.entry.rpcParameters,
      first.entry.rpcParameters,
    ]);
  });

  test('account change before journal commit prevents sending under either account', () async {
    final commit = Completer<void>();
    journal.beforeCommit = () => commit.future;
    final pending = coordinator.submit(
      _quote,
      acknowledgeNoCustomerCancellation: false,
    );
    session.switchTo(_other);
    commit.complete();
    await expectLater(
      pending,
      throwsA(ReservationConfirmationProblem.sessionChanged),
    );
    expect(gateway.sent, isEmpty);
    expect(await coordinator.listPending(), isEmpty);
    session.switchTo(_owner);
    expect(await coordinator.listPending(), hasLength(1));
  });

  test(
    'ignores a late response across an A to B to A account switch',
    () async {
      final response = Completer<void>();
      gateway.beforeSendResult = () => response.future;
      final pending = coordinator.submit(
        _quote,
        acknowledgeNoCustomerCancellation: false,
      );
      await Future<void>.delayed(Duration.zero);
      expect(gateway.sent, hasLength(1));
      session.switchTo(_other);
      session.switchTo(_owner);
      response.complete();
      await expectLater(
        pending,
        throwsA(ReservationConfirmationProblem.sessionChanged),
      );
      expect(await coordinator.listPending(), hasLength(1));
    },
  );

  test('receipt success keeps the reservation’s current cancelled status', () {
    final id = newReservationRequestId();
    expect(id[14], '4');
    final result = ReservationOperationResult.fromJson(
      id,
      _known(id, 'CANCELLED_BY_VENUE'),
    );
    expect(result.state, ReservationOperationState.succeeded);
    expect(result.reservationStatus, BookingStatus.cancelledByVenue);
    expect(
      () => ReservationOperationResult.fromJson(
        id,
        _known(newReservationRequestId(), 'CONFIRMED'),
      ),
      throwsFormatException,
    );
  });
}

Map<String, dynamic> _known(String id, String status) => {
  'ok': true,
  'clientRequestId': id,
  'resultState': 'KNOWN',
  'operation': {
    'type': 'CONFIRM_RESERVATION',
    'outcome': 'SUCCEEDED',
    'quoteId': _quote,
  },
  'reservation': {'reservationId': _reservation, 'status': status},
};

class _TestSession extends ChangeNotifier implements AuthSessionController {
  @override
  String? signedInUserId = _owner;

  void switchTo(String id) {
    signedInUserId = id;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DisplayQuote extends Fake implements ReservationQuote {
  _DisplayQuote({this.acknowledge = true});
  final bool acknowledge;
  @override
  String get id => _quote;
  @override
  String get venueName => 'Deneme Mekânı';
  @override
  String get sectionName => 'Deneme Salonu';
  @override
  int get peopleCount => 20;
  @override
  DateTime get startsAt => DateTime.utc(2026, 12, 13, 11);
  @override
  DateTime get endsAt => startsAt.add(const Duration(hours: 2));
  @override
  DateTime get cancelUntil => startsAt.subtract(const Duration(hours: 12));
  @override
  DateTime get validUntil => startsAt.subtract(const Duration(hours: 2));
  @override
  List<QuotePriceItem> get priceItems => [
    for (int i = 0; i < 2; i++)
      (
        kind: QuotePriceKind.sectionHour,
        serviceId: null,
        name: sectionName,
        description: null,
        startsAt: startsAt.add(Duration(hours: i)),
        endsAt: startsAt.add(Duration(hours: i + 1)),
        quantity: 1,
        unitPriceKurus: 60000,
        totalKurus: 60000,
      ),
  ];
  @override
  int get totalKurus => 120000;
  @override
  QuoteContact get contact => const QuoteContact(
    firstName: 'Deneme',
    lastName: 'Katılımcı',
    phone: '+12025550123',
  );
  @override
  bool get requiresNoCancellationAcknowledgement => acknowledge;
}

class _MemoryJournal implements ReservationJournal {
  final entries = <PendingReservationConfirmation>[];
  Future<void> Function()? beforeCommit;

  @override
  Future<RecordedReservationConfirmation> record(
    String ownerId,
    String quoteId, {
    required bool acknowledgeNoCustomerCancellation,
  }) async {
    await beforeCommit?.call();
    for (final entry in entries) {
      if (entry.ownerId == ownerId && entry.quoteId == quoteId) {
        return (entry: entry, created: false);
      }
    }
    final entry = PendingReservationConfirmation(
      ownerId: ownerId,
      requestId: newReservationRequestId(),
      quoteId: quoteId,
      acknowledgeNoCustomerCancellation: acknowledgeNoCustomerCancellation,
    );
    entries.add(entry);
    return (entry: entry, created: true);
  }

  @override
  Future<List<PendingReservationConfirmation>> list(String ownerId) async =>
      entries.where((entry) => entry.ownerId == ownerId).toList();

  @override
  Future<void> remove(PendingReservationConfirmation entry) async {
    entries.remove(entry);
  }
}

class _Gateway implements ReservationConfirmationGateway {
  _Gateway(this.journal);

  final _MemoryJournal journal;
  final sent = <PendingReservationConfirmation>[];
  final checked = <String>[];
  bool failLookup = false;
  bool timeoutFirstSend = false;
  bool resultKnown = false;
  Future<void> Function()? beforeSendResult;

  @override
  Future<ReservationOperationResult> confirm(
    PendingReservationConfirmation entry,
  ) async {
    expect(journal.entries, contains(entry));
    sent.add(entry);
    await beforeSendResult?.call();
    if (timeoutFirstSend && sent.length == 1) throw TimeoutException('test');
    return _result(entry.requestId);
  }

  @override
  Future<ReservationOperationResult> readResult(
    String ownerId,
    String requestId,
  ) async {
    expect(
      journal.entries.any(
        (entry) => entry.ownerId == ownerId && entry.requestId == requestId,
      ),
      isTrue,
    );
    checked.add(requestId);
    if (failLookup) throw TimeoutException('test');
    return _result(requestId);
  }

  ReservationOperationResult _result(String id) =>
      ReservationOperationResult.fromJson(
        id,
        resultKnown
            ? _known(id, 'CONFIRMED')
            : {
                'ok': true,
                'clientRequestId': id,
                'resultState': 'NOT_YET_KNOWN',
              },
      );
}
