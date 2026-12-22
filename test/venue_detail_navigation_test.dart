import 'package:bitirme_app/dev/venue_calendar_preview.dart';
import 'package:bitirme_app/features/venues/venue_calendar_screen.dart';
import 'package:bitirme_app/features/auth/auth_session_controller.dart';
import 'package:bitirme_app/features/auth/data/phone_verification_gateway.dart';
import 'package:bitirme_app/features/auth/data/profile_repository.dart';
import 'package:bitirme_app/features/reservations/data/customer_reservation.dart';
import 'package:bitirme_app/features/reservations/data/reservation_journal.dart';
import 'package:bitirme_app/features/reservations/data/reservation_operation.dart';
import 'package:bitirme_app/features/reservations/data/reservation_quote.dart';
import 'package:bitirme_app/features/reservations/data/reservation_review_status.dart';
import 'package:bitirme_app/features/reservations/data/reservation_rpc_repository.dart';
import 'package:bitirme_app/features/venues/data/venue_catalog_repository.dart';
import 'package:bitirme_app/features/venues/data/venue_calendar_repository.dart';
import 'package:bitirme_app/features/venues/data/venue_detail.dart';
import 'package:bitirme_app/features/venues/data/venue_interval_operation.dart';
import 'package:bitirme_app/features/venues/data/venue_reservation_detail.dart';
import 'package:bitirme_app/features/venues/data/venue_reservation_list.dart';
import 'package:bitirme_app/features/venues/data/venue_reviews.dart';
import 'package:bitirme_app/features/venues/venue_detail_screen.dart';
import 'package:bitirme_app/features/venues/venue_selection_summary.dart';
import 'package:bitirme_app/features/venues/venue_selection_preview_sheet.dart';
import 'package:bitirme_app/features/venues/data/local_search_draft.dart'
    show VenueSearchDraft;
import 'package:bitirme_app/main.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _venue = VenueSummary(
  id: '2668b5e3-8c2b-43be-9b7c-83b745123008',
  name: 'Kâğıt Uçak Salonu',
  description: 'Çocuk doğum günleri için tasarlanmış bir salon.',
);

Future<void> _openFilters(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('venue-filters')));
  await tester.pumpAndSettle();
}

Future<void> _openAccount(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Hesabım'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'customer checks availability and clears stale results when the plan changes',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = _FakeVenueRepository(failFirstDetail: false);
      final venue = (await repo.getVenueDetail(_venue.id))!;
      final checked = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('tr'),
          supportedLocales: const [Locale('tr')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: SingleChildScrollView(
              child: VenueAvailability(
                venue: venue,
                initialDay: DateTime(2026, 12, 26),
                initialPeople: 20,
                accountStep: null,
                loadCandidates: (id, filter, {required wantedServices}) async {
                  expect(id, venue.id);
                  expect(filter.peopleCount, 20);
                  expect(filter.eventTime!.date, '2026-12-26');
                  expect(filter.eventTime!.durationHours, 1);
                  final h = filter.eventTime!.startHour!;
                  checked.add(h);
                  if (h == 14) return [];
                  return [
                    VenueCandidate.fromJson({
                      ..._FakeVenueRepository._candidate,
                      'start_hour': 15,
                      'section_price_kurus': 70000,
                      'starts_at': '2026-12-26T12:00:00Z',
                      'ends_at': '2026-12-26T13:00:00Z',
                      'starts_at_local': '2026-12-26T15:00:00',
                      'ends_at_local': '2026-12-26T16:00:00',
                      'cleaning_ends_at_local': '2026-12-26T17:00:00',
                    }),
                  ];
                },
                loadSelection: repo.previewReservationSelection,
              ),
            ),
          ),
        ),
      );
      final check = find.text('Saati kontrol et');
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(find.textContaining('Bu saat müsait değil'), findsOneWidget);
      expect(find.text('Seç ve ücreti kontrol et'), findsNothing);
      await tester.tap(find.byType(DropdownButtonFormField<int>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('15:00').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('Bu saat müsait değil'), findsNothing);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(checked, [14, 15]);
      expect(find.textContaining('700,00 TL'), findsOneWidget);
      expect(find.textContaining('17:00'), findsOneWidget);
      expect(find.text('Seç ve ücreti kontrol et'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '100');
      await tester.pumpAndSettle();
      expect(find.text('Seç ve ücreti kontrol et'), findsNothing);
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Bu kişi sayısına uygun bölüm yok'),
        findsOneWidget,
      );
      expect(checked, [14, 15]);
    },
  );

  testWidgets(
    'normal catalog keeps the plan through sign-in and waits for both approvals',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final session = _BookingSession();
      addTearDown(session.dispose);
      final catalog = _FakeVenueRepository(failFirstDetail: false);
      final sent = <String>[];
      await tester.pumpWidget(
        MyApp(
          authSession: session,
          venueCatalog: catalog,
          extract: (text, version) async {
            sent.add(text);
            return VenueSearchDraft(
              peopleCount: 12,
              date: DateTime.now().add(const Duration(days: 3)),
              startHour: 14,
              durationHours: 2,
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        final target = find.text(label).last;
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('Yapay zekâ ile ara');
      const plan =
          'Üç gün sonra İzmit’te 12 kişilik bir doğum günü saat 14-16.';
      final field = find.byKey(const ValueKey('search-description'));
      await tester.enterText(field, plan);
      await tester.pumpAndSettle();
      expect(find.text('Cihazda devam et'), findsOneWidget);
      expect(find.text('Ölçüm'), findsNothing);
      await tap('Google ile giriş yap');
      expect(tester.widget<TextField>(field).controller!.text, plan);
      expect(sent, isEmpty);
      await tester.tap(find.text('Gemini ile hazırla'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(sent, isEmpty);
      await tester.tap(find.text('18 yaşını doldurdum, gönder'));
      await tester.pumpAndSettle();
      expect(sent, [plan]);
      await tap('Filtrelere aktar');
      expect(catalog.peopleFilters, [null]);
      await tap('Uygula');
      expect(catalog.peopleFilters, [null, 12]);
    },
  );
  testWidgets(
    'calendar preview is isolated and supports day navigation and a read-only form',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final session = _BookingSession()..switchTo('customer');
      addTearDown(session.dispose);
      final live = _FakeVenueCalendarRepository();
      final journal = _OpeningJournal();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VenueCalendarEntry(
              session: session,
              ownerId: 'customer',
              repository: live,
              preview: VenueCalendarPreview(),
              journal: journal,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('İşletme görünümüne geç'), findsNothing);
      await tester.tap(find.text('İşletme takvimini önizle'));
      await tester.pumpAndSettle();
      expect(find.text('Köşk Salonu · Manuel kapatma'), findsOneWidget);
      expect(find.text('Temizlik bitişi 12:00'), findsOneWidget);
      expect(find.byTooltip('Açık saati kaldır'), findsNothing);
      await tester.tap(find.byTooltip('Sonraki hafta'));
      await tester.pumpAndSettle();
      expect(find.text('Köşk Salonu · Manuel kapatma'), findsNothing);
      await tester.tap(find.text('Bugün'));
      await tester.pumpAndSettle();
      expect(find.text('Köşk Salonu · Manuel kapatma'), findsOneWidget);
      await tester.tap(find.text('Ekle'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dış rezervasyon ekle'));
      await tester.pumpAndSettle();
      expect(find.text('Kaydet'), findsNothing);
      final close = find.text('Takvime dön');
      await tester.ensureVisible(close);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(journal.pending, isNull);
      await tester.tap(find.text('Rezervasyonlar'));
      await tester.pumpAndSettle();
      expect(find.text('20 kişi'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('25 kişi'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('25 kişi'), findsOneWidget);
      await tester.tap(find.text('25 kişi'));
      await tester.pumpAndSettle();
      expect(find.text('Rezervasyon ayrıntısı'), findsOneWidget);
      expect(find.text('İşletme olarak iptal et'), findsNothing);
      expect(live.views, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'account sheet keeps the catalog in place and dismisses by drag or close',
    (tester) async {
      tester.view.physicalSize = const Size(360, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final session = _BookingSession()..switchTo('account-a');
      addTearDown(session.dispose);
      await tester.pumpWidget(
        MyApp(
          authSession: session,
          venueCatalog: _FakeVenueRepository(),
          profileRepository: _BookingProfile(),
          reservationRepository: _ListedReservationRepository(),
          reservationJournal: _UnusedReservationJournal(),
        ),
      );
      await tester.pumpAndSettle();
      final filters = find.byKey(const ValueKey('venue-filters'));
      final before = tester.getTopLeft(filters);
      await tester.tap(find.byTooltip('Hesabım'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final sheet = find.byType(BottomSheet);
      final openingY = tester.getTopLeft(sheet).dy;
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(sheet).dy, lessThan(openingY));
      expect(tester.getTopLeft(filters), before);
      expect(find.text('Rezervasyonlarım'), findsOneWidget);
      expect(find.text('İşlemlerim'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Profilim')).dy,
        tester.getTopLeft(find.text('İşlemlerim')).dy,
      );
      await tester.dragFrom(
        tester.getRect(sheet).topCenter + const Offset(0, 18),
        const Offset(0, 370),
      );
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      await _openAccount(tester);
      await tester.tap(find.text('Profilim'));
      await tester.pumpAndSettle();
      expect(find.text('Kaydet'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
      await tester.tap(find.byTooltip('Menüyü kapat'));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(tester.getTopLeft(filters), before);
    },
  );

  for (final viaOperations in [true, false]) {
    testWidgets(
      'browse venues returns to catalog (operations: $viaOperations)',
      (tester) async {
        final account = _BookingSession()..switchTo('account-a');
        addTearDown(account.dispose);
        await tester.pumpWidget(
          MyApp(
            venueCatalog: _FakeVenueRepository(),
            authSession: account,
            reservationRepository: _ListedReservationRepository(empty: true),
            reservationJournal: _EmptyJournal(),
          ),
        );
        await tester.pumpAndSettle();
        final filters = find.byKey(const ValueKey('venue-filters'));
        final original = tester.element(filters);
        await _openAccount(tester);
        if (viaOperations) {
          await tester.tap(find.text('İşlemlerim'));
          await tester.pumpAndSettle();
          expect(find.text('Bekleyen işlemin yok'), findsOneWidget);
        }
        await tester.tap(find.text('Rezervasyonlarım'));
        await tester.pumpAndSettle();
        if (viaOperations) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.text('Bekleyen işlemin yok'), findsOneWidget);
          await tester.tap(find.text('Rezervasyonlarım'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Mekânlara göz at'));
        await tester.pumpAndSettle();
        expect(find.text('Bekleyen işlemin yok'), findsNothing);
        expect(find.byType(BottomSheet), findsNothing);
        expect(tester.element(filters), same(original));
        expect(Navigator.of(original).canPop(), isFalse);
      },
    );
  }

  testWidgets('guest can close the account sheet by tapping the backdrop', (
    tester,
  ) async {
    final session = _BookingSession();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MyApp(
        authSession: session,
        venueCatalog: _FakeVenueRepository(),
        profileRepository: _BookingProfile(),
      ),
    );
    await tester.pumpAndSettle();
    await _openAccount(tester);
    expect(find.text('Google ile giriş yap'), findsOneWidget);
    expect(find.text('Profilim'), findsNothing);
    await tester.tapAt(const Offset(30, 30));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(session.signedInUserId, isNull);
  });
  testWidgets(
    'calendar opens the selected external booking and reloads after cancellation',
    (tester) async {
      final session = _BookingSession()..switchTo('manager');
      addTearDown(session.dispose);
      final repo = _FakeVenueCalendarRepository()..includeBooking = true;
      await tester.pumpWidget(
        MyApp(
          authSession: session,
          venueCatalog: _FakeVenueRepository(),
          venueCalendarRepository: repo,
        ),
      );
      await tester.pumpAndSettle();
      await _openAccount(tester);
      await tester.tap(find.text('İşletme görünümüne geç'));
      await tester.pumpAndSettle();
      final action = find.text('Ayrıntı ve iptal');
      await tester.ensureVisible(action);
      expect(find.byTooltip('Açık saati kaldır'), findsOneWidget);
      await tester.tap(action);
      await tester.pumpAndSettle();
      final cancel = find.text('İşletme olarak iptal et');
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(repo.cancellationReason, isNull);
      await tester.enterText(find.byType(TextField), 'Müşteri talebi');
      await tester.pumpAndSettle();
      await tester.tap(find.text('İptali onayla'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(repo.cancellationReason, 'Müşteri talebi');
      expect(action, findsNothing);
      expect(
        find.textContaining('İşletme tarafından iptal edildi'),
        findsOneWidget,
      );
      expect(find.text('Ayrıntı'), findsOneWidget);
    },
  );

  testWidgets(
    'business cancellation requires explicit confirmation and updates the list',
    (tester) async {
      final session = _BookingSession()..switchTo('manager');
      final repository = _FakeVenueCalendarRepository();
      addTearDown(session.dispose);
      await tester.pumpWidget(
        MyApp(
          authSession: session,
          venueCatalog: _FakeVenueRepository(),
          venueCalendarRepository: repository,
        ),
      );
      await tester.pumpAndSettle();
      await _openAccount(tester);
      final entry = find.text('İşletme görünümüne geç');
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Rezervasyonlar'));
      await tester.pumpAndSettle();
      expect(find.text('İşletme rezervasyonları'), findsOneWidget);
      expect(find.text('Köşk Salonu · Dış rezervasyon'), findsOneWidget);
      expect(find.textContaining('20 kişi'), findsOneWidget);
      expect(find.textContaining('Temizlik bitişi'), findsOneWidget);
      expect(repository.views, [VenueReservationView.all]);

      await tester.tap(find.text('Köşk Salonu · Dış rezervasyon'));
      await tester.pumpAndSettle();
      expect(find.text('Rezervasyon ayrıntısı'), findsOneWidget);
      expect(find.text('20 kişi'), findsOneWidget);
      expect(find.textContaining('Olağan iptal süresi'), findsOneWidget);
      expect(find.text('Rezervasyon iletişimi'), findsNothing);

      final cancel = find.text('İşletme olarak iptal et');
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      final confirm = find.widgetWithText(FilledButton, 'İptali onayla');
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();
      expect(repository.cancellationReason, isNull);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Kurgusal bakım');
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(repository.cancellationReason, 'Kurgusal bakım');
      expect(find.text('İşletme tarafından iptal edildi'), findsOneWidget);
      expect(find.text('İptal gerekçesi Kurgusal bakım'), findsOneWidget);
      expect(cancel, findsNothing);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byType(DropdownButtonFormField<VenueReservationView>),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('İptal edilen').last);
      await tester.pumpAndSettle();
      expect(repository.views, [
        VenueReservationView.all,
        VenueReservationView.all,
        VenueReservationView.cancelled,
      ]);
      expect(
        find.textContaining('İşletme tarafından iptal edildi'),
        findsOneWidget,
      );

      session.switchTo('customer');
      await tester.pumpAndSettle();
      expect(
        find.text('Oturum değişti. Rezervasyon listesini yeniden aç.'),
        findsOneWidget,
      );
    },
  );

  for (final reopen in [false, true]) {
    testWidgets(
      'changes the selected interval after confirmation (reopen=$reopen)',
      (tester) async {
        final session = _BookingSession()..switchTo('manager');
        final repository = _FakeVenueCalendarRepository();
        addTearDown(session.dispose);
        await tester.pumpWidget(
          MyApp(
            authSession: session,
            venueCatalog: _FakeVenueRepository(),
            venueCalendarRepository: repository,
          ),
        );
        await tester.pumpAndSettle();
        await _openAccount(tester);
        final entry = find.text('İşletme görünümüne geç');
        await tester.ensureVisible(entry);
        await tester.tap(entry);
        await tester.pumpAndSettle();
        final remove = find.byTooltip(
          reopen ? 'Kapatmayı yeniden aç' : 'Açık saati kaldır',
        );
        final changed = reopen
            ? repository.reopenedBlocks
            : repository.removedOpenings;
        await tester.ensureVisible(remove);
        await tester.tap(remove);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Vazgeç'));
        await tester.pumpAndSettle();
        expect(changed, isEmpty);

        await tester.tap(remove);
        await tester.pumpAndSettle();
        await tester.tap(find.text(reopen ? 'Yeniden aç' : 'Kaldır'));
        await tester.pumpAndSettle();
        expect(changed, [
          reopen
              ? _FakeVenueCalendarRepository.blockId
              : _FakeVenueCalendarRepository.openingId,
        ]);
        expect(
          find.text(
            reopen ? 'Kapatma yeniden açıldı.' : 'Açık saat kaldırıldı.',
          ),
          findsOneWidget,
        );
        expect(remove, findsNothing);
      },
    );
  }

  for (final kind in VenueIntervalKind.values) {
    testWidgets(
      'keeps an uncertain ${kind.name} and looks it up with the same request',
      (tester) async {
        final session = _BookingSession()..switchTo('manager');
        final journal = _OpeningJournal();
        final repository = _OpeningCalendarRepository(journal);
        addTearDown(session.dispose);
        await tester.pumpWidget(
          MyApp(
            authSession: session,
            venueCatalog: _FakeVenueRepository(),
            venueCalendarRepository: repository,
            reservationJournal: journal,
          ),
        );
        await tester.pumpAndSettle();
        await _openAccount(tester);
        final entry = find.text('İşletme görünümüne geç');
        await tester.ensureVisible(entry);
        await tester.tap(entry);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ekle'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('${kind.label} ekle'));
        await tester.pumpAndSettle();
        if (kind == VenueIntervalKind.externalReservation) {
          await tester.enterText(
            find.descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(TextField),
            ),
            '20',
          );
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Kaydet'));
        await tester.pumpAndSettle();
        final pending = journal.pending;
        expect(pending, isNotNull);
        expect(pending!.kind, kind);
        expect(
          pending.peopleCount,
          kind == VenueIntervalKind.externalReservation ? 20 : null,
        );
        expect(
          pending.endsAt.difference(pending.startsAt),
          const Duration(hours: 1),
        );
        expect(repository.sends, 1);
        expect(find.text('Ekle'), findsNothing);

        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        await tester.tap(entry);
        await tester.pumpAndSettle();
        expect(repository.sends, 1);
        await tester.tap(find.text('Sonucu sorgula'));
        await tester.pumpAndSettle();
        expect(repository.lookedUp?.requestId, pending.requestId);
        expect(journal.pending, isNull);
        expect(repository.lookedUp?.kind, kind);
        expect(repository.lookedUp?.peopleCount, pending.peopleCount);
        expect(find.text('${kind.label} kaydedildi.'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'venue access can be refreshed after assignment or a failed check',
    (tester) async {
      final session = _BookingSession()
        ..switchTo('12345678-1234-4000-8000-abcdef012345');
      addTearDown(session.dispose);
      final repository = _ChangingAssignmentRepository();
      await tester.pumpWidget(
        MyApp(
          authSession: session,
          venueCatalog: _FakeVenueRepository(),
          venueCalendarRepository: repository,
          profileRepository: _BookingProfile(),
          reservationRepository: _ListedReservationRepository(),
          reservationJournal: _UnusedReservationJournal(),
        ),
      );
      await tester.pumpAndSettle();
      await _openAccount(tester);
      final entry = find.text('İşletme görünümüne geç');
      expect(entry, findsNothing);
      final check = find.text('İşletme erişimini kontrol et');
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(find.textContaining('12345678'), findsOneWidget);
      expect(find.textContaining('abcdef012345'), findsNothing);
      expect(find.textContaining('mekân ataması yok'), findsOneWidget);
      expect(entry, findsNothing);

      repository.fails = true;
      final retry = find.text('Yeniden kontrol et');
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(find.textContaining('erişimi kontrol edilemedi'), findsOneWidget);
      expect(find.textContaining('mekân ataması yok'), findsNothing);
      expect(find.textContaining('private failure'), findsNothing);
      expect(entry, findsNothing);

      repository.fails = false;
      repository.assigned = true;
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(entry, findsOneWidget);
      expect(retry, findsNothing);
      expect(find.textContaining('12345678'), findsNothing);
      session.switchTo('customer');
      repository.assigned = false;
      await tester.pumpAndSettle();
      expect(entry, findsNothing);
      expect(check, findsOneWidget);
    },
  );

  testWidgets(
    'shows only the assigned venue calendar and clears it on account change',
    (tester) async {
      final session = _BookingSession()..switchTo('customer');
      addTearDown(session.dispose);
      await tester.pumpWidget(
        MyApp(
          authSession: session,
          venueCatalog: _FakeVenueRepository(),
          venueCalendarRepository: _FakeVenueCalendarRepository(),
        ),
      );
      await tester.pumpAndSettle();
      await _openAccount(tester);
      expect(find.text('İşletme görünümüne geç'), findsNothing);

      session.switchTo('manager');
      await tester.pumpAndSettle();
      final entry = find.text('İşletme görünümüne geç');
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.text('İşletme takvimi'), findsOneWidget);
      expect(find.text('Atanmış Test Mekânı'), findsOneWidget);
      expect(find.text('Köşk Salonu · Açık saat'), findsOneWidget);

      session.switchTo('customer');
      await tester.pumpAndSettle();
      expect(find.text('Atanmış Test Mekânı'), findsNothing);
      expect(find.text('Oturum değişti. Takvimi yeniden aç.'), findsOneWidget);
    },
  );

  testWidgets(
    'opens the signed-in account reservation list and clears it on account change',
    (tester) async {
      final account = _BookingSession()..switchTo('account-a');
      final repository = _ListedReservationRepository();
      addTearDown(account.dispose);
      await tester.pumpWidget(
        MyApp(
          venueCatalog: _FakeVenueRepository(),
          authSession: account,
          reservationRepository: repository,
        ),
      );
      await tester.pumpAndSettle();
      await _openAccount(tester);
      await tester.tap(find.text('Rezervasyonlarım'));
      await tester.pumpAndSettle();

      expect(repository.calls, [('account-a', 0)]);
      expect(find.text('Bulut Köşkü'), findsOneWidget);
      expect(find.text('Köşk Salonu · 20 kişi'), findsOneWidget);
      expect(find.text('1.200,00 TL'), findsOneWidget);
      expect(find.text('Kesinleşti'), findsOneWidget);
      expect(find.textContaining(_listedReservationId), findsOneWidget);

      account.switchTo('account-b');
      await tester.pumpAndSettle();
      expect(find.textContaining(_listedReservationId), findsNothing);
      expect(
        find.text('Oturum değişti. Rezervasyonlarını yeniden aç.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'shows the Istanbul deadline and respects the server cutoff on a small screen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final account = _BookingSession()..switchTo('account-a');
      final repository = _ListedReservationRepository()
        ..evaluatedAt = '2026-12-17T23:00:00Z';
      addTearDown(account.dispose);
      await tester.pumpWidget(
        MyApp(
          venueCatalog: _FakeVenueRepository(),
          authSession: account,
          reservationRepository: repository,
        ),
      );
      await tester.pumpAndSettle();
      await _openAccount(tester);
      await tester.tap(find.text('Rezervasyonlarım'));
      await tester.pumpAndSettle();
      expect(find.text('İptal için son saat 18.12.2026 02:00'), findsOneWidget);
      expect(find.text('Rezervasyonu iptal et'), findsOneWidget);
      expect(tester.takeException(), isNull);
      repository.evaluatedAt = '2026-12-17T23:00:01Z';
      await tester.tap(find.byTooltip('Listeyi yenile'));
      await tester.pumpAndSettle();
      expect(find.text('İptal süresi doldu.'), findsOneWidget);
      expect(find.text('Rezervasyonu iptal et'), findsNothing);
      expect(repository.cancellations, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shows venue cancellation details for the reservation owner', (
    tester,
  ) async {
    final account = _BookingSession()..switchTo('account-a');
    final repository = _ListedReservationRepository(venueCancelled: true);
    addTearDown(account.dispose);
    await tester.pumpWidget(
      MyApp(
        venueCatalog: _FakeVenueRepository(),
        authSession: account,
        reservationRepository: repository,
      ),
    );
    await tester.pumpAndSettle();
    await _openAccount(tester);
    await tester.tap(find.text('Rezervasyonlarım'));
    await tester.pumpAndSettle();

    expect(repository.detailReads, isEmpty);
    await tester.tap(find.text('İptal ayrıntısını gör'));
    await tester.pumpAndSettle();
    expect(repository.detailReads, [('account-a', _listedReservationId)]);
    expect(find.text('İstisnai hizmet verememe'), findsOneWidget);
    expect(find.text('Kurgusal elektrik arızası'), findsOneWidget);

    account.switchTo('account-b');
    await tester.pumpAndSettle();
    expect(find.text('Kurgusal elektrik arızası'), findsNothing);
    expect(
      find.text('Oturum değişti. Rezervasyonlarını yeniden aç.'),
      findsWidgets,
    );

    account.switchTo('account-a');
    await tester.pumpAndSettle();
    expect(find.text('Kurgusal elektrik arızası'), findsNothing);
  });

  testWidgets('reads the review status from the selected customer booking', (
    tester,
  ) async {
    final account = _BookingSession()..switchTo('account-a');
    final repository = _ListedReservationRepository();
    addTearDown(account.dispose);
    await tester.pumpWidget(
      MyApp(
        venueCatalog: _FakeVenueRepository(),
        authSession: account,
        reservationRepository: repository,
      ),
    );
    await tester.pumpAndSettle();
    await _openAccount(tester);
    await tester.tap(find.text('Rezervasyonlarım'));
    await tester.pumpAndSettle();

    expect(repository.reviewReads, isEmpty);
    await tester.tap(find.text('Değerlendirme durumu'));
    await tester.pumpAndSettle();
    expect(repository.reviewReads, [('account-a', _listedReservationId)]);
    expect(
      find.text('Etkinlik bittikten sonra değerlendirme yapabilirsin.'),
      findsOneWidget,
    );

    account.switchTo('account-b');
    await tester.pumpAndSettle();
    expect(find.text('Bulut Köşkü'), findsNothing);
  });

  testWidgets('confirms a saved review after a lost submission response', (
    tester,
  ) async {
    final account = _BookingSession()..switchTo('account-a');
    final repository = _ListedReservationRepository(reviewEligible: true);
    addTearDown(account.dispose);
    await tester.pumpWidget(
      MyApp(
        venueCatalog: _FakeVenueRepository(),
        authSession: account,
        reservationRepository: repository,
      ),
    );
    await tester.pumpAndSettle();
    await _openAccount(tester);
    await tester.tap(find.text('Rezervasyonlarım'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Değerlendirme durumu'));
    await tester.pumpAndSettle();

    final submit = find.widgetWithText(FilledButton, 'Değerlendirmeyi gönder');
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.tap(find.widgetWithText(ChoiceChip, '4'));
    await tester.enterText(find.byType(TextField), '  Deneme yorumu 🎈  ');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(repository.reviewWrites, [(4, 'Deneme yorumu 🎈')]);
    expect(
      find.text('Gönderim sonucu doğrulanamadı. Durumu yenile.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(
              FilledButton,
              'Aynı değerlendirmeyi tekrar gönder',
            ),
          )
          .onPressed,
      isNull,
    );

    await tester.tap(find.byTooltip('Durumu yenile'));
    await tester.pumpAndSettle();
    expect(find.text('Puanın 4/5'), findsOneWidget);
    expect(find.text('Deneme yorumu 🎈'), findsOneWidget);
    expect(repository.reviewWrites, hasLength(1));
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('deletes the selected review only after confirmation', (
    tester,
  ) async {
    final account = _BookingSession()..switchTo('account-a');
    final repository = _ListedReservationRepository(reviewEligible: true)
      .._storedReview = (4, 'Silinecek deneme yorumu');
    addTearDown(account.dispose);
    await tester.pumpWidget(
      MyApp(
        venueCatalog: _FakeVenueRepository(),
        authSession: account,
        reservationRepository: repository,
      ),
    );
    await tester.pumpAndSettle();
    await _openAccount(tester);
    await tester.tap(find.text('Rezervasyonlarım'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Değerlendirme durumu'));
    await tester.pumpAndSettle();
    expect(find.text('Silinecek deneme yorumu'), findsOneWidget);

    final delete = find.widgetWithText(TextButton, 'Değerlendirmeyi sil');
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(repository.reviewDeletions, isEmpty);

    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Değerlendirmeyi sil'));
    await tester.pumpAndSettle();
    expect(repository.reviewDeletions, [
      ('account-a', 'c9000000-0000-4000-8000-000000000001'),
    ]);
    expect(find.text('Değerlendirme silindi.'), findsOneWidget);
    expect(
      find.text('Bu rezervasyonun değerlendirme hakkı kullanıldı.'),
      findsOneWidget,
    );
    expect(find.text('Silinecek deneme yorumu'), findsNothing);
    expect(find.text('Değerlendirmeyi gönder'), findsNothing);
  });

  testWidgets('cancels only after confirmation and keeps the same card', (
    tester,
  ) async {
    final account = _BookingSession()..switchTo('account-a');
    final repository = _ListedReservationRepository();
    addTearDown(account.dispose);
    await tester.pumpWidget(
      MyApp(
        venueCatalog: _FakeVenueRepository(),
        authSession: account,
        reservationRepository: repository,
      ),
    );
    await tester.pumpAndSettle();
    await _openAccount(tester);
    await tester.tap(find.text('Rezervasyonlarım'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Rezervasyonu iptal et'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(repository.cancellations, isEmpty);
    expect(find.text('Kesinleşti'), findsOneWidget);

    await tester.tap(find.text('Rezervasyonu iptal et'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('İptali onayla'));
    await tester.pumpAndSettle();
    expect(repository.cancellations, [('account-a', _listedReservationId)]);
    expect(find.text('Müşteri tarafından iptal edildi'), findsOneWidget);
    expect(find.textContaining(_listedReservationId), findsOneWidget);
    expect(find.text('Rezervasyonu iptal et'), findsNothing);
  });

  testWidgets('selection summary scrolls on a narrow screen with large text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 520));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _FakeVenueRepository(failFirstDetail: false);
    const VenueServiceSelection selection = (
      mealPackageId: 'meal-a',
      extraServiceIds: ['photo'],
    );
    final preview = await repository.previewReservationSelection(
      _venue.id,
      VenueCandidate.fromJson(_FakeVenueRepository._candidate),
      20,
      null,
      selection,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('tr'),
        supportedLocales: const [Locale('tr')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              VenueSelectionSummary((
                venueName: _venue.name,
                preview: preview,
                selection: selection,
              )),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Seçimini incele'));
    await tester.pumpAndSettle();
    expect(find.text('Seçim ayrıntıları'), findsOneWidget);
    expect(find.text('Süsleme 600,00 TL'), findsNothing);
    expect(find.text('Fotoğraf 1.000,00 TL'), findsOneWidget);
    final total = find.text('Toplam 5.000,00 TL');
    await tester.ensureVisible(total);
    await tester.pumpAndSettle();
    expect(total.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'main route requests a private quote and honors the phone prerequisite',
    (tester) async {
      final catalog = _FakeVenueRepository(failFirstDetail: false);
      final session = _BookingSession()..switchTo('account-a');
      final profile = _BookingProfile();
      final reservation = _UnverifiedReservationRepository();
      await profile.save('account-a', 'Deneme', 'Katılımcı');
      addTearDown(session.dispose);

      await tester.pumpWidget(
        MyApp(
          venueCatalog: catalog,
          authSession: session,
          profileRepository: profile,
          reservationRepository: reservation,
          reservationJournal: _UnusedReservationJournal(),
        ),
      );
      await tester.pumpAndSettle();
      await _openFilters(tester);
      await tester.enterText(find.byType(TextFormField), '20');
      await tester.tap(find.text('Tarih ve saat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tarih seç'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tamam'));
      await tester.pumpAndSettle();
      final duration = find.widgetWithText(
        TextFormField,
        'Etkinlik süresi (saat)',
      );
      await tester.ensureVisible(duration);
      await tester.enterText(duration, '3');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(find.text('Uygula').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Uygula'));
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(
        find.text(_venue.name).hitTestable(),
        find.byType(CustomScrollView),
        const Offset(0, -120),
      );
      await tester.tap(find.text(_venue.name));
      await tester.pumpAndSettle();

      final selection = find.text('Seç ve ücreti kontrol et');
      await tester.ensureVisible(selection);
      await tester.pumpAndSettle();
      await tester.tap(selection);
      await tester.pumpAndSettle();
      final proceed = find.text('Rezervasyona devam et');
      await tester.ensureVisible(proceed);
      await tester.tap(proceed);
      await tester.pumpAndSettle();
      expect(find.text('20 kişi · 2.000,00 TL'), findsOneWidget);
      await tester.tap(find.text('Seçimini incele'));
      await tester.pumpAndSettle();
      expect(find.text('Bölüm ücreti 2.000,00 TL'), findsOneWidget);
      expect(find.text('Doğum Günü Menüsü'), findsNothing);
      expect(find.text('Süsleme 600,00 TL'), findsNothing);
      expect(reservation.request, isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Onay özetini incele'));
      await tester.tap(find.text('Onay özetini incele'));
      await tester.pumpAndSettle();

      final request = reservation.request!;
      final preview = catalog.selectionRequests.single;
      expect(request.sectionId, preview.sectionId);
      expect(request.startsAt, preview.startsAt);
      expect(request.endsAt, preview.endsAt);
      expect(request.peopleCount, 20);
      expect(
        find.text('Rezervasyon için telefonunun doğrulanmış olması gerekiyor.'),
        findsOneWidget,
      );
      expect(find.text('Rezervasyonu kesinleştir'), findsNothing);
    },
  );

  testWidgets(
    'opens and retries public detail while preserving search on back',
    (tester) async {
      final repository = _FakeVenueRepository();

      await tester.pumpWidget(MyApp(venueCatalog: repository));
      await tester.pumpAndSettle();
      await _openFilters(tester);
      await tester.enterText(find.byType(TextFormField), '20');
      await tester.tap(find.text('Uygula'));
      await tester.pumpAndSettle();

      expect(find.text('20 kişi için sonuçlar'), findsOneWidget);
      await tester.tap(find.text(_venue.name));
      await tester.pumpAndSettle();

      expect(repository.detailIds, [_venue.id]);
      expect(find.text('Mekân bilgileri yüklenemedi.'), findsOneWidget);
      await tester.tap(find.text('Tekrar dene'));
      await tester.pumpAndSettle();

      expect(repository.detailIds, [_venue.id, _venue.id]);
      expect(find.text(_venue.name), findsOneWidget);
      expect(find.text(_venue.description), findsOneWidget);
      expect(find.text('Uçak Salonu'), findsOneWidget);
      expect(find.text('10–35 kişi'), findsOneWidget);
      expect(find.text('En fazla 28 kişi'), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      expect(find.text('İzmit, Kocaeli'), findsOneWidget);
      expect(find.text('20 kişi için sonuçlar'), findsOneWidget);
      expect(repository.peopleFilters, [null, 20]);
      expect(repository.candidateRequests, isEmpty);
    },
  );

  testWidgets('opens and pages through reviews as a guest', (tester) async {
    final repository = _FakeVenueRepository(
      failFirstDetail: false,
      withReviews: true,
    );
    await tester.pumpWidget(MyApp(venueCatalog: repository));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_venue.name));
    await tester.pumpAndSettle();

    expect(repository.reviewRequests, [(_venue.id, 0)]);
    expect(find.text('4,5/5 · 2 değerlendirme'), findsOneWidget);
    expect(find.text('Deneme yorumu'), findsOneWidget);

    final more = find.text('Daha fazla değerlendirme');
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();

    expect(repository.reviewRequests, [(_venue.id, 0), (_venue.id, 1)]);
    expect(find.text('4,5/5 · 2 değerlendirme'), findsOneWidget);
    expect(find.text('Konuk B.'), findsOneWidget);
    expect(find.text('Deneme yorumu'), findsOneWidget);
    expect(more, findsNothing);
  });

  testWidgets(
    'shows estimated services separately from the current selection',
    (tester) async {
      final repository = _FakeVenueRepository(failFirstDetail: false);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('tr'),
          supportedLocales: const [Locale('tr')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: VenueDetailScreen(
            venueId: _venue.id,
            loadDetail: repository.getVenueDetail,
            loadReviews: repository.listVenueReviews,
            loadCandidates: (_, _, {required wantedServices}) async => [
              VenueCandidate.fromJson({
                ..._FakeVenueRepository._candidate,
                'preview_total_kurus': 250000,
                'missing_services': ['PHOTOGRAPHY'],
              }),
            ],
            loadSelection: repository.previewReservationSelection,
            preview: const (
              filter: (
                peopleCount: 20,
                eventTime: (
                  date: '2026-12-05',
                  startHour: 22,
                  durationHours: 3,
                ),
                budget: null,
              ),
              wantedServices: {
                VenueSearchService.decoration,
                VenueSearchService.photography,
                VenueSearchService.food,
              },
              sectionId: 'section-a',
              startHour: 22,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final select = find.text('Seç ve ücreti kontrol et');
      await tester.ensureVisible(select);
      await tester.pumpAndSettle();
      await tester.tap(select);
      await tester.pumpAndSettle();
      expect(find.text('Aramadaki tahmin 2.500,00 TL'), findsOneWidget);
      expect(find.text('Bölüm + Süsleme'), findsOneWidget);
      expect(find.text('Bu saatte sunulmuyor · Fotoğraf'), findsOneWidget);
      expect(find.text('Yemek paketi tahmine dahil değil.'), findsOneWidget);
      expect(repository.selectionRequests.single.mealPackageId, isNull);
      expect(repository.selectionRequests.single.extraServiceIds, isEmpty);
      expect(find.text('Toplam 2.000,00 TL'), findsOneWidget);
      final decoration = find.byKey(const ValueKey('decoration'));
      await tester.ensureVisible(decoration);
      await tester.tap(decoration);
      await tester.pumpAndSettle();
      expect(find.text('Toplam 2.600,00 TL'), findsOneWidget);
      expect(find.text('Aramadaki tahmin 2.500,00 TL'), findsOneWidget);
    },
  );

  for (final loseMeal in [false, true]) {
    testWidgets(
      'requires a decision when a service disappears, meal=$loseMeal',
      (tester) async {
        final repository = _FakeVenueRepository(failFirstDetail: false);
        final candidate = VenueCandidate.fromJson(
          _FakeVenueRepository._candidate,
        );
        final calls = <VenueServiceSelection>[];
        bool expired = false;
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('tr'),
            supportedLocales: const [Locale('tr')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: VenueSelectionPreviewSheet(
                venueName: _venue.name,
                load: (selection) async {
                  calls.add(selection);
                  if (expired && loseMeal && selection.mealPackageId != null) {
                    throw VenueSelectionProblem.mealUnavailable;
                  }
                  if (expired && selection.extraServiceIds.contains('photo')) {
                    throw VenueSelectionProblem.extraServiceUnavailable;
                  }
                  final result = await repository.previewReservationSelection(
                    _venue.id,
                    candidate,
                    20,
                    null,
                    selection,
                  );
                  if (expired) {
                    result.extraServices.removeWhere((s) => s.id == 'photo');
                    if (loseMeal) result.mealPackages.clear();
                  }
                  return result;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Future<void> tap(Finder f) async {
          await tester.ensureVisible(f);
          await tester.pumpAndSettle();
          await tester.tap(f);
          await tester.pumpAndSettle();
        }

        await tap(find.byType(DropdownButton<String>));
        await tap(find.textContaining('Doğum Günü Menüsü').last);
        await tap(find.byKey(const ValueKey('photo')));
        expired = true;
        await tap(find.byKey(const ValueKey('decoration')));
        expect(find.text('Hizmetler değişti'), findsOneWidget);
        expect(find.text('Fotoğraf artık sunulmuyor.'), findsOneWidget);
        if (loseMeal) {
          expect(
            find.text('Doğum Günü Menüsü artık sunulmuyor.'),
            findsOneWidget,
          );
        }
        expect(
          find.text(loseMeal ? 'Toplam 2.600,00 TL' : 'Toplam 4.600,00 TL'),
          findsOneWidget,
        );
        expect(find.text('Seçim önizlemesi'), findsNothing);
        final before = calls.length;
        await tap(find.text('Seçimi güncelle'));
        expect(calls, hasLength(before + 1));
        expect(calls.last.extraServiceIds, ['decoration']);
        expect(calls.last.mealPackageId, loseMeal ? null : 'meal-a');
        expect(find.byKey(const ValueKey('photo')), findsNothing);
        expect(find.text('Seçim önizlemesi'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'loads fresh detail options using the last applied dated filter',
    (tester) async {
      final repository = _FakeVenueRepository(failFirstDetail: false);
      final account = _BookingSession();
      final profile = _BookingProfile();
      final phone = _BookingPhone();
      addTearDown(account.dispose);
      await tester.pumpWidget(
        MyApp(
          venueCatalog: repository,
          authSession: account,
          profileRepository: profile,
          phoneDemo: phone,
        ),
      );
      await tester.pumpAndSettle();
      await _openFilters(tester);
      await tester.enterText(find.byType(TextFormField), '20');
      await tester.tap(find.text('Tarih ve saat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tarih seç'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tamam'));
      await tester.pumpAndSettle();

      final duration = find.widgetWithText(
        TextFormField,
        'Etkinlik süresi (saat)',
      );
      final maxBudget = find.widgetWithText(TextFormField, 'Üst bütçe (TL)');
      await tester.ensureVisible(duration);
      await tester.enterText(duration, '3');
      await tester.ensureVisible(maxBudget);
      await tester.enterText(maxBudget, '1900');
      await tester.pumpAndSettle();
      expect(find.text('Uygula').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Uygula'));
      await tester.pumpAndSettle();

      await _openFilters(tester);
      await tester.ensureVisible(maxBudget);
      await tester.enterText(maxBudget, '1699');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.tap(find.byTooltip('Filtreleri kapat'));
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(
        find.text(_venue.name).hitTestable(),
        find.byType(CustomScrollView),
        const Offset(0, -120),
        maxIteration: 6,
      );
      await tester.tap(find.text(_venue.name));
      await tester.pumpAndSettle();

      final request = repository.candidateRequests.single;
      expect(request.venueId, _venue.id);
      expect(request.filter.peopleCount, 20);
      expect(request.filter.eventTime?.startHour, isNull);
      expect(request.filter.eventTime?.durationHours, 3);
      expect(request.filter.budget, (minKurus: null, maxKurus: 190000));
      expect(find.text('Uygun bölüm ve saatler'), findsOneWidget);
      expect(
        find.text('Aramada gösterilen bölüm ve saat artık uygun değil.'),
        findsOneWidget,
      );
      expect(find.textContaining('1.900,00 TL'), findsOneWidget);
      expect(find.textContaining('22:00'), findsOneWidget);
      expect(find.textContaining('01:00'), findsOneWidget);
      expect(find.textContaining('02:00'), findsOneWidget);

      final select = find.text('Seç ve ücreti kontrol et');
      await tester.ensureVisible(select);
      await tester.pumpAndSettle();
      await tester.tap(select);
      await tester.pumpAndSettle();

      final selection = repository.selectionRequests.single;
      expect(selection.venueId, _venue.id);
      expect(selection.sectionId, 'section-a');
      expect(selection.startsAt, DateTime.utc(2026, 12, 5, 19));
      expect(selection.endsAt, DateTime.utc(2026, 12, 5, 22));
      expect(selection.peopleCount, 20);
      expect(selection.budget, (minKurus: null, maxKurus: 190000));
      expect(find.text('Güncel bölüm ücreti 2.000,00 TL'), findsOneWidget);
      expect(find.text('Arama bütçesini 100,00 TL aşıyor.'), findsOneWidget);
      expect(find.text('Toplam 2.000,00 TL'), findsOneWidget);
      expect(selection.mealPackageId, isNull);

      final meals = find.byType(DropdownButton<String>);
      await tester.tap(meals);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Doğum Günü Menüsü').last);
      await tester.pumpAndSettle();

      expect(repository.selectionRequests.last.mealPackageId, 'meal-a');
      expect(
        find.text('Yemek 20 kişi × 100,00 TL = 2.000,00 TL'),
        findsOneWidget,
      );
      expect(find.text('Toplam 4.000,00 TL'), findsOneWidget);
      expect(find.text('Arama bütçesini 2.100,00 TL aşıyor.'), findsOneWidget);

      final decoration = find.byKey(const ValueKey('decoration'));
      final photo = find.byKey(const ValueKey('photo'));
      await tester.ensureVisible(decoration);
      await tester.tap(decoration);
      await tester.pumpAndSettle();
      expect(repository.selectionRequests.last.extraServiceIds, ['decoration']);
      expect(repository.selectionRequests.last.mealPackageId, 'meal-a');
      expect(find.text('Toplam 4.600,00 TL'), findsOneWidget);

      await tester.ensureVisible(photo);
      await tester.tap(photo);
      await tester.pumpAndSettle();
      expect(repository.selectionRequests.last.extraServiceIds, [
        'decoration',
        'photo',
      ]);
      expect(find.text('Süsleme 600,00 TL'), findsOneWidget);
      expect(find.text('Fotoğraf 1.000,00 TL'), findsOneWidget);
      expect(find.text('Toplam 5.600,00 TL'), findsOneWidget);
      expect(find.text('Arama bütçesini 3.700,00 TL aşıyor.'), findsOneWidget);

      final beforeAccountStep = repository.selectionRequests.last;
      final continueBooking = find.text('Rezervasyona devam et');
      await tester.ensureVisible(continueBooking);
      final requestCount = repository.selectionRequests.length;
      await tester.tap(continueBooking);
      await tester.pumpAndSettle();
      expect(find.text('Bütçe aşıldı'), findsOneWidget);
      expect(find.text('Üst sınır 1.900,00 TL'), findsOneWidget);
      expect(find.text('Rezervasyon hazırlığı'), findsNothing);
      await tester.tap(find.text('Seçime dön'));
      await tester.pumpAndSettle();
      expect(find.text('Bütçe aşıldı'), findsNothing);
      expect(tester.widget<DropdownButton<String>>(meals).value, 'meal-a');
      expect(tester.widget<CheckboxListTile>(decoration).value, isTrue);
      expect(tester.widget<CheckboxListTile>(photo).value, isTrue);
      expect(find.text('Toplam 5.600,00 TL'), findsOneWidget);
      expect(repository.selectionRequests, hasLength(requestCount));
      await tester.tap(continueBooking);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bu tutarla devam et'));
      await tester.pumpAndSettle();
      expect(find.text('Rezervasyon hazırlığı'), findsOneWidget);
      expect(
        find.text('Rezervasyona devam etmek için giriş yap.'),
        findsOneWidget,
      );
      expect(profile.reads, isEmpty);
      expect(find.text(_venue.name), findsOneWidget);
      expect(find.text('20 kişi · 5.600,00 TL'), findsOneWidget);
      expect(find.text('Bu saat henüz sana ayrılmadı.'), findsOneWidget);
      await tester.tap(find.text('Seçimini incele'));
      await tester.pumpAndSettle();
      expect(find.text('Seçim ayrıntıları'), findsOneWidget);
      expect(find.text('Uçak Salonu'), findsOneWidget);
      expect(
        find.text('Etkinlik 05.12.2026 22:00 – 06.12.2026 01:00'),
        findsOneWidget,
      );
      expect(find.text('Doğum Günü Menüsü'), findsOneWidget);
      expect(
        find.text('Yemek 20 kişi × 100,00 TL = 2.000,00 TL'),
        findsOneWidget,
      );
      expect(find.text('Süsleme 600,00 TL'), findsOneWidget);
      expect(find.text('Fotoğraf 1.000,00 TL'), findsOneWidget);
      expect(find.text('Toplam 5.600,00 TL'), findsOneWidget);
      expect(find.text('Arama bütçesini 3.700,00 TL aşıyor.'), findsOneWidget);
      await tester.tap(find.byTooltip('Ayrıntıları kapat'));
      await tester.pumpAndSettle();
      expect(find.text('Seçim ayrıntıları'), findsNothing);
      expect(repository.selectionRequests, hasLength(requestCount));
      expect(profile.reads, isEmpty);

      await tester.ensureVisible(find.text('Google ile giriş yap'));
      await tester.tap(find.text('Google ile giriş yap'));
      await tester.pumpAndSettle();
      expect(find.text('Profili tamamla'), findsOneWidget);
      await tester.tap(find.text('Profili tamamla'));
      await tester.pumpAndSettle();
      final profileFields = find.byType(TextFormField);
      await tester.enterText(profileFields.first, 'Deneme');
      await tester.enterText(profileFields.last, 'Katılımcı');
      await tester.tap(find.text('Kaydet'));
      await tester.pumpAndSettle();
      expect(find.text('Profil kaydedildi.'), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Telefon doğrulaması'), findsOneWidget);
      expect(find.text('20 kişi · 5.600,00 TL'), findsOneWidget);
      await tester.enterText(find.byType(TextField), ' +1 (202) 555-0123 ');
      await tester.tap(find.text('Kod gönder'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Yeniden gönder ('), findsOneWidget);
      await tester.enterText(find.byType(TextField), '000000');
      await tester.tap(find.text('Kodu doğrula'));
      await tester.pumpAndSettle();
      expect(
        find.text('Kod yanlış veya süresi dolmuş. Tekrar dene.'),
        findsOneWidget,
      );
      expect(find.text('Telefon kurgusal olarak doğrulandı.'), findsNothing);
      expect(find.text('Onay özetini incele'), findsNothing);
      await tester.enterText(find.byType(TextField), '123456');
      await tester.tap(find.text('Kodu doğrula'));
      await tester.pumpAndSettle();
      expect(find.text('Telefon kurgusal olarak doğrulandı.'), findsOneWidget);
      final returnToSelection = find.text('Seçime dön');
      await tester.ensureVisible(returnToSelection);
      await tester.tap(returnToSelection);
      await tester.pumpAndSettle();
      expect(find.text('Seçim önizlemesi'), findsOneWidget);
      expect(find.text('Toplam 5.600,00 TL'), findsOneWidget);
      expect(repository.selectionRequests.last, beforeAccountStep);
      expect(profile.reads, ['account-a', 'account-a', 'account-a']);

      final openReview = find.text('Onay özetini incele');
      Future<void> requestReview() async {
        await tester.ensureVisible(continueBooking);
        await tester.tap(continueBooking);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bu tutarla devam et'));
        await tester.pumpAndSettle();
        await tester.tap(openReview);
        await tester.pumpAndSettle();
      }

      repository.sectionPriceKurus = 215000;
      await requestReview();
      expect(find.text('Rezervasyon onay özeti'), findsOneWidget);
      expect(find.text('Deneme Katılımcı'), findsOneWidget);
      expect(find.text('+12025550123 (kurgusal)'), findsOneWidget);
      expect(find.text('Doğum Günü Menüsü'), findsOneWidget);
      expect(find.text('Süsleme 600,00 TL'), findsOneWidget);
      expect(find.text('Fotoğraf 1.000,00 TL'), findsOneWidget);
      expect(find.textContaining('Önceki toplam 5.600,00 TL'), findsOneWidget);
      expect(find.text('Toplam 5.750,00 TL'), findsOneWidget);
      expect(find.textContaining('İptal için son saat'), findsOneWidget);
      expect(repository.selectionRequests.last, beforeAccountStep);

      await tester.ensureVisible(returnToSelection);
      await tester.tap(returnToSelection);
      await tester.pumpAndSettle();
      expect(find.text('Deneme Katılımcı'), findsNothing);
      expect(find.text('Seçim önizlemesi'), findsOneWidget);
      expect(find.text('Toplam 5.750,00 TL'), findsOneWidget);
      repository.sectionPriceKurus = 200000;

      await tester.ensureVisible(photo);
      await tester.tap(photo);
      await tester.pumpAndSettle();
      expect(repository.selectionRequests.last.extraServiceIds, ['decoration']);
      expect(find.text('Fotoğraf 1.000,00 TL'), findsNothing);
      expect(find.text('Toplam 4.600,00 TL'), findsOneWidget);

      await tester.ensureVisible(meals);
      await tester.tap(meals);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Paketsiz').last);
      await tester.pumpAndSettle();

      expect(repository.selectionRequests.last.mealPackageId, isNull);
      expect(repository.selectionRequests.last.extraServiceIds, ['decoration']);
      expect(find.text('Toplam 2.600,00 TL'), findsOneWidget);
      expect(find.textContaining('Yemek 20 kişi'), findsNothing);

      await tester.ensureVisible(decoration);
      await tester.tap(decoration);
      await tester.pumpAndSettle();
      expect(repository.selectionRequests.last.extraServiceIds, isEmpty);
      expect(find.text('Toplam 2.000,00 TL'), findsOneWidget);

      repository.selectionUnavailable = true;
      await requestReview();
      expect(
        find.textContaining('Bu bölüm ve saat artık uygun değil'),
        findsOneWidget,
      );
      expect(find.text('Rezervasyon onay özeti'), findsNothing);
      expect(find.text('Deneme Katılımcı'), findsNothing);
      expect(find.text('Toplam 2.000,00 TL'), findsNothing);

      repository.selectionUnavailable = false;
      await tester.tap(find.text('Kapat'));
      await tester.pumpAndSettle();
      await tester.tap(select);
      await tester.pumpAndSettle();
      await requestReview();
      expect(find.text('Rezervasyon onay özeti'), findsOneWidget);

      account.switchTo('account-b');
      await tester.pumpAndSettle();
      expect(
        find.text('Oturum değişti. Devam etmek için seçimini yeniden yap.'),
        findsOneWidget,
      );
      expect(find.text('Toplam 2.000,00 TL'), findsNothing);
      expect(find.text('+12025550123 (kurgusal)'), findsNothing);
      expect(find.text('Deneme Katılımcı'), findsNothing);
      await tester.tap(find.text('Kapat'));
      await tester.pumpAndSettle();
      repository.selectionUnavailable = true;
      await tester.tap(select);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Bu bölüm ve saat artık uygun değil'),
        findsOneWidget,
      );
      expect(find.textContaining('Güncel bölüm ücreti'), findsNothing);
    },
  );
}

class _UnusedReservationJournal extends Fake implements ReservationJournal {}

const _listedReservationId = 'b1000000-0000-4000-8000-000000000001';

class _EmptyJournal extends Fake implements ReservationJournal {
  @override
  Future<List<PendingReservationConfirmation>> list(String ownerId) async => [];
}

class _ListedReservationRepository extends Fake
    implements ReservationRpcRepository {
  final bool empty;

  _ListedReservationRepository({
    this.empty = false,
    this.venueCancelled = false,
    this.reviewEligible = false,
  });

  String evaluatedAt = '2026-12-11T10:00:00Z';
  final bool venueCancelled;
  final calls = <(String, int)>[];
  final cancellations = <(String, String)>[];
  final detailReads = <(String, String)>[];
  final reviewReads = <(String, String)>[];
  final bool reviewEligible;
  final reviewWrites = <(int, String?)>[];
  final reviewDeletions = <(String, String)>[];
  (int, String?)? _storedReview;
  bool _reviewDeleted = false;

  @override
  Future<void> deleteReview(String ownerId, String reviewId) async {
    reviewDeletions.add((ownerId, reviewId));
    _storedReview = null;
    _reviewDeleted = true;
  }

  @override
  Future<ReservationReviewDetails> submitReview(
    String ownerId,
    String reservationId, {
    required int rating,
    String? comment,
  }) async {
    reviewWrites.add((rating, comment));
    _storedReview = (rating, comment);
    throw StateError('Simulated lost response');
  }

  @override
  Future<ReservationReviewDetails> getReviewStatus(
    String ownerId,
    String reservationId,
  ) async {
    reviewReads.add((ownerId, reservationId));
    return ReservationReviewDetails.fromJson(
      requestId: 'fixture',
      reservationId: reservationId,
      row: {
        'ok': true,
        'requestId': 'fixture',
        'reservationId': reservationId,
        if (_storedReview case (final rating, final comment)) ...{
          'reservationReviewState': 'ACTIVE',
          'reviewId': 'c9000000-0000-4000-8000-000000000001',
          'activeVenueReview': {
            'reviewId': 'c9000000-0000-4000-8000-000000000001',
            'rating': rating,
            'comment': comment,
          },
          'eligibility': {'canSubmit': false, 'reason': 'REVIEW_RIGHT_USED'},
        } else if (_reviewDeleted)
          'eligibility': {'canSubmit': false, 'reason': 'REVIEW_RIGHT_USED'}
        else
          'eligibility': {
            'canSubmit': reviewEligible,
            'reason': reviewEligible ? null : 'RESERVATION_NOT_ENDED',
          },
      },
    );
  }

  @override
  Future<CustomerVenueCancellation> getVenueCancellation(
    String ownerId,
    String reservationId,
  ) async {
    detailReads.add((ownerId, reservationId));
    return CustomerVenueCancellation.fromJson(
      requestId: 'fixture',
      reservationId: reservationId,
      row: {
        'ok': true,
        'requestId': 'fixture',
        'accessContext': 'CUSTOMER',
        'timeZone': 'Europe/Istanbul',
        'reservation': {
          'reservationId': reservationId,
          'source': 'APP',
          'status': 'CANCELLED_BY_VENUE',
          'cancellation': {
            'actorRole': 'VENUE',
            'kind': 'EXCEPTIONAL_SERVICE_UNAVAILABLE',
            'reason': 'Kurgusal elektrik arızası',
            'cancelledAt': '2026-12-18T09:45:00Z',
          },
        },
      },
    );
  }

  @override
  Future<CustomerCancellationResult> cancelMyReservation(
    String ownerId,
    String reservationId,
  ) async {
    cancellations.add((ownerId, reservationId));
    return CustomerCancellationResult.fromJson(
      requestId: 'fixture',
      reservationId: reservationId,
      row: {
        'ok': true,
        'requestId': 'fixture',
        'evaluatedAt': '2026-12-11T10:01:00Z',
        'effect': 'CANCELLED',
        'reservation': {
          'reservationId': reservationId,
          'status': 'CANCELLED_BY_CUSTOMER',
        },
      },
    );
  }

  @override
  Future<CustomerReservationPage> listMyReservations(
    String ownerId, {
    int offset = 0,
  }) async {
    calls.add((ownerId, offset));
    return CustomerReservationPage.fromJson(
      requestId: 'fixture',
      limit: 20,
      offset: offset,
      row: {
        'ok': true,
        'requestId': 'fixture',
        'timeZone': 'Europe/Istanbul',
        'evaluatedAt': evaluatedAt,
        'page': {'offset': offset, 'limit': 20, 'hasMore': false},
        'items': empty
            ? []
            : [
                {
                  'reservationId': _listedReservationId,
                  'source': 'APP',
                  'currency': 'TRY',
                  'status': venueCancelled ? 'CANCELLED_BY_VENUE' : 'CONFIRMED',
                  'timePhase': venueCancelled ? 'CANCELLED' : 'UPCOMING',
                  'venueName': 'Bulut Köşkü',
                  'sectionName': 'Köşk Salonu',
                  'startsAt': '2026-12-18T11:00:00+00:00',
                  'endsAt': '2026-12-18T13:00:00+00:00',
                  'peopleCount': 20,
                  'totalKurus': 120000,
                },
              ],
      },
    );
  }
}

class _ChangingAssignmentRepository extends _FakeVenueCalendarRepository {
  bool fails = false;
  bool assigned = false;

  @override
  Future<bool> hasAssignment(String ownerId) async {
    if (fails) throw StateError('private failure');
    return assigned;
  }
}

class _FakeVenueCalendarRepository extends Fake
    implements VenueCalendarRepository {
  static const openingId = '7371dfba-720c-4ff2-b534-3cbd417c397b';
  static const blockId = 'b9000000-0000-4000-8000-000000000205';
  final removedOpenings = <String>[];
  final reopenedBlocks = <String>[];
  final views = <VenueReservationView>[];
  bool includeBooking = false;
  String? cancellationReason;
  static const _reservation = {
    'reservationId': '11be2d7a-f515-42f1-a790-8d1378ef9e00',
    'source': 'EXTERNAL',
    'status': 'CONFIRMED',
    'timePhase': 'UPCOMING',
    'sectionName': 'Köşk Salonu',
    'venueName': 'Atanmış Test Mekânı',
    'startsAt': '2026-12-18T07:00:00Z',
    'endsAt': '2026-12-18T08:00:00Z',
    'cleanupEndsAt': '2026-12-18T09:00:00Z',
    'peopleCount': 20,
    'priceItems': <Map<String, dynamic>>[],
  };

  Map<String, dynamic> get _currentReservation => {
    ..._reservation,
    if (cancellationReason case final reason?) ...{
      'status': 'CANCELLED_BY_VENUE',
      'timePhase': 'CANCELLED',
      'cancellation': {
        'actorRole': 'VENUE',
        'kind': 'NORMAL',
        'reason': reason,
        'cancelledAt': '2026-12-11T10:00:00Z',
      },
    },
  };

  @override
  Future<void> cancelVenueReservation(
    String ownerId,
    String reservationId,
    VenueCancellationMode mode,
    String reason,
  ) async {
    expect(ownerId, 'manager');
    expect(reservationId, _reservation['reservationId']);
    expect(mode, VenueCancellationMode.normal);
    cancellationReason = reason;
  }

  @override
  Future<VenueReservationDetail> readReservationDetail(
    String ownerId,
    String reservationId,
  ) async {
    expect(ownerId, 'manager');
    expect(reservationId, _reservation['reservationId']);
    return VenueReservationDetail.fromJson(
      {
        'ok': true,
        'requestId': 'fixture',
        'accessContext': 'VENUE',
        'timeZone': 'Europe/Istanbul',
        'reservation': _currentReservation,
        'actions': {
          'venueCancellationMode': cancellationReason == null ? 'NORMAL' : null,
          'normalCancellationUntil': '2026-12-17T19:00:00Z',
        },
      },
      requestId: 'fixture',
      reservationId: reservationId,
    );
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
    expect(ownerId, 'manager');
    views.add(view);
    return VenueReservationPage.fromJson(
      {
        'ok': true,
        'requestId': 'fixture',
        'timeZone': 'Europe/Istanbul',
        'sections': [
          {
            'sectionId': '4910d172-3d41-4cd0-9960-231045678003',
            'name': 'Köşk Salonu',
          },
        ],
        'page': {'limit': 20, 'offset': offset, 'hasMore': false},
        'items': [
          if (view == VenueReservationView.all ||
              (view == VenueReservationView.cancelled &&
                  cancellationReason != null))
            _currentReservation,
        ],
      },
      requestId: 'fixture',
      limit: 20,
      offset: offset,
    );
  }

  @override
  Future<bool> hasAssignment(String ownerId) async => ownerId == 'manager';

  @override
  Future<void> removeOpenWindow(String ownerId, String openWindowId) async {
    expect(ownerId, 'manager');
    removedOpenings.add(openWindowId);
  }

  @override
  Future<void> reopenCalendarBlock(String ownerId, String blockId) async {
    expect(ownerId, 'manager');
    reopenedBlocks.add(blockId);
  }

  @override
  Future<VenueCalendar> readDay(String ownerId, DateTime day) async {
    expect(ownerId, 'manager');
    const section = '4910d172-3d41-4cd0-9960-231045678003';
    return VenueCalendar.fromJson({
      'venue': {'name': 'Atanmış Test Mekânı'},
      'sections': [
        {'sectionId': section, 'name': 'Köşk Salonu'},
      ],
      'openWindows': [
        if (!removedOpenings.contains(openingId))
          {
            'openWindowId': openingId,
            'sectionId': section,
            'startsAt': '2026-12-18T11:00:00Z',
            'endsAt': '2026-12-18T14:00:00Z',
          },
      ],
      'reservations': [
        if (includeBooking)
          {
            ..._currentReservation,
            'sectionId': section,
            'startsAt': DateTime.now()
                .toUtc()
                .add(const Duration(days: 2))
                .toIso8601String(),
            'endsAt': DateTime.now()
                .toUtc()
                .add(const Duration(days: 2, hours: 1))
                .toIso8601String(),
            'cleanupEndsAt': DateTime.now()
                .toUtc()
                .add(const Duration(days: 2, hours: 2))
                .toIso8601String(),
          },
      ],
      'calendarBlocks': [
        if (!reopenedBlocks.contains(blockId))
          {
            'blockId': blockId,
            'sectionId': section,
            'reasonType': 'MANUAL',
            'startsAt': '2026-12-18T13:00:00Z',
            'endsAt': '2026-12-18T14:00:00Z',
          },
      ],
    });
  }
}

class _OpeningJournal extends Fake
    implements ReservationJournal, VenueIntervalJournal {
  VenueIntervalRequest? pending;

  @override
  Future<void> recordInterval(VenueIntervalRequest entry) async {
    pending = entry;
  }

  @override
  Future<VenueIntervalRequest?> readInterval(String ownerId) async =>
      pending?.ownerId == ownerId ? pending : null;

  @override
  Future<void> removeInterval(VenueIntervalRequest entry) async {
    expect(entry, same(pending));
    pending = null;
  }
}

class _OpeningCalendarRepository extends _FakeVenueCalendarRepository {
  _OpeningCalendarRepository(this.journal);

  final _OpeningJournal journal;
  int sends = 0;
  VenueIntervalRequest? lookedUp;

  @override
  Future<VenueIntervalOutcome> createInterval(
    VenueIntervalRequest request,
  ) async {
    expect(request, same(journal.pending));
    sends++;
    return VenueIntervalOutcome.unknown;
  }

  @override
  Future<VenueIntervalOutcome> readIntervalOutcome(
    VenueIntervalRequest request,
  ) async {
    lookedUp = request;
    return readVenueIntervalOutcome(request, {
      'ok': true,
      'clientRequestId': request.requestId,
      'resultState': 'KNOWN',
      'operation': {'type': request.kind.operationType, 'outcome': 'SUCCEEDED'},
      request.kind.resultKey: {
        'sectionId': request.sectionId,
        'startsAt': request.startsAt.toIso8601String(),
        'endsAt': request.endsAt.toIso8601String(),
        'peopleCount': request.peopleCount,
        'active': true,
      },
    });
  }
}

class _UnverifiedReservationRepository extends Fake
    implements ReservationRpcRepository {
  ReservationQuoteRequest? request;

  @override
  Future<ReservationQuote> prepareQuote(
    String ownerId,
    ReservationQuoteRequest request,
  ) async {
    expect(ownerId, 'account-a');
    this.request = request;
    throw const PostgrestException(
      message: 'verified_phone_required',
      code: 'P0001',
    );
  }
}

class _FakeVenueRepository extends Fake implements VenueCatalogRepository {
  _FakeVenueRepository({this.failFirstDetail = true, this.withReviews = false});

  final bool failFirstDetail;
  final bool withReviews;
  final reviewRequests = <(String, int)>[];
  int sectionPriceKurus = 200000;
  bool selectionUnavailable = false;
  final detailIds = <String>[];
  final candidateRequests = <({String venueId, VenueCatalogFilter filter})>[];
  final peopleFilters = <int?>[];
  final selectionRequests =
      <
        ({
          String venueId,
          String sectionId,
          DateTime startsAt,
          DateTime endsAt,
          int peopleCount,
          VenueBudget? budget,
          String? mealPackageId,
          List<String> extraServiceIds,
        })
      >[];

  static const _candidate = {
    'section_id': 'section-a',
    'section_name': 'Uçak Salonu',
    'start_hour': 22,
    'starts_at': '2026-12-05T19:00:00Z',
    'ends_at': '2026-12-05T22:00:00Z',
    'starts_at_local': '2026-12-05T22:00:00',
    'ends_at_local': '2026-12-06T01:00:00',
    'cleaning_ends_at_local': '2026-12-06T02:00:00',
    'section_price_kurus': 190000,
  };

  @override
  Future<List<VenueSummary>> listIzmitVenues(
    VenueCatalogFilter filter, {
    VenueCatalogSort sort = VenueCatalogSort.recommended,
    Set<VenueSearchService> wantedServices = const {},
  }) async {
    peopleFilters.add(filter.peopleCount);
    return [
      if (filter.eventTime == null)
        _venue
      else
        VenueSummary(
          id: _venue.id,
          name: _venue.name,
          description: _venue.description,
          sectionId: 'section-a',
          sectionName: 'Uçak Salonu',
          startHour: 23,
          sectionPriceKurus: 170000,
        ),
    ];
  }

  @override
  Future<VenueDetail?> getVenueDetail(String venueId) async {
    detailIds.add(venueId);
    if (failFirstDetail && detailIds.length == 1) {
      throw StateError('Synthetic network error');
    }

    return VenueDetail.fromJson({
      'venue_id': venueId,
      'name': _venue.name,
      'description': _venue.description,
      'sections': [
        {
          'section_id': 'section-a',
          'name': 'Uçak Salonu',
          'min_people': 10,
          'max_people': 35,
        },
        {'section_id': 'section-b', 'name': 'Oyun Alanı', 'max_people': 28},
      ],
    });
  }

  @override
  Future<VenueReviewsPage> listVenueReviews(
    String venueId, {
    int offset = 0,
  }) async {
    reviewRequests.add((venueId, offset));
    if (!withReviews) {
      return const VenueReviewsPage(
        items: [],
        reviewCount: 0,
        ratingAverage: null,
        hasMore: false,
      );
    }
    return VenueReviewsPage(
      items: [
        offset == 0
            ? VenueReview(
                id: 'review-a',
                authorDisplayName: 'Deneme K.',
                rating: 4,
                comment: 'Deneme yorumu',
                createdAt: DateTime.utc(2026, 12, 12),
              )
            : VenueReview(
                id: 'review-b',
                authorDisplayName: 'Konuk B.',
                rating: 5,
                createdAt: DateTime.utc(2026, 12, 11),
              ),
      ],
      reviewCount: 2,
      ratingAverage: 4.5,
      hasMore: offset == 0,
    );
  }

  @override
  Future<List<VenueCandidate>> getVenueCandidates(
    String venueId,
    VenueCatalogFilter filter, {
    Set<VenueSearchService> wantedServices = const {},
  }) async {
    candidateRequests.add((venueId: venueId, filter: filter));
    return [VenueCandidate.fromJson(_candidate)];
  }

  @override
  Future<VenueSelectionPreview> previewReservationSelection(
    String venueId,
    VenueCandidate candidate,
    int peopleCount,
    VenueBudget? budget,
    VenueServiceSelection services,
  ) async {
    selectionRequests.add((
      venueId: venueId,
      sectionId: candidate.sectionId,
      startsAt: candidate.startsAt,
      endsAt: candidate.endsAt,
      peopleCount: peopleCount,
      budget: budget,
      mealPackageId: services.mealPackageId,
      extraServiceIds: services.extraServiceIds,
    ));
    if (selectionUnavailable) throw VenueSelectionProblem.unavailable;

    final upper = budget?.maxKurus;
    final hasMeal = services.mealPackageId == 'meal-a';
    final extras = [
      {
        'id': 'decoration',
        'name': 'Süsleme',
        'description': 'Masa süslemesi.',
        'price_kurus': 60000,
      },
      if (!candidate.missingServices.contains(VenueSearchService.photography))
        {
          'id': 'photo',
          'name': 'Fotoğraf',
          'description': 'Etkinlik çekimi.',
          'price_kurus': 100000,
        },
    ];
    final total =
        sectionPriceKurus +
        (hasMeal ? 200000 : 0) +
        (services.extraServiceIds.contains('decoration') ? 60000 : 0) +
        (services.extraServiceIds.contains('photo') ? 100000 : 0);
    return VenueSelectionPreview.fromJson({
      ..._candidate,
      'section_price_kurus': sectionPriceKurus,
      'people_count': peopleCount,
      'budget_comparison': upper == null
          ? 'NO_BUDGET'
          : total > upper
          ? 'ABOVE_MAX'
          : 'WITHIN',
      'budget_difference_kurus': upper != null && total > upper
          ? total - upper
          : null,
      'total_kurus': total,
      'extra_services': extras,
      'meal_unit_price_kurus': hasMeal ? 10000 : null,
      'meal_price_kurus': hasMeal ? 200000 : null,
      'meal_packages': [
        {
          'id': 'meal-a',
          'name': 'Doğum Günü Menüsü',
          'description': 'Mini sandviç, meyve ve içecek.',
          'unit_price_kurus': 10000,
        },
      ],
    });
  }
}

class _BookingSession extends ChangeNotifier implements AuthSessionController {
  String? _uid;

  @override
  String? get signedInUserId => _uid;

  @override
  SessionStatus get status =>
      _uid == null ? SessionStatus.signedOut : SessionStatus.signedIn;

  @override
  bool get canStartGoogleSignIn => _uid == null;

  @override
  bool get canCancelGoogleSignIn => false;

  @override
  bool get canSignOut => false;

  @override
  String? get googleMessage => null;

  @override
  ProfileName? get suggestedProfileName => null;

  @override
  Future<void> startGoogleSignIn() async => switchTo('account-a');

  void switchTo(String uid) {
    _uid = uid;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BookingProfile extends Fake implements ProfileRepository {
  final reads = <String>[];
  ProfileName _name = (firstName: null, lastName: null);

  @override
  Future<ProfileName> load(String accountId) async {
    reads.add(accountId);
    return _name;
  }

  @override
  Future<ProfileName> save(
    String accountId,
    String firstName,
    String lastName,
  ) async {
    expect(accountId, 'account-a');
    return _name = (firstName: firstName, lastName: lastName);
  }
}

class _BookingPhone implements PhoneVerificationGateway {
  String? _verifiedPhone;

  @override
  Future<PhoneAccount> readAccount(String accountId) async {
    expect(accountId, 'account-a');
    return (accountId: accountId, verifiedPhone: _verifiedPhone);
  }

  @override
  Future<void> requestCode(
    String accountId,
    String phone, {
    required bool resend,
  }) async {
    expect(accountId, 'account-a');
    expect(phone, '+12025550123');
    expect(resend, isFalse);
  }

  @override
  Future<void> verifyCode(String accountId, String phone, String code) async {
    expect(accountId, 'account-a');
    expect(phone, '+12025550123');
    if (code != '123456') throw PhoneVerificationProblem.invalidCode;
    _verifiedPhone = phone;
  }
}
