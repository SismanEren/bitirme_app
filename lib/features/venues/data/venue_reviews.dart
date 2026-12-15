import '../../reservations/data/reservation_operation.dart';

class VenueReview {
  const VenueReview({
    required this.id,
    required this.authorDisplayName,
    required this.rating,
    required this.createdAt,
    this.comment,
  });

  factory VenueReview.fromJson(Map<String, dynamic> row) {
    final author = row['authorDisplayName'];
    final rating = row['rating'];
    final comment = row['comment'];
    final date = row['createdAt'];
    final createdAt = date is String ? DateTime.tryParse(date) : null;
    if (author is! String ||
        author.trim().isEmpty ||
        rating is! int ||
        rating < 1 ||
        rating > 5 ||
        (comment != null && comment is! String) ||
        createdAt == null ||
        !createdAt.isUtc) {
      throw const FormatException('Invalid venue review');
    }
    return VenueReview(
      id: readReservationUuid(row['reviewId']),
      authorDisplayName: author,
      rating: rating,
      createdAt: createdAt,
      comment: comment as String?,
    );
  }

  final String id;
  final String authorDisplayName;
  final int rating;
  final DateTime createdAt;
  final String? comment;
}

class VenueReviewsPage {
  const VenueReviewsPage({
    required this.items,
    required this.reviewCount,
    required this.ratingAverage,
    required this.hasMore,
  });

  factory VenueReviewsPage.fromJson(
    Map<String, dynamic> row, {
    required String requestId,
    required String venueId,
    required int limit,
    required int offset,
  }) {
    if (row['ok'] != true ||
        row['requestId'] != requestId ||
        row['venueId'] != venueId) {
      throw const FormatException('Unexpected venue reviews response');
    }

    final summary = row['summary'];
    final page = row['page'];
    final items = row['items'];
    if (summary
        case {
          'reviewCount': final int count,
          'ratingAverage': final num? average,
        }
        when count >= 0 &&
            (count == 0
                ? average == null
                : average != null &&
                      average.isFinite &&
                      average >= 1 &&
                      average <= 5)) {
      if (page
          case {
            'limit': final int actualLimit,
            'offset': final int actualOffset,
            'hasMore': final bool hasMore,
          }
          when actualLimit == limit &&
              actualOffset == offset &&
              hasMore == (offset + limit < count)) {
        if (items is List && items.length == (count - offset).clamp(0, limit)) {
          return VenueReviewsPage(
            items: List.unmodifiable(
              items.cast<Map<String, dynamic>>().map(VenueReview.fromJson),
            ),
            reviewCount: count,
            ratingAverage: average?.toDouble(),
            hasMore: hasMore,
          );
        }
      }
    }
    throw const FormatException('Invalid venue reviews page');
  }

  final List<VenueReview> items;
  final int reviewCount;
  final double? ratingAverage;
  final bool hasMore;
}
