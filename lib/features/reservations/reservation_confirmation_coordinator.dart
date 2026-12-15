import 'dart:async';
import 'dart:io';

import '../auth/auth_session_controller.dart';
import 'data/reservation_journal.dart';
import 'data/reservation_operation.dart';
import 'data/reservation_rpc_repository.dart';

enum ReservationConfirmationProblem implements Exception {
  sessionChanged,
  busy,
  pendingRequestMissing,
  resultUnknown,
}

typedef _Session = ({String ownerId, int generation});

class ReservationConfirmationUpdate {
  const ReservationConfirmationUpdate._(this.entry, this.result, this._session);

  final PendingReservationConfirmation entry;
  final ReservationOperationResult result;
  final _Session _session;
}

class ReservationConfirmationCoordinator {
  ReservationConfirmationCoordinator(
    this._journal,
    this._gateway, {
    required AuthSessionController session,
  }) : _session = session,
       _ownerId = session.signedInUserId {
    _session.addListener(_trackSession);
  }

  final AuthSessionController _session;
  final ReservationJournal _journal;
  final ReservationConfirmationGateway _gateway;
  String? _ownerId;
  int _generation = 0;
  bool _busy = false;
  bool _disposed = false;

  Future<ReservationConfirmationUpdate> submit(
    String quoteId, {
    required bool acknowledgeNoCustomerCancellation,
  }) => _run((session) async {
    final recorded = await _journal.record(
      session.ownerId,
      quoteId,
      acknowledgeNoCustomerCancellation: acknowledgeNoCustomerCancellation,
    );
    _requireCurrent(session);
    final entry = recorded.entry;
    // An already recorded operation is recovered by lookup. Retrying a write
    // requires an explicit action with the original request.
    return recorded.created ? _send(entry, session) : _lookup(entry, session);
  });

  Future<List<PendingReservationConfirmation>> listPending() =>
      _run((session) => _journal.list(session.ownerId));

  Future<ReservationConfirmationUpdate> check(String requestId) =>
      _run((session) async {
        final entry = await _findPending(requestId, session);
        return _lookup(entry, session);
      });

  Future<ReservationConfirmationUpdate> retry(String requestId) =>
      _run((session) async {
        final entry = await _findPending(requestId, session);
        final result = await _lookup(entry, session);
        if (result.result.state != ReservationOperationState.unknown) {
          return result;
        }
        return _send(entry, session);
      });

  Future<void> markPresented(ReservationConfirmationUpdate update) =>
      _run((_) async {
        _requireCurrent(update._session);
        if (update.result.state == ReservationOperationState.unknown) {
          throw ReservationConfirmationProblem.resultUnknown;
        }
        await _journal.remove(update.entry);
      });

  Future<PendingReservationConfirmation> _findPending(
    String requestId,
    _Session session,
  ) async {
    final entries = await _journal.list(session.ownerId);
    _requireCurrent(session);
    for (final entry in entries) {
      if (entry.requestId == requestId) return entry;
    }
    throw ReservationConfirmationProblem.pendingRequestMissing;
  }

  Future<ReservationConfirmationUpdate> _send(
    PendingReservationConfirmation entry,
    _Session session,
  ) async {
    _requireEntry(entry, session);
    final ReservationOperationResult outcome;
    try {
      outcome = await _gateway.confirm(entry);
    } on Exception catch (error) {
      if (error is! TimeoutException && error is! SocketException) rethrow;
      _requireCurrent(session);
      return _lookup(entry, session);
    }
    _requireCurrent(session);
    return outcome.state == ReservationOperationState.unknown
        ? _lookup(entry, session)
        : _matchOutcome(entry, outcome, session);
  }

  Future<ReservationConfirmationUpdate> _lookup(
    PendingReservationConfirmation entry,
    _Session session,
  ) async {
    _requireEntry(entry, session);
    final outcome = await _gateway.readResult(entry.ownerId, entry.requestId);
    _requireCurrent(session);
    return _matchOutcome(entry, outcome, session);
  }

  ReservationConfirmationUpdate _matchOutcome(
    PendingReservationConfirmation entry,
    ReservationOperationResult outcome,
    _Session session,
  ) {
    if (outcome.requestId != entry.requestId ||
        (outcome.quoteId != null && outcome.quoteId != entry.quoteId)) {
      throw const FormatException(
        'Reservation result belongs to another request',
      );
    }
    return ReservationConfirmationUpdate._(entry, outcome, session);
  }

  void _requireEntry(PendingReservationConfirmation entry, _Session session) {
    _requireCurrent(session);
    if (entry.ownerId != session.ownerId) {
      throw ReservationConfirmationProblem.sessionChanged;
    }
  }

  void _trackSession() {
    final ownerId = _session.signedInUserId;
    if (ownerId != _ownerId) {
      _ownerId = ownerId;
      _generation++;
    }
  }

  void _requireCurrent(_Session session) {
    _trackSession();
    if (_disposed ||
        _ownerId != session.ownerId ||
        _generation != session.generation) {
      throw ReservationConfirmationProblem.sessionChanged;
    }
  }

  Future<T> _run<T>(Future<T> Function(_Session) action) async {
    _trackSession();
    final ownerId = _ownerId;
    if (_disposed || ownerId == null) {
      throw ReservationConfirmationProblem.sessionChanged;
    }
    if (_busy) throw ReservationConfirmationProblem.busy;
    final session = (ownerId: ownerId, generation: _generation);
    _busy = true;
    try {
      final value = await action(session);
      _requireCurrent(session);
      return value;
    } finally {
      _busy = false;
    }
  }

  void dispose() {
    _disposed = true;
    _session.removeListener(_trackSession);
  }
}
