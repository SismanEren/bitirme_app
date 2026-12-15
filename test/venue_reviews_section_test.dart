import 'dart:async';

import 'package:bitirme_app/design/celebration_theme.dart';
import 'package:bitirme_app/features/venues/data/venue_reviews.dart';
import 'package:bitirme_app/features/venues/venue_reviews_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('retry keeps visible reviews and requests only the failed page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final offsets = <int>[];
    final delayed = Completer<VenueReviewsPage>();
    await tester.pumpWidget(
      MaterialApp(
        theme: CelebrationTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              VenueReviewsSection(
                venueId: 'test',
                loadReviews: (_, {required offset}) async {
                  offsets.add(offset);
                  if (offsets.length == 2) return delayed.future;
                  return VenueReviewsPage(
                    reviewCount: 2,
                    ratingAverage: 4.5,
                    hasMore: offset == 0,
                    items: [
                      VenueReview(
                        id: 'review-$offset',
                        authorDisplayName: 'Misafir $offset',
                        rating: 5 - offset,
                        createdAt: DateTime.utc(2026, 12, 10),
                        comment: offset == 0 ? 'İlk yorum' : null,
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final more = find.text('Daha fazla değerlendirme');
    await tester.ensureVisible(more);
    await tester.tap(more);
    await tester.pump();
    final loading = find.text('Diğer değerlendirmeler yükleniyor…');
    expect(
      tester.getTopLeft(loading).dy,
      greaterThan(tester.getBottomLeft(find.text('İlk yorum')).dy),
    );
    delayed.completeError(Exception('offline'));
    await tester.pumpAndSettle();
    expect(find.text('İlk yorum'), findsOneWidget);
    final retry = find.text('Değerlendirmeleri tekrar yükle');
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(offsets, [0, 1, 1]);
    expect(find.text('İlk yorum'), findsOneWidget);
    expect(find.text('Misafir 1'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('review-1')));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('5 üzerinden 4 puan'), findsOneWidget);
    expect(more, findsNothing);
  });
}
