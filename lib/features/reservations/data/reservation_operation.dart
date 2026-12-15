import 'dart:math';

class PendingReservationConfirmation {
  PendingReservationConfirmation({
    required String ownerId,
    required String requestId,
    required String quoteId,
    required this.acknowledgeNoCustomerCancellation,
  }) : ownerId = readReservationUuid(ownerId),
       requestId = readReservationUuid(requestId),
       quoteId = readReservationUuid(quoteId);

  final String ownerId;
  final String requestId;
  final String quoteId;
  final bool acknowledgeNoCustomerCancellation;

  Map<String, Object> get rpcParameters => {
    'p_client_request_id': requestId,
    'p_operation_type': 'CONFIRM_RESERVATION',
    'p_quote_id': quoteId,
    'p_accept_quote': true,
    'p_acknowledge_no_customer_cancellation': acknowledgeNoCustomerCancellation,
  };
}

enum ReservationOperationState { unknown, rejected, succeeded }

enum BookingStatus { confirmed, cancelledByCustomer, cancelledByVenue }

BookingStatus readBookingStatus(Object? value) => switch (value) {
  'CONFIRMED' => BookingStatus.confirmed,
  'CANCELLED_BY_CUSTOMER' => BookingStatus.cancelledByCustomer,
  'CANCELLED_BY_VENUE' => BookingStatus.cancelledByVenue,
  _ => throw const FormatException('Unknown booking status'),
};

class ReservationOperationResult {
  const ReservationOperationResult._(
    this.requestId,
    this.state, {
    this.quoteId,
    this.reasonCode,
    this.reservationId,
    this.reservationStatus,
  });

  factory ReservationOperationResult.fromJson(
    String requestId,
    Map<String, dynamic> row,
  ) {
    final responseRequestId = readReservationUuid(row['clientRequestId']);
    if (responseRequestId != requestId || row['ok'] != true) {
      throw const FormatException('Unexpected reservation operation response');
    }
    switch (row['resultState']) {
      case 'NOT_YET_KNOWN':
        if (row['operation'] != null || row['reservation'] != null) {
          throw const FormatException('Unexpected data in unknown operation');
        }
        return ReservationOperationResult._(
          requestId,
          ReservationOperationState.unknown,
        );
      case 'KNOWN':
        final operation = row['operation'];
        if (operation is! Map<String, dynamic> ||
            operation['type'] != 'CONFIRM_RESERVATION') {
          throw const FormatException('Unexpected operation type');
        }
        final quoteId = readReservationUuid(operation['quoteId']);
        final reservation = row['reservation'];
        switch (operation['outcome']) {
          case 'REJECTED':
            final reason = operation['reasonCode'];
            if (reason is! String || reason.isEmpty || reservation != null) {
              throw const FormatException('Invalid reservation rejection');
            }
            return ReservationOperationResult._(
              requestId,
              ReservationOperationState.rejected,
              quoteId: quoteId,
              reasonCode: reason,
            );
          case 'SUCCEEDED':
            if (reservation is! Map<String, dynamic>) {
              throw const FormatException('Missing reservation');
            }
            final status = readBookingStatus(reservation['status']);
            return ReservationOperationResult._(
              requestId,
              ReservationOperationState.succeeded,
              quoteId: quoteId,
              reservationId: readReservationUuid(reservation['reservationId']),
              reservationStatus: status,
            );
          default:
            throw const FormatException('Unknown reservation outcome');
        }
      default:
        throw const FormatException('Unknown reservation result state');
    }
  }

  final String requestId;
  final ReservationOperationState state;
  final String? quoteId;
  final String? reasonCode;
  final String? reservationId;
  final BookingStatus? reservationStatus;
}

final _reservationUuid = RegExp(
  r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
);

String readReservationUuid(Object? value) {
  if (value is! String || !_reservationUuid.hasMatch(value)) {
    throw const FormatException('Invalid reservation UUID');
  }
  return value;
}

String newReservationRequestId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final value = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return [
    value.substring(0, 8),
    value.substring(8, 12),
    value.substring(12, 16),
    value.substring(16, 20),
    value.substring(20),
  ].join('-');
}
