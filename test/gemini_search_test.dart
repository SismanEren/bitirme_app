import 'dart:async';

import 'package:bitirme_app/features/venues/data/gemini_search.dart';
import 'package:bitirme_app/features/venues/data/venue_catalog_repository.dart';
import 'package:bitirme_app/features/venues/data/local_search_draft.dart'
    show UnfilteredRequest;
import 'package:bitirme_app/features/venues/venue_ai_search_probe_dialog.dart';
import 'package:bitirme_app/features/venues/venue_catalog_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pilot day, minute and legacy limits have safe separate feedback', () {
    expect(
      SearchIssue.limit({
        'remainingToday': 0,
        'scope': 'day',
        'retryAfterSeconds': 300,
      }).message,
      contains('00.00'),
    );
    expect(
      SearchIssue.limit({
        'remainingToday': 12,
        'scope': 'minute',
        'retryAfterSeconds': 9,
      }).message,
      contains('9 saniye'),
    );
    expect(SearchIssue.limit(null).quota, isNull);
    expect(
      SearchIssue.limit({
        'remainingToday': 3,
        'scope': 'minute',
        'retryAfterSeconds': 99999,
      }).quota,
      isNull,
    );
  });
  test('request id and draft must belong to this submission', () {
    final id = newExtractionId();
    expect(
      id,
      matches(
        RegExp(
          '^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\$',
        ),
      ),
    );
    final data = {
      'extractionRequestId': id,
      'formVersion': 1,
      'timeZone': 'Europe/Istanbul',
      'schemaVersion': 'ai-extraction-v1',
      'validation': {
        'notes': ['budget'],
      },
      'draft': {
        'date': '2026-12-19',
        'peopleCount': 12,
        'durationHours': 2,
        'startHour': 14,
        'maxBudgetKurus': null,
        'minBudgetKurus': null,
        'outsideIzmit': false,
        'timeNeedsReview': false,
        'wantedServices': ['food'],
      },
    };
    expect(readGeminiDraft(data, id, 1).peopleCount, 12);
    final flagged = {
      ...data,
      'validation': {
        'notes': ['extra', 'budget'],
      },
    };
    final reviewed = readGeminiDraft(
      flagged,
      id,
      1,
      input: 'Pasta ve ses sistemi olan bir yer arıyorum.',
    );
    expect(reviewed.unfilteredRequests, {
      UnfilteredRequest.cake,
      UnfilteredRequest.sound,
    });
    expect(reviewed.budgetNeedsReview, isTrue);
    expect(reviewed.notes, hasLength(1));
    expect(reviewed.wantedServices, {VenueSearchService.food});
    expect(
      readGeminiDraft(flagged, id, 1, input: 'Vale olsun.').unfilteredRequests,
      {UnfilteredRequest.other},
    );
    expect(
      readGeminiDraft(data, id, 1, input: 'Pasta olsun.').unfilteredRequests,
      {UnfilteredRequest.cake},
    );
    expect(() => readGeminiDraft(data, id, 2), throwsFormatException);
    expect(
      () => readGeminiDraft(data, newExtractionId(), 1),
      throwsFormatException,
    );
  });

  testWidgets(
    'outage demo keeps the edited plan and prepares it locally without sending',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var sent = 0;
      final searches = <VenueCatalogFilter>[];
      await tester.pumpWidget(
        MaterialApp(
          home: VenueCatalogScreen(
            enableAiSearchProbe: true,
            loadVenues:
                (filter, {required sort, required wantedServices}) async {
                  searches.add(filter);
                  return const [];
                },
            extract: (_, _) async {
              sent++;
              return const VenueSearchDraft(peopleCount: 99);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.byType(SmartSearchEntry).hitTestable());
      final field = find.byKey(const ValueKey('search-description'));
      final simulate = find.text('Göndermeden kesintiyi dene');
      expect(simulate, findsNothing);
      await tap(find.text('Gemini').first);
      await tap(find.text('Ek istekler'));
      final edited = tester
          .widget<TextField>(field)
          .controller!
          .text
          .replaceFirst('16 kişilik', '18 kişilik');
      await tester.enterText(field, edited);
      await tester.pumpAndSettle();
      expect(simulate, findsOneWidget);
      await tap(simulate);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.widget<TextField>(field).controller!.text, edited);
      await tap(find.text('Cihazda devam et'));
      expect(tester.widget<TextField>(field).controller!.text, edited);
      expect(simulate, findsNothing);
      expect(find.text('Cihazda devam et'), findsNothing);
      expect(find.text('Gemini ile hazırla'), findsNothing);
      await tap(find.text('Taslağı hazırla'));
      expect(find.text('18 kişi'), findsOneWidget);
      await tap(find.text('Aktarımı incele'));
      expect(find.text('Pasta'), findsOneWidget);
      expect(find.text('Ses sistemi'), findsOneWidget);
      await tap(find.text('Yalnızca filtreleri aktar'));
      expect(searches, hasLength(1));
      expect(sent, 0);
      await tap(find.byType(SmartSearchEntry).hitTestable());
      expect(tester.widget<TextField>(field).controller!.text, edited);
    },
  );

  for (final mode in ['ok', 'error', 'slow']) {
    testWidgets('Gemini confirmation and editable text: $mode', (tester) async {
      var calls = 0;
      final lateAnswer = Completer<VenueSearchDraft>();
      const plan = 'Yarın on iki kişilik bir doğum günü';
      const draft = VenueSearchDraft(peopleCount: 12);
      await tester.pumpWidget(
        MaterialApp(
          home: VenueCatalogScreen(
            enableAiSearchProbe: true,
            loadVenues: (
              filter, {
              required sort,
              required wantedServices,
            }) async => [],
            extract: (text, version) async {
              calls++;
              expect(text, plan);
              if (mode == 'error') throw const SearchIssue('Deneme sınırı');
              if (mode == 'slow') return lateAnswer.future;
              return draft;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.byType(SmartSearchEntry).hitTestable());
      final field = find.byKey(const ValueKey('search-description'));
      await tester.enterText(field, plan);
      await tester.pumpAndSettle();
      await tap(find.text('Gemini').first);
      await tester.tap(find.text('Gemini ile hazırla'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tap(find.text('Vazgeç'));
      expect(calls, 0);
      await tester.tap(find.text('Gemini ile hazırla'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('18 yaşını doldurdum, gönder'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(calls, 1);
      if (mode == 'slow') {
        await tester.pump(const Duration(seconds: 6));
        await tap(find.text('Beklemeden cihazda devam et'));
        lateAnswer.complete(draft);
      }
      await tester.pumpAndSettle();
      if (mode == 'ok') {
        expect(find.text('12 kişi'), findsOneWidget);
        await tap(find.text('Filtrelere aktar'));
        await tap(find.byType(SmartSearchEntry).hitTestable());
      } else if (mode == 'error') {
        expect(find.text('Deneme sınırı'), findsOneWidget);
        await tap(find.text('Cihazda devam et'));
      }
      expect(tester.widget<TextField>(field).controller!.text, plan);
      expect(find.text('Taslağı hazırla'), findsOneWidget);
      expect(calls, 1);
    });
  }
  for (final skip in [false, true]) {
    testWidgets(
      'unclear evening and per-person limit require a choice (skip: $skip)',
      (tester) async {
        final searches = <VenueCatalogFilter>[];
        final selected = <Set<VenueSearchService>>[];
        await tester.pumpWidget(
          MaterialApp(
            home: VenueCatalogScreen(
              enableAiSearchProbe: true,
              loadVenues:
                  (filter, {required sort, required wantedServices}) async {
                    searches.add(filter);
                    selected.add(wantedServices.toSet());
                    return const [];
                  },
              extract: (text, version) async {
                expect(text, contains('akşam'));
                return readGeminiDraft(
                  {
                    'extractionRequestId': 'sample',
                    'formVersion': version,
                    'schemaVersion': 'ai-extraction-v1',
                    'timeZone': 'Europe/Istanbul',
                    'validation': {
                      'notes': ['time', 'budget'],
                    },
                    'draft': {
                      'date': '2027-04-10',
                      'durationHours': 3,
                      'peopleCount': 12,
                      'startHour': null,
                      'minBudgetKurus': null,
                      'maxBudgetKurus': null,
                      'timeNeedsReview': true,
                      'outsideIzmit': false,
                      'wantedServices': ['decoration'],
                    },
                  },
                  'sample',
                  version,
                );
              },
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

        await tap(find.byType(SmartSearchEntry).hitTestable());
        await tap(find.text('Gemini').first);
        await tap(find.text('Akşam'));
        await tester.tap(find.text('Gemini ile hazırla'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.tap(find.text('18 yaşını doldurdum, gönder'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Saat esnek'), findsNothing);
        expect(find.text('3 saat'), findsOneWidget);
        await tap(find.text('Filtrelere aktar'));
        await tap(find.text('Uygula'));
        expect(searches, hasLength(1));
        expect(
          find.text('Bir başlangıç saati seç veya saati esnek bırak.'),
          findsOneWidget,
        );
        await tap(find.byType(DropdownButtonFormField<int>));
        if (!skip) {
          await tester.scrollUntilVisible(
            find.text('19:00'),
            200,
            scrollable: find.byType(Scrollable).last,
          );
        }
        await tap(find.text(skip ? 'Herhangi bir saat' : '19:00').last);
        await tap(find.text('Uygula'));
        expect(searches, hasLength(1));
        expect(
          find.text('Toplam bütçe gir veya sınırı kaldır.'),
          findsOneWidget,
        );
        if (skip) {
          await tap(find.text('Bütçe sınırı koyma'));
        } else {
          final field = find.widgetWithText(TextFormField, 'Üst bütçe (TL)');
          await tester.ensureVisible(field);
          await tester.enterText(field, '6000');
          await tester.pumpAndSettle();
        }
        await tap(find.text('Uygula'));
        expect(searches, hasLength(2));
        expect(searches.last.eventTime, (
          date: '2027-04-10',
          startHour: skip ? null : 19,
          durationHours: 3,
        ));
        expect(
          searches.last.budget,
          skip ? null : (minKurus: null, maxKurus: 600000),
        );
        expect(searches.last.peopleCount, 12);
        expect(selected.last, {VenueSearchService.decoration});
      },
    );
  }
}
