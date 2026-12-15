import 'reservation_operation.dart';

enum ReservationReviewStatus {
  eligible,
  cancelled,
  notEnded,
  rightUsed,
  activeVenueReviewExists,
  ownVenueForbidden;

  static ReservationReviewStatus read(Object? value) => switch (value) {
    {'canSubmit': true, 'reason': null} => eligible,
    {'canSubmit': false, 'reason': 'RESERVATION_CANCELLED'} => cancelled,
    {'canSubmit': false, 'reason': 'RESERVATION_NOT_ENDED'} => notEnded,
    {'canSubmit': false, 'reason': 'REVIEW_RIGHT_USED'} => rightUsed,
    {'canSubmit': false, 'reason': 'ACTIVE_VENUE_REVIEW_EXISTS'} =>
      activeVenueReviewExists,
    {'canSubmit': false, 'reason': 'OWN_VENUE_REVIEW_FORBIDDEN'} =>
      ownVenueForbidden,
    _ => throw const FormatException('Invalid review eligibility'),
  };
}

class ReservationReviewDetails {
  factory ReservationReviewDetails.fromJson({
    required String requestId,
    required String reservationId,
    required Map<String, dynamic> row,
    bool isSubmission = false,
  }) {
    if (row['ok'] != true ||
        row['requestId'] != requestId ||
        row['reservationId'] != reservationId) {
      throw const FormatException('Unexpected review status response');
    }

    final review = switch (row['activeVenueReview']) {
      {
        'reviewId': final String id,
        'rating': final int rating,
        'comment': final String? comment,
      }
          when rating >= 1 && rating <= 5 =>
        (id: readReservationUuid(id), rating: rating, comment: comment),
      null => null,
      _ => throw const FormatException('Invalid active review'),
    };
    final thisReservationReviewed =
        row['reservationReviewState'] == 'ACTIVE' &&
        review != null &&
        row['reviewId'] == review.id;
    if (isSubmission &&
        (!thisReservationReviewed ||
            (row['effect'] != 'CREATED' &&
                row['effect'] != 'ALREADY_SUBMITTED'))) {
      throw const FormatException('Unexpected submission result');
    }

    return ReservationReviewDetails._(
      ReservationReviewStatus.read(row['eligibility']),
      review,
      thisReservationReviewed,
    );
  }

  const ReservationReviewDetails._(
    this.status,
    this.activeReview,
    this.isThisReservationReviewed,
  );

  final ReservationReviewStatus status;
  final ({String id, int rating, String? comment})? activeReview;
  final bool isThisReservationReviewed;
}
