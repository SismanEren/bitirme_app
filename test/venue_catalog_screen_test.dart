import 'dart:async';

import 'package:bitirme_app/features/venues/data/local_search_draft.dart';
import 'package:bitirme_app/features/venues/data/venue_catalog_repository.dart';
import 'package:bitirme_app/features/venues/smart_search_screen.dart';
import 'package:bitirme_app/features/venues/venue_catalog_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

const _venue = VenueSummary(
  id: 'fictional-venue',
  name: 'Akasya Avlu',
  description: 'Açık avlulu bir doğum günü mekânı.',
);

Future<void> _openFilters(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('venue-filters')));
  await tester.pumpAndSettle();
}

Future<void> _prepare(WidgetTester tester, String example) async {
  final chip = find.text(example);
  await tester.ensureVisible(chip);
  await tester.pumpAndSettle();
  await tester.tap(chip);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Taslağı hazırla'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'sorting keeps matches ahead of cheaper alternatives and preserves filters',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final calls =
          <(VenueCatalogFilter, VenueCatalogSort, Set<VenueSearchService>)>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('tr'),
          supportedLocales: const [Locale('tr')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: VenueCatalogScreen(
            loadVenues:
                (filter, {required sort, required wantedServices}) async {
                  calls.add((filter, sort, wantedServices));
                  if (filter.eventTime == null) return [_venue];
                  return const [
                    VenueSummary(
                      id: 'full',
                      name: 'Kâğıt Uçak Salonu',
                      description: '',
                      previewTotalKurus: 300000,
                    ),
                    VenueSummary(
                      id: 'partial',
                      name: 'Bulut Köşkü',
                      description: '',
                      previewTotalKurus: 150000,
                      missingServices: [VenueSearchService.photography],
                    ),
                  ];
                },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('smart-search')));
      await tester.pumpAndSettle();
      await _prepare(tester, 'Kutlama');
      await tester.tap(find.text('Filtrelere aktar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Uygula').hitTestable());
      await tester.pumpAndSettle();
      expect(calls, hasLength(2));

      Future<void> openSort() async {
        await tester.tap(find.byTooltip('Sırala'));
        await tester.pumpAndSettle();
      }

      await openSort();
      await tester.tap(find.byTooltip('Sıralamayı kapat'));
      await tester.pumpAndSettle();
      expect(calls, hasLength(2));
      await openSort();
      await tester.tap(find.text('Fiyat artan').hitTestable());
      await tester.pumpAndSettle();
      expect(calls, hasLength(3));
      expect(calls.last.$1, calls[1].$1);
      expect(calls.last.$2, VenueCatalogSort.priceAscending);
      expect(calls.last.$3, {
        VenueSearchService.decoration,
        VenueSearchService.photography,
      });
      expect(find.textContaining('Fiyatlar her grupta'), findsOneWidget);
      expect(find.text('Tam eşleşmeler'), findsOneWidget);
      await openSort();
      await tester.tap(find.text('Fiyat artan').hitTestable().last);
      await tester.pumpAndSettle();
      expect(calls, hasLength(3));
      expect(find.byTooltip('Sıralamayı kapat'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Bulut Köşkü'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester.getTopLeft(find.text('Kâğıt Uçak Salonu')).dy,
        lessThan(tester.getTopLeft(find.text('Bulut Köşkü')).dy),
      );
      await tester.ensureVisible(find.byKey(const ValueKey('venue-filters')));
      await tester.pumpAndSettle();
      await _openFilters(tester);
      await tester.tap(find.text('Temizle'));
      await tester.pumpAndSettle();
      expect(calls.last.$2, VenueCatalogSort.recommended);
      expect(calls.last.$3, isEmpty);
      expect(find.textContaining('Fiyatlar her grupta'), findsNothing);
    },
  );

  testWidgets(
    'empty and partial matches keep the plan until the user applies edits',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final searches = <VenueCatalogFilter>[];
      final services = <Set<VenueSearchService>>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('tr'),
          supportedLocales: const [Locale('tr')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: VenueCatalogScreen(
            loadVenues:
                (filter, {required sort, required wantedServices}) async {
                  searches.add(filter);
                  services.add(wantedServices);
                  if (filter.eventTime == null) return [_venue];
                  return [
                    if (filter.budget?.maxKurus == 350000) _venue,
                    if (filter.budget?.maxKurus != 10000)
                      const VenueSummary(
                        id: 'partial',
                        name: 'Bulut Köşkü',
                        description: 'Kurgusal',
                        missingServices: [VenueSearchService.photography],
                        previewTotalKurus: 150000,
                      ),
                  ];
                },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final budget = find.widgetWithText(TextFormField, 'Üst bütçe (TL)');
      Future<void> applyBudget(String value) async {
        await tester.ensureVisible(budget);
        await tester.enterText(budget, value);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Uygula').hitTestable());
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byKey(const ValueKey('smart-search')));
      await tester.pumpAndSettle();
      await _prepare(tester, 'Kutlama');
      await tester.tap(find.text('Filtrelere aktar'));
      await tester.pumpAndSettle();
      await applyBudget('100');
      expect(searches, hasLength(2));
      final edit = find.widgetWithText(OutlinedButton, 'Filtreleri düzenle');
      Future<void> editResults() async {
        expect(edit, findsOneWidget);
        await tester.ensureVisible(edit);
        await tester.pumpAndSettle();
        await tester.tap(edit.hitTestable());
        await tester.pumpAndSettle();
      }

      await editResults();
      expect(tester.widget<TextFormField>(budget).controller!.text, '100,00');
      await tester.tap(find.byTooltip('Filtreleri kapat'));
      await tester.pumpAndSettle();
      expect(searches, hasLength(2));
      await editResults();
      await applyBudget('2000');
      expect(find.textContaining('Tüm hizmetleri sunan'), findsOneWidget);
      expect(find.text('Tam eşleşmeler'), findsNothing);
      expect(find.text('Alternatifler'), findsOneWidget);
      await tester.ensureVisible(find.text('Bulut Köşkü'));
      expect(find.textContaining('Eksik hizmetler Fotoğraf'), findsOneWidget);
      await editResults();
      expect(tester.widget<TextFormField>(budget).controller!.text, '2000,00');
      await applyBudget('3500');
      expect(find.text('Tam eşleşmeler'), findsOneWidget);
      expect(find.textContaining('Tüm hizmetleri sunan'), findsNothing);
      expect(searches.map((s) => s.budget?.maxKurus), [
        null,
        10000,
        200000,
        350000,
      ]);
      for (var i = 1; i < searches.length; i++) {
        expect(searches[i].peopleCount, 20);
        expect(searches[i].eventTime, searches[1].eventTime);
        expect(services[i], {
          VenueSearchService.decoration,
          VenueSearchService.photography,
        });
      }
    },
  );

  testWidgets(
    'compact layout allows dismissing a draft without a new request',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      int calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.4)),
            child: child!,
          ),
          home: VenueCatalogScreen(
            onOpenVenue: (_, _) {},
            loadVenues:
                (filter, {required sort, required wantedServices}) async {
                  calls++;
                  return [_venue];
                },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Her planın\nbir yeri var.'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      await _openFilters(tester);
      await tester.enterText(find.byType(TextFormField), '22');
      await tester.tap(find.byTooltip('Filtreleri kapat'));
      await tester.pumpAndSettle();
      expect(calls, 1);
      await _openFilters(tester);
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField))
            .controller!
            .text,
        isEmpty,
      );
      await tester.tap(find.text('Tarih ve saat'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 245);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(find.text('Uygula').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('AI example transfers a draft and waits for a separate search', (
    tester,
  ) async {
    final searches = <VenueCatalogFilter>[];
    final services = <Set<VenueSearchService>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: VenueCatalogScreen(
          loadVenues: (filter, {required sort, required wantedServices}) async {
            searches.add(filter);
            services.add(wantedServices);
            return const [];
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _openFilters(tester);
    await tester.tap(find.byType(SmartSearchEntry).hitTestable());
    await tester.pumpAndSettle();
    await _prepare(tester, 'İzmit dışı');
    final transfer = find.widgetWithText(FilledButton, 'Filtrelere aktar');
    expect(tester.widget<FilledButton>(transfer).onPressed, isNull);
    expect(searches, hasLength(1));

    await tester.tap(find.text('Metni düzenle'));
    await tester.pumpAndSettle();
    await _prepare(tester, 'Kutlama');
    await tester.tap(transfer);
    await tester.pumpAndSettle();
    expect(searches, hasLength(1));

    final people = find.widgetWithText(TextFormField, 'Kişi sayısı');
    expect(tester.widget<TextFormField>(people).controller!.text, '20');
    await tester.enterText(people, '22');
    final apply = find.text('Uygula').hitTestable();
    expect(apply, findsOneWidget);
    await tester.tap(apply);
    await tester.pumpAndSettle();

    expect(searches, hasLength(2));
    expect(searches.last.peopleCount, 22);
    expect(searches.last.eventTime, (
      date: parseLocalSearch(
        'cumartesi',
        now: DateTime.now(),
      ).date!.toIso8601String().split('T').first,
      startHour: 14,
      durationHours: 2,
    ));
    expect(searches.last.budget, (minKurus: null, maxKurus: 350000));
    expect(services.last, {
      VenueSearchService.decoration,
      VenueSearchService.photography,
    });
  });

  testWidgets(
    'overnight plan keeps its start date and updates the end when edited',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final searches = <VenueCatalogFilter>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('tr'),
          supportedLocales: const [Locale('tr')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: VenueCatalogScreen(
            loadVenues:
                (filter, {required sort, required wantedServices}) async {
                  searches.add(filter);
                  return const [];
                },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _openFilters(tester);
      await tester.tap(find.byType(SmartSearchEntry).hitTestable());
      await tester.pumpAndSettle();
      await _prepare(tester, 'Gece');
      expect(find.text('22:00 · 4 saat'), findsOneWidget);
      expect(
        find.textContaining(RegExp('Bitiş.*Pazar.*02:00')),
        findsOneWidget,
      );
      await tester.tap(find.text('Filtrelere aktar'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(RegExp('Bitiş.*Pazar.*02:00')),
        findsOneWidget,
      );
      final duration = find.widgetWithText(
        TextFormField,
        'Etkinlik süresi (saat)',
      );
      await tester.ensureVisible(duration);
      await tester.enterText(duration, '2');
      await tester.pumpAndSettle();
      expect(
        find.textContaining(RegExp('Bitiş.*Pazar.*00:00')),
        findsOneWidget,
      );
      expect(find.textContaining('24:00'), findsNothing);
      await tester.enterText(duration, '1');
      await tester.pumpAndSettle();
      expect(find.textContaining('Bitiş'), findsNothing);
      await tester.enterText(duration, '4');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(searches, hasLength(2));
      expect(searches.last.eventTime, (
        date: parseLocalSearch(
          'Cumartesi',
          now: DateTime.now(),
        ).date!.toIso8601String().split('T').first,
        startHour: 22,
        durationHours: 4,
      ));
      expect(searches.last.peopleCount, 12);
    },
  );

  testWidgets(
    'unsupported requests require a deliberate transfer and do not become filters',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final searches = <VenueCatalogFilter>[];
      final services = <Set<VenueSearchService>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: VenueCatalogScreen(
            loadVenues:
                (filter, {required sort, required wantedServices}) async {
                  searches.add(filter);
                  services.add(wantedServices.toSet());
                  return const [];
                },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _openFilters(tester);
      await tester.tap(find.byType(SmartSearchEntry).hitTestable());
      await tester.pumpAndSettle();
      await _prepare(tester, 'Ek istekler');
      Future<void> tapLabel(String label) async {
        final button = find.text(label);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      await tapLabel('Aktarımı incele');
      expect(find.text('Pasta'), findsOneWidget);
      expect(find.text('Ses sistemi'), findsOneWidget);
      await tapLabel('Taslağa dön');
      expect(find.text('Arama taslağın'), findsOneWidget);
      expect(searches, hasLength(1));
      await tapLabel('Aktarımı incele');
      await tapLabel('Yalnızca filtreleri aktar');
      expect(searches, hasLength(1));
      await tapLabel('Uygula');
      expect(searches, hasLength(2));
      expect(searches.last.peopleCount, 16);
      expect(searches.last.eventTime?.startHour, 14);
      expect(searches.last.eventTime?.durationHours, 2);
      expect(services.last, {VenueSearchService.decoration});
      expect(searches.last.budget, isNull);
    },
  );

  testWidgets('AI example leaves unspecified people count for manual entry', (
    tester,
  ) async {
    final searches = <VenueCatalogFilter>[];
    await tester.pumpWidget(
      MaterialApp(
        home: VenueCatalogScreen(
          loadVenues: (filter, {required sort, required wantedServices}) async {
            searches.add(filter);
            return const [];
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openFilters(tester);
    await tester.tap(find.byType(SmartSearchEntry).hitTestable());
    await tester.pumpAndSettle();
    await _prepare(tester, 'Toplantı');
    expect(find.text('Kişi sayısını filtrelerde ekle'), findsOneWidget);
    await tester.tap(find.text('Filtrelere aktar'));
    await tester.pumpAndSettle();
    final people = find.widgetWithText(TextFormField, 'Kişi sayısı');
    expect(tester.widget<TextFormField>(people).controller!.text, isEmpty);
    final apply = find.text('Uygula').hitTestable();
    expect(apply, findsOneWidget);
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(searches, hasLength(1));
  });

  testWidgets(
    'smart search is available by default, cancellable and usable with large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final requests = <VenueCatalogFilter>[];
      Widget catalog() => MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(1.4),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: VenueCatalogScreen(
          loadVenues: (filter, {required sort, required wantedServices}) async {
            requests.add(filter);
            return [_venue];
          },
        ),
      );
      await tester.pumpWidget(catalog());
      await tester.pumpAndSettle();
      final entry = find.byKey(const ValueKey('smart-search'));
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.text('Cihazda'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(TextFormField), findsNothing);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      await _prepare(tester, 'Kutlama');
      await tester.tap(find.text('Filtrelere aktar'));
      await tester.pumpAndSettle();
      expect(find.text('Uygula').hitTestable(), findsOneWidget);
      expect(requests, hasLength(1));
      await tester.tap(find.byTooltip('Filtreleri kapat'));
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));
    },
  );

  testWidgets(
    'switching example removes old budget and services before applying',
    (tester) async {
      final requests = <VenueCatalogFilter>[];
      final services = <Set<VenueSearchService>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: VenueCatalogScreen(
            loadVenues:
                (filter, {required sort, required wantedServices}) async {
                  requests.add(filter);
                  services.add(wantedServices);
                  return [];
                },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('smart-search')));
      await tester.pumpAndSettle();
      await _prepare(tester, 'Kutlama');
      await tester.tap(find.text('Filtrelere aktar'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SmartSearchEntry).hitTestable());
      await tester.pumpAndSettle();
      await _prepare(tester, 'Toplantı');
      await tester.tap(find.text('Filtrelere aktar'));
      await tester.pumpAndSettle();
      final people = find.widgetWithText(TextFormField, 'Kişi sayısı');
      expect(tester.widget<TextFormField>(people).controller!.text, isEmpty);
      await tester.enterText(people, '12');
      await tester.tap(find.text('Uygula'));
      await tester.pumpAndSettle();
      expect(requests, hasLength(2));
      expect(requests.last.peopleCount, 12);
      expect(requests.last.eventTime?.startHour, isNull);
      expect(requests.last.budget, isNull);
      expect(services.last, {VenueSearchService.food});
    },
  );

  testWidgets('free text stays editable until an explicit filter submission', (
    tester,
  ) async {
    final requests = <VenueCatalogFilter>[];
    await tester.pumpWidget(
      MaterialApp(
        home: VenueCatalogScreen(
          loadVenues: (filter, {required sort, required wantedServices}) async {
            requests.add(filter);
            return [];
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('smart-search')));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('search-description'));
    const text = 'Yarın 32 kişilik bir etkinlik, 13:00-16:00, 5400 TL';
    await tester.enterText(field, text);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Taslağı hazırla'));
    await tester.pump();
    expect(find.text('Hazırlanıyor…'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('32 kişi'), findsOneWidget);
    await tester.tap(find.text('Metni düzenle'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, text);
    await tester.enterText(field, text.replaceFirst('32', '18'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Taslağı hazırla'));
    await tester.pumpAndSettle();
    expect(find.text('18 kişi'), findsOneWidget);
    await tester.tap(find.text('Filtrelere aktar'));
    await tester.pumpAndSettle();
    expect(requests, hasLength(1));
    await tester.tap(find.text('Uygula'));
    await tester.pumpAndSettle();
    expect(requests.last.peopleCount, 18);
    expect(requests.last.eventTime?.durationHours, 3);
    expect(requests.last.budget?.maxKurus, 540000);
  });

  testWidgets(
    'both entry points restore only the last explicitly transferred text',
    (tester) async {
      int calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: VenueCatalogScreen(
            loadVenues:
                (filter, {required sort, required wantedServices}) async {
                  calls++;
                  return [_venue];
                },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('search-description'));
      String value() => tester.widget<TextField>(field).controller!.text;
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<void> open() => tap(find.byType(SmartSearchEntry).hitTestable());
      Future<void> prepare(String text) async {
        await tester.enterText(field, text);
        await tester.pumpAndSettle();
        await tap(find.text('Taslağı hazırla'));
      }

      const first = 'Cumartesi 20 kişilik kutlama\n14.00–16.00, süsleme olsun.';
      const second = 'Yarın 12 kişi için iki saatlik toplantı';
      await open();
      expect(value(), isEmpty);
      await prepare(first);
      await tap(find.text('Filtrelere aktar'));
      await open();
      expect(value(), first);
      await prepare('Yarın 10 kişi için üç saat');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await open();
      expect(value(), first);
      await prepare(second);
      await tap(find.text('Filtrelere aktar'));
      expect(calls, 1);
      await tap(find.text('Uygula'));
      await open();
      expect(value(), second);
      expect(calls, 2);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _openFilters(tester);
      await tap(find.text('Temizle'));
      await open();
      expect(value(), isEmpty);
    },
  );

  testWidgets('shows loaded venues without an account panel', (tester) async {
    final response = Completer<List<VenueSummary>>();
    await tester.pumpWidget(
      MaterialApp(
        home: VenueCatalogScreen(
          loadVenues: (_, {required sort, required wantedServices}) =>
              response.future,
        ),
      ),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    response.complete([_venue]);
    await tester.pumpAndSettle();

    expect(find.text(_venue.name), findsOneWidget);
    expect(find.text(_venue.description), findsOneWidget);
  });

  testWidgets('retries a failed load and shows an empty response', (
    tester,
  ) async {
    final requests = <int?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: VenueCatalogScreen(
          loadVenues: (filter, {required sort, required wantedServices}) async {
            requests.add(filter.peopleCount);
            if (requests.length == 2) {
              throw StateError('Synthetic response failure.');
            }
            return const [];
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('İzmit’te listelenecek mekân yok.'), findsOneWidget);

    await _openFilters(tester);
    await tester.enterText(find.byType(TextFormField), '60');
    await tester.tap(find.text('Uygula'));
    await tester.pumpAndSettle();
    expect(find.text('Mekânlar yüklenemedi.'), findsOneWidget);

    await tester.tap(find.text('Tekrar dene'));
    await tester.pumpAndSettle();
    expect(requests, [null, 60, 60]);
    expect(
      find.text('Bu kişi sayısına uygun mekân bulunamadı.'),
      findsOneWidget,
    );
  });

  testWidgets('validates capacity and clears the applied filter', (
    tester,
  ) async {
    final requests = <int?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: VenueCatalogScreen(
          loadVenues: (filter, {required sort, required wantedServices}) async {
            requests.add(filter.peopleCount);
            return filter.peopleCount == null ? [_venue] : [];
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _openFilters(tester);
    await tester.enterText(find.byType(TextFormField), '0');
    await tester.tap(find.text('Uygula'));
    await tester.pumpAndSettle();
    expect(requests, [null]);
    expect(
      find.text('1 ile 2.147.483.647 arasında bir tam sayı gir.'),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextFormField), '121');
    await tester.tap(find.text('Uygula'));
    await tester.pumpAndSettle();
    expect(requests, [null, 121]);
    expect(find.text('121 kişi için sonuçlar'), findsOneWidget);
    expect(find.text(_venue.name), findsNothing);

    await _openFilters(tester);
    await tester.tap(find.text('Temizle'));
    await tester.pumpAndSettle();
    expect(requests, [null, 121, null]);
    expect(find.text(_venue.name), findsOneWidget);
  });

  testWidgets('discards a response from an older capacity filter', (
    tester,
  ) async {
    final first = Completer<List<VenueSummary>>();
    final latest = Completer<List<VenueSummary>>();
    await tester.pumpWidget(
      MaterialApp(
        home: VenueCatalogScreen(
          loadVenues:
              (filter, {required sort, required wantedServices}) async =>
                  switch (filter.peopleCount) {
                    20 => first.future,
                    60 => latest.future,
                    _ => [_venue],
                  },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _openFilters(tester);
    await tester.enterText(find.byType(TextFormField), '20');
    await tester.tap(find.text('Uygula'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('venue-filters')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextFormField), '60');
    await tester.tap(find.text('Uygula'));
    await tester.pump();

    latest.complete(const []);
    await tester.pumpAndSettle();
    first.complete([_venue]);
    await tester.pumpAndSettle();

    expect(find.text('60 kişi için sonuçlar'), findsOneWidget);
    expect(
      find.text('Bu kişi sayısına uygun mekân bulunamadı.'),
      findsOneWidget,
    );
    expect(find.text(_venue.name), findsNothing);
  });

  testWidgets('keeps applied capacity while changing the sort', (tester) async {
    final requests = <(int?, VenueCatalogSort)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: VenueCatalogScreen(
          loadVenues: (filter, {required sort, required wantedServices}) async {
            requests.add((filter.peopleCount, sort));
            return [
              VenueSummary(
                id: 'reviewed-venue',
                name: 'Deneme Salonu',
                description: 'Kurgusal açıklama',
                reviewCount: requests.length == 4 ? 0 : 2,
                ratingAverage: requests.length == 4 ? null : 4.5,
              ),
            ];
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openFilters(tester);
    await tester.enterText(find.byType(TextFormField), '20');
    await tester.tap(find.text('Uygula'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Sırala'));
    await tester.pumpAndSettle();
    expect(find.text('Fiyat artan (tarih gerekli)'), findsOneWidget);
    await tester.tap(find.text('Fiyat artan (tarih gerekli)'));
    await tester.pumpAndSettle();
    expect(requests, hasLength(2));
    expect(find.byTooltip('Sıralamayı kapat'), findsOneWidget);
    await tester.tap(find.text('Puan ortalaması').last);
    await tester.pumpAndSettle();
    expect(requests, [
      (null, VenueCatalogSort.recommended),
      (20, VenueCatalogSort.recommended),
      (20, VenueCatalogSort.rating),
    ]);
    expect(find.text('20 kişi için sonuçlar'), findsOneWidget);
    expect(find.text('4,5/5 · 2 değerlendirme'), findsOneWidget);

    await tester.tap(find.byTooltip('Mekân listesini yenile'));
    await tester.pumpAndSettle();
    expect(requests.last, (20, VenueCatalogSort.rating));
    expect(find.text('4,5/5 · 2 değerlendirme'), findsNothing);
    expect(find.text('Henüz değerlendirme yok.'), findsOneWidget);
  });

  testWidgets('validates the schedule and budget and shows Turkish prices', (
    tester,
  ) async {
    final requests = <VenueCatalogFilter>[];

    Future<void> reveal(Finder target) async {
      await Scrollable.ensureVisible(tester.element(target), alignment: 0.35);
      await tester.pumpAndSettle();
    }

    Future<void> applyFilter() async {
      final button = find.text('Uygula');
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('tr'),
        supportedLocales: const [Locale('tr')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: VenueCatalogScreen(
          loadVenues: (filter, {required sort, required wantedServices}) async {
            requests.add(filter);
            if (wantedServices.isNotEmpty) {
              expect(wantedServices, {
                VenueSearchService.decoration,
                VenueSearchService.photography,
              });
              return [
                const VenueSummary(
                  id: 'full-match',
                  name: 'Tam Eşleşme Salonu',
                  description: 'Kurgusal mekân',
                  previewTotalKurus: 240000,
                ),
                const VenueSummary(
                  id: 'partial-match',
                  name: 'Alternatif Salon',
                  description: 'Kurgusal mekân',
                  previewTotalKurus: 180000,
                  missingServices: [VenueSearchService.photography],
                ),
              ];
            }
            if (filter.eventTime != null) {
              if (requests.length == 2) throw const VenueStartTimeInPast();
              return [
                VenueSummary.fromJson({
                  'venue_id': _venue.id,
                  'name': _venue.name,
                  'description': _venue.description,
                  'section_name': 'Uçak Salonu',
                  'start_hour': filter.eventTime?.startHour ?? 23,
                  'section_price_kurus': 240001,
                }),
              ];
            }
            return const [];
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openFilters(tester);
    await tester.tap(find.text('Tarih ve saat'));
    await tester.pumpAndSettle();

    await applyFilter();
    expect(requests, hasLength(1));
    expect(find.text('Etkinlik tarihini seç.'), findsOneWidget);

    final datePicker = find.text('Tarih seç');
    await reveal(datePicker);
    await tester.tap(datePicker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tamam'));
    await tester.pumpAndSettle();

    await reveal(find.byType(DropdownButtonFormField<int>));
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('00:00').last);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).first, '20');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Etkinlik süresi (saat)'),
      '3',
    );
    await applyFilter();

    expect(requests, hasLength(2));
    expect(requests.last.peopleCount, 20);
    expect(
      requests.last.eventTime?.date,
      matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')),
    );
    expect(requests.last.eventTime?.startHour, 0);
    expect(requests.last.eventTime?.durationHours, 3);
    expect(find.text('Etkinlik başlangıcı gelecekte olmalı.'), findsOneWidget);

    await _openFilters(tester);
    await applyFilter();

    expect(find.textContaining('Uçak Salonu'), findsOneWidget);
    expect(find.textContaining('2.400,01 TL'), findsOneWidget);
    expect(requests.last.budget, isNull);

    await _openFilters(tester);
    final minBudget = find.widgetWithText(TextFormField, 'Alt bütçe (TL)');
    final maxBudget = find.widgetWithText(TextFormField, 'Üst bütçe (TL)');
    await tester.ensureVisible(minBudget);
    await tester.enterText(minBudget, '0');
    await tester.ensureVisible(maxBudget);
    await tester.enterText(maxBudget, '2.400,01');
    await applyFilter();
    expect(requests.last.budget, (minKurus: 0, maxKurus: 240001));

    await _openFilters(tester);
    await tester.ensureVisible(minBudget);
    await tester.enterText(minBudget, '2400.02');
    await applyFilter();
    expect(requests, hasLength(4));
    expect(find.text('Üst bütçe, alt bütçeden küçük olamaz.'), findsOneWidget);

    await tester.ensureVisible(minBudget);
    await tester.enterText(minBudget, '-1');
    await applyFilter();
    expect(requests, hasLength(4));
    expect(find.textContaining('Geçerli bir TL tutarı gir'), findsOneWidget);

    await tester.enterText(minBudget, '');
    final hours = find.byType(DropdownButtonFormField<int>);
    await tester.pumpAndSettle();
    await reveal(hours);
    await tester.pumpAndSettle();
    await tester.tap(hours);
    await tester.pumpAndSettle();
    final menu = find.byType(Scrollable).last;
    await tester.drag(menu, const Offset(0, 144));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Herhangi bir saat').hitTestable().last);
    await applyFilter();

    expect(requests, hasLength(5));
    expect(requests.last.eventTime?.startHour, isNull);
    expect(requests.last.eventTime?.durationHours, 3);
    expect(requests.last.budget, (minKurus: null, maxKurus: 240001));
    expect(find.textContaining('Başlangıç 23:00'), findsOneWidget);

    await _openFilters(tester);
    expect(tester.widget<TextFormField>(maxBudget).controller!.text, '2400,01');
    expect(
      tester
          .widget<TextFormField>(
            find.widgetWithText(TextFormField, 'Kişi sayısı'),
          )
          .controller!
          .text,
      '20',
    );
    final decoration = find.widgetWithText(FilterChip, 'Süsleme');
    final photography = find.widgetWithText(FilterChip, 'Fotoğraf');
    await reveal(decoration);
    await tester.tap(decoration);
    await tester.tap(photography);
    await applyFilter();
    expect(requests.last.eventTime?.startHour, isNull);
    expect(find.text('Tam eşleşmeler'), findsOneWidget);
    final alternatives = find.text('Alternatifler');
    await tester.scrollUntilVisible(
      alternatives,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(alternatives, findsOneWidget);
    expect(find.textContaining('Eksik hizmetler Fotoğraf'), findsOneWidget);
  });
}
