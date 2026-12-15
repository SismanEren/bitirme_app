import 'package:supabase_flutter/supabase_flutter.dart';

import 'customer_reservation.dart';
import 'reservation_operation.dart';
import 'reservation_quote.dart';
import 'reservation_review_status.dart';

abstract interface class ReservationConfirmationGateway {
  Future<ReservationOperationResult> confirm(
    PendingReservationConfirmation request,
  );

  Future<ReservationOperationResult> readResult(
    String ownerId,
    String requestId,
  );
}

class ReservationRpcRepository implements ReservationConfirmationGateway {
  const ReservationRpcRepository(this._client);

  final SupabaseClient _client;
  static const _timeout = Duration(seconds: 15);

  Future<CustomerReservationPage> listMyReservations(
    String ownerId, {
    int offset = 0,
  }) async {
    const limit = 20;
    final requestId = newReservationRequestId();
    final row = await _call('list_my_reservations', {
      'p_request_id': requestId,
      'p_view': 'ALL',
      'p_limit': limit,
      'p_offset': offset,
    }, ownerId: ownerId);
    return CustomerReservationPage.fromJson(
      requestId: requestId,
      limit: limit,
      offset: offset,
      row: row,
    );
  }

  Future<ReservationReviewDetails> getReviewStatus(
    String ownerId,
    String reservationId,
  ) async {
    final requestId = newReservationRequestId();
    final row = await _call('get_my_reservation_review_status', {
      'p_request_id': requestId,
      'p_reservation_id': reservationId,
    }, ownerId: ownerId);
    return ReservationReviewDetails.fromJson(
      requestId: requestId,
      reservationId: reservationId,
      row: row,
    );
  }

  Future<ReservationReviewDetails> submitReview(
    String ownerId,
    String reservationId, {
    required int rating,
    String? comment,
  }) async {
    final requestId = newReservationRequestId();
    final row = await _call('submit_review', {
      'p_request_id': requestId,
      'p_reservation_id': reservationId,
      'p_rating': rating,
      'p_comment': comment,
    }, ownerId: ownerId);
    return ReservationReviewDetails.fromJson(
      requestId: requestId,
      reservationId: reservationId,
      row: row,
      isSubmission: true,
    );
  }

  Future<void> deleteReview(String ownerId, String reviewId) async {
    final requestId = newReservationRequestId();
    final row = await _call('delete_my_review', {
      'p_request_id': requestId,
      'p_review_id': reviewId,
    }, ownerId: ownerId);
    final deletedAt = row['deletedAt'];
    if (row['ok'] != true ||
        row['requestId'] != requestId ||
        row['reviewId'] != reviewId ||
        (row['effect'] != 'DELETED' && row['effect'] != 'ALREADY_DELETED') ||
        deletedAt is! String ||
        DateTime.tryParse(deletedAt)?.isUtc != true) {
      throw const FormatException('Unexpected review deletion response');
    }
  }

  Future<CustomerVenueCancellation> getVenueCancellation(
    String ownerId,
    String reservationId,
  ) async {
    final requestId = newReservationRequestId();
    final row = await _call('get_reservation_detail', {
      'p_request_id': requestId,
      'p_reservation_id': reservationId,
      'p_access_context': 'CUSTOMER',
    }, ownerId: ownerId);
    return CustomerVenueCancellation.fromJson(
      requestId: requestId,
      reservationId: reservationId,
      row: row,
    );
  }

  Future<ReservationQuote> prepareQuote(
    String ownerId,
    ReservationQuoteRequest request,
  ) async {
    final requestId = newReservationRequestId();
    final row = await _call(
      'prepare_reservation_quote',
      request.rpcParameters(requestId),
      ownerId: ownerId,
    );
    return ReservationQuote.fromJson(
      requestId: requestId,
      request: request,
      row: row,
    );
  }

  Future<CustomerCancellationResult> cancelMyReservation(
    String ownerId,
    String reservationId,
  ) async {
    final requestId = newReservationRequestId();
    final row = await _call('cancel_my_reservation', {
      'p_request_id': requestId,
      'p_reservation_id': reservationId,
      'p_confirm_cancellation': true,
    }, ownerId: ownerId);
    return CustomerCancellationResult.fromJson(
      requestId: requestId,
      reservationId: reservationId,
      row: row,
    );
  }

  @override
  Future<ReservationOperationResult> confirm(
    PendingReservationConfirmation request,
  ) async => ReservationOperationResult.fromJson(
    request.requestId,
    await _call(
      'confirm_reservation',
      request.rpcParameters,
      ownerId: request.ownerId,
    ),
  );

  @override
  Future<ReservationOperationResult> readResult(
    String ownerId,
    String requestId,
  ) async => ReservationOperationResult.fromJson(
    requestId,
    await _call('get_reservation_operation_result', {
      'p_client_request_id': requestId,
    }, ownerId: ownerId),
  );

  Future<Map<String, dynamic>> _call(
    String method,
    Map<String, Object?> parameters, {
    required String ownerId,
  }) async {
    final session = _activeSession(ownerId);
    final response = await _client
        .rpc<Map<String, dynamic>>(method, params: parameters)
        .setHeader('Authorization', 'Bearer ${session.accessToken}')
        .retry(enabled: false)
        .timeout(_timeout);
    _activeSession(ownerId);
    return response;
  }

  Session _activeSession(String ownerId) {
    final session = _client.auth.currentSession;
    if (session == null || session.isExpired || session.user.id != ownerId) {
      throw StateError('Reservation session is unavailable');
    }
    return session;
  }
}
