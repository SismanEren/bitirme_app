import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/booking_components.dart';
import '../../design/celebration_theme.dart';
import '../../design/feedback_components.dart';
import 'data/venue_reviews.dart';
import 'venue_format.dart';

typedef VenueReviewsLoader = Future<VenueReviewsPage> Function(
  String, {
  required int offset,
});

class VenueReviewsSection extends StatefulWidget {
  const VenueReviewsSection({
    super.key,
    required this.venueId,
    required this.loadReviews,
  });

  final String venueId;
  final VenueReviewsLoader loadReviews;

  @override
  State<VenueReviewsSection> createState() => _VenueReviewsSectionState();
}

class _VenueReviewsSectionState extends State<VenueReviewsSection> {
  final _items = <String, VenueReview>{};
  VenueReviewsPage? _page;
  int _offset = 0;
  int? _loadingOffset;
  bool get _loading => _loadingOffset != null;
  bool? _failedReset;

  @override
  void initState() {
    super.initState();
    unawaited(_load(reset: true));
  }

  Future<void> _load({required bool reset}) async {
    if (_loading) return;
    final offset = reset ? 0 : _offset;
    setState(() {
      _loadingOffset = offset;
      _failedReset = null;
    });
    try {
      final page = await widget.loadReviews(widget.venueId, offset: offset);
      if (!mounted) return;
      setState(() {
        if (reset || page.reviewCount == 0) _items.clear();
        for (final review in page.items) {
          _items[review.id] = review;
        }
        _page = page;
        _offset = offset + page.items.length;
      });
    } catch (_) {
      if (mounted) setState(() => _failedReset = reset);
    } finally {
      if (mounted) setState(() => _loadingOffset = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final page = _page;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Değerlendirmeler',
                style: theme.textTheme.titleMedium,
              ),
            ),
            IconButton(
              tooltip: 'Değerlendirmeleri yenile',
              onPressed: _loading ? null : () => _load(reset: true),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (_loadingOffset == 0)
          const BookingLoading('Değerlendirmeler yükleniyor…'),
        if (_failedReset == true)
          BookingNotice(
            'Değerlendirmeler alınamadı.',
            onRetry: () => _load(reset: true),
            actionLabel: 'Değerlendirmeleri tekrar yükle',
          ),
        if (page != null)
          BookingLine(
            page.reviewCount == 0
                ? Icons.chat_bubble_outline_rounded
                : Icons.star_rounded,
            formatVenueReviewSummary(
              context,
              page.ratingAverage,
              page.reviewCount,
            ),
            tone: page.reviewCount == 0
                ? CelebrationTheme.muted
                : CelebrationTheme.amber,
            strong: page.reviewCount > 0,
          ),
        for (final review in _items.values)
          Padding(
            key: ValueKey(review.id),
            padding: const EdgeInsets.only(top: 10),
            child: _ReviewCard(review),
          ),
        if (_loadingOffset != null && _loadingOffset != 0)
          const BookingLoading('Diğer değerlendirmeler yükleniyor…')
        else if (_failedReset == false)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: BookingNotice(
              'Diğer değerlendirmeler alınamadı.',
              actionLabel: 'Değerlendirmeleri tekrar yükle',
              onRetry: () => _load(reset: false),
            ),
          )
        else if (_failedReset == null && (page?.hasMore ?? false))
          TextButton.icon(
            icon: const Icon(Icons.expand_more_rounded),
            onPressed: _loading ? null : () => _load(reset: false),
            label: const Text('Daha fazla değerlendirme'),
          ),
      ],
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard(this.review);
  final VenueReview review;

  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    final date = MaterialLocalizations.of(context)
        .formatCompactDate(review.createdAt.add(const Duration(hours: 3)));
    return BookingPanel(
      children: [
        Text(review.authorDisplayName, style: type.titleSmall),
        const SizedBox(height: 5),
        Wrap(
          spacing: 10,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Semantics(
              label: '5 üzerinden ${review.rating} puan',
              container: true,
              excludeSemantics: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (int n = 1; n <= 5; n++)
                    Icon(
                      n <= review.rating
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                      size: 17,
                      color: n <= review.rating
                          ? CelebrationTheme.amber
                          : CelebrationTheme.muted,
                    ),
                ],
              ),
            ),
            Text(
              date,
              style: type.bodySmall?.copyWith(color: CelebrationTheme.muted),
            ),
          ],
        ),
        if (review.comment case final comment?
            when comment.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(comment, style: type.bodyMedium?.copyWith(height: 1.5)),
        ],
      ],
    );
  }
}
