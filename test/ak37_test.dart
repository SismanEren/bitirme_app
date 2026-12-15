import 'dart:async';
import 'dart:convert';

import 'package:bitirme_app/dev/ak37_run.dart';
import 'package:bitirme_app/dev/ak37_screen.dart';
import 'package:bitirme_app/features/venues/data/venue_catalog_repository.dart';
import 'package:bitirme_app/features/venues/venue_catalog_view_model.dart';
import 'package:bitirme_app/features/venues/venue_catalog_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final venues = List.generate(
    10,
    (i) => VenueSummary(id: 'id$i', name: 'Yer $i', description: 'Test'),
  );
  final plans = speedCases(DateTime.utc(2026, 12, 15));

  test(
    '20 different conditions use future Istanbul dates including overnight',
    () {
      expect(plans.map((p) => p.label).toSet(), hasLength(20));
      expect(plans.map((p) => p.date).toSet(), {
        null,
        '2026-12-18',
        '2026-12-19',
      });
      expect(plans.any((p) => (p.hour ?? 0) + p.hours > 24), isTrue);
      expect(plans.last.filter.budget?.maxKurus, 10000);
      expect(speedCases(DateTime.utc(2026, 12, 17, 21))[1].date, '2026-12-26');
    },
  );
  test('three seconds is inclusive, failures are never timely', () {
    final p = plans.first;
    const edge = Duration(seconds: 3);
    expect(SpeedSample(p, edge, VenueCatalogStatus.ready, 0).timely, isTrue);
    expect(
      SpeedSample(
        p,
        edge + const Duration(microseconds: 1),
        VenueCatalogStatus.ready,
        2,
      ).timely,
      isFalse,
    );
    expect(
      SpeedSample(p, Duration.zero, VenueCatalogStatus.failed, null).timely,
      isFalse,
    );
    expect(
      SpeedSample(p, Duration.zero, VenueCatalogStatus.pastStart, null).timely,
      isFalse,
    );
  });

  Future<void> start(
    WidgetTester tester,
    VenueCatalogLoader load,
    Future<void> Function(DateTime, String, List<SpeedSample>) save,
  ) async {
    tester.view.physicalSize = const Size(360, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Ak37Screen(
          load: load,
          save: save,
          resultSliver: const SliverToBoxAdapter(child: Text('Katalog')),
        ),
      ),
    );
    await tester.scrollUntilVisible(find.text('Wi-Fi'), 170);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wi-Fi'));
    await tester.pumpAndSettle();
    final button = find.text('20 aramayı başlat');
    await tester.scrollUntilVisible(button, 150);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pump();
    await tester.pump();
  }

  testWidgets(
    'preflight, 20 serial requests, empty and failed results, retry save without requery',
    (tester) async {
      int calls = 0, saves = 0;
      List<SpeedSample>? report;
      await start(
        tester,
        (filter, {required sort, required wantedServices}) async {
          calls++;
          if (calls == 1) return venues;
          if (calls == 2) throw Exception('offline');
          return calls == 3 ? [] : venues.take(2).toList();
        },
        (started, network, samples) async {
          saves++;
          if (saves == 1) throw Exception('write failed');
          report = samples;
        },
      );
      for (var i = 1; i <= 20; i++) {
        await tester.pump();
        expect(find.text('Arama $i / 20'), findsOneWidget);
        expect(calls, i + 1);
        await tester.pump(const Duration(milliseconds: 1101));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('19 / 20 zamanında'), findsOneWidget);
      await tester.tap(find.text('Kaydı tekrar dene'));
      await tester.pumpAndSettle();
      expect(report, hasLength(20));
      expect(report!.first.count, isNull);
      expect(report![1].count, 0);
      expect(jsonDecode(jsonEncode(report)).first['status'], 'failed');
      expect(calls, 21);
      expect(saves, 2);
    },
  );

  testWidgets('duplicate venues cannot pass preflight', (tester) async {
    int calls = 0;
    await start(tester, (
      filter, {
      required sort,
      required wantedServices,
    }) async {
      calls++;
      return List.filled(10, venues.first);
    }, (_, _, _) async => fail('incomplete'));
    expect(calls, 1);
    expect(find.textContaining('10 farklı'), findsOneWidget);
  });

  testWidgets(
    'interruption drops a delayed response and never starts another search',
    (tester) async {
      int calls = 0, saves = 0;
      final delayed = Completer<List<VenueSummary>>();
      await start(
        tester,
        (filter, {required sort, required wantedServices}) async {
          calls++;
          if (calls == 1) return venues;
          return delayed.future;
        },
        (_, _, _) async {
          saves++;
        },
      );
      await tester.tap(find.text('Ölçümü durdur'));
      await tester.pump();
      delayed.complete(venues);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      await tester.scrollUntilVisible(find.textContaining('Yarım tur'), 150);
      expect(find.textContaining('Yarım tur'), findsOneWidget);
      expect(calls, 2);
      expect(saves, 0);
    },
  );

  testWidgets('opening the diagnostic screen does not submit searches', (
    tester,
  ) async {
    int calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: VenueCatalogScreen(
          loadVenues: (f, {required sort, required wantedServices}) async {
            calls++;
            return venues;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final speed = find.byTooltip('Arama hızı');
    if (const bool.fromEnvironment('AK37') &&
        const String.fromEnvironment('SUPABASE_URL') ==
            'https://zrujpncyhcijzmkdqylp.supabase.co') {
      await tester.tap(speed);
      await tester.pumpAndSettle();
      expect(find.text('20 aramayı başlat'), findsOneWidget);
    } else {
      expect(speed, findsNothing);
    }
    expect(calls, 1);
  });
}
