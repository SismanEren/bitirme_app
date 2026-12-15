import 'package:flutter/material.dart';

import '../design/celebration_theme.dart';
import '../design/feedback_components.dart';
import '../features/reservations/data/reservation_operation.dart';
import '../features/reservations/operation_components.dart';

class OperationsPreviewEntry extends StatelessWidget {
  const OperationsPreviewEntry({super.key});

  @override
  Widget build(BuildContext context) => TextButton.icon(
    icon: const Icon(Icons.play_circle_outline_rounded),
    label: const Text('Örnek işlemleri dene'),
    onPressed: () => Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => const _OperationsPreview())),
  );
}

enum _Step { pending, loading, error, unknown, confirmed, cancelled, expired }

class _OperationsPreview extends StatefulWidget {
  const _OperationsPreview();

  @override
  State<_OperationsPreview> createState() => _OperationsPreviewState();
}

// Local examples only. No session, persistent journal or gateway.
class _OperationsPreviewState extends State<_OperationsPreview> {
  final _entry = PendingReservationConfirmation(
    ownerId: '00000000-0000-4000-8000-000000000001',
    requestId: '00000000-0000-4000-8000-000000000002',
    quoteId: '00000000-0000-4000-8000-000000000003',
    acknowledgeNoCustomerCancellation: false,
  );
  _Step _step = _Step.pending;

  Future<void> _show(_Step next) async {
    if (_step == _Step.loading) return;
    setState(() => _step = _Step.loading);
    await Future<void>.delayed(const Duration(milliseconds: 950));
    if (mounted) setState(() => _step = next);
  }

  ReservationOperationResult _result() =>
      ReservationOperationResult.fromJson(_entry.requestId, {
        'ok': true,
        'clientRequestId': _entry.requestId,
        'resultState': _step == _Step.unknown ? 'NOT_YET_KNOWN' : 'KNOWN',
        if (_step != _Step.unknown)
          'operation': {
            'type': 'CONFIRM_RESERVATION',
            'quoteId': _entry.quoteId,
            'outcome': _step == _Step.expired ? 'REJECTED' : 'SUCCEEDED',
            if (_step == _Step.expired) 'reasonCode': 'QUOTE_EXPIRED',
          },
        if (_step == _Step.confirmed || _step == _Step.cancelled)
          'reservation': {
            'reservationId': '00000000-0000-4000-8000-000000000004',
            'status': _step == _Step.confirmed
                ? 'CONFIRMED'
                : 'CANCELLED_BY_VENUE',
          },
      });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Örnek işlemler')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        children: [
          const Text(
            'Önizleme · Gerçek işlem yapılmaz.',
            style: TextStyle(color: CelebrationTheme.muted),
          ),
          const SizedBox(height: 16),
          switch (_step) {
            _Step.pending => PendingOperations(
              entries: [_entry],
              onCheck: (_) => _show(_Step.error),
            ),
            _Step.loading => const BookingLoading('Sonuç sorgulanıyor…'),
            _Step.error => BookingNotice(
              'Sonuç alınamadı. Bağlantını kontrol edip tekrar sorgula.',
              actionLabel: 'Sonucu sorgula',
              onRetry: () => _show(_Step.unknown),
            ),
            _ => OperationOutcome(
              result: _result(),
              onCheck: () => _show(_Step.confirmed),
              onRetry: () => _show(_Step.confirmed),
              onFinish: () => setState(() => _step = _Step.pending),
            ),
          },
          if (_step != _Step.loading) ...[
            const Divider(height: 28),
            Text(
              'Diğer örnekler',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                for (final (step, label) in const [
                  (_Step.pending, 'Bekleyen'),
                  (_Step.error, 'Bağlantı hatası'),
                  (_Step.confirmed, 'Onay'),
                  (_Step.expired, 'Süresi dolmuş'),
                  (_Step.cancelled, 'İptal'),
                ])
                  if (step != _step)
                    ActionChip(
                      label: Text(label),
                      onPressed: () => setState(() => _step = step),
                    ),
              ],
            ),
          ],
        ],
      ),
    ),
  );
}
