import 'package:flutter/material.dart';

import '../../design/booking_components.dart';
import '../../design/celebration_theme.dart';
import 'data/reservation_operation.dart';

class PendingOperations extends StatelessWidget {
  const PendingOperations({
    super.key,
    required this.entries,
    required this.onCheck,
    this.onOpenReservations,
  });

  final List<PendingReservationConfirmation> entries;
  final ValueChanged<String> onCheck;
  final VoidCallback? onOpenReservations;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return BookingPanel(
        children: [
          const SizedBox(height: 14),
          const _ReceiptBadge(Icons.check_rounded, CelebrationTheme.sage),
          const SizedBox(height: 22),
          Text(
            'Bekleyen işlemin yok',
            textAlign: TextAlign.center,
            style: CelebrationTheme.heading.copyWith(fontSize: 25),
          ),
          const SizedBox(height: 10),
          const Text(
            'Sonucu beklenen işlemler burada görünür. Onaylanan ve iptal edilen rezervasyonlarını Rezervasyonlarım’da bulabilirsin.',
            textAlign: TextAlign.center,
            style: TextStyle(color: CelebrationTheme.muted, height: 1.5),
          ),
          const SizedBox(height: 20),
          if (onOpenReservations != null)
            FilledButton.icon(
              onPressed: onOpenReservations,
              icon: const Icon(Icons.event_note_outlined, size: 19),
              label: const Text('Rezervasyonlarım'),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Bekleyen işlemler (${entries.length})',
          style: CelebrationTheme.heading.copyWith(fontSize: 24),
        ),
        const SizedBox(height: 8),
        const Text(
          'Sonucu sorguladığında yeni bir rezervasyon isteği gönderilmez.',
          style: TextStyle(color: CelebrationTheme.muted, height: 1.45),
        ),
        for (final entry in entries) ...[
          const SizedBox(height: 16),
          BookingPanel(
            key: ValueKey(entry.requestId),
            children: [
              const BookingLine(
                Icons.schedule_rounded,
                'Sonuç bekleniyor',
                tone: CelebrationTheme.amber,
                strong: true,
              ),
              const Divider(height: 24),
              _Identifier('İşlem numarası', entry.requestId),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => onCheck(entry.requestId),
                icon: const Icon(Icons.refresh_rounded, size: 20),
                label: const Text('Sonucu sorgula'),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class OperationOutcome extends StatelessWidget {
  const OperationOutcome({
    super.key,
    required this.result,
    required this.onCheck,
    required this.onRetry,
    required this.onFinish,
  });

  final ReservationOperationResult result;
  final VoidCallback onCheck;
  final VoidCallback onRetry;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    final unknown = result.state == ReservationOperationState.unknown;
    final confirmed = result.reservationStatus == BookingStatus.confirmed;
    final cancelled =
        result.state == ReservationOperationState.succeeded && !confirmed;
    final color = confirmed
        ? CelebrationTheme.sage
        : cancelled
        ? CelebrationTheme.muted
        : CelebrationTheme.amber;
    final icon = confirmed
        ? Icons.check_rounded
        : unknown
        ? Icons.schedule_rounded
        : Icons.close_rounded;
    return BookingPanel(
      children: [
        const SizedBox(height: 10),
        _ReceiptBadge(icon, color),
        const SizedBox(height: 18),
        Semantics(
          liveRegion: true,
          child: Text(
            unknown
                ? 'Sonuç bekleniyor'
                : confirmed
                ? 'Rezervasyon kesinleşti.'
                : cancelled
                ? 'Rezervasyon iptal edilmiş.'
                : 'Rezervasyon tamamlanamadı',
            textAlign: TextAlign.center,
            style: CelebrationTheme.heading.copyWith(
              fontSize: 25,
              color: color,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          _detail(result),
          textAlign: TextAlign.center,
          style: const TextStyle(color: CelebrationTheme.muted, height: 1.45),
        ),
        const Divider(height: 28),
        if (result.reservationId case final id?)
          _Identifier('Rezervasyon kimliği', id)
        else
          _Identifier('İşlem numarası', result.requestId),
        const SizedBox(height: 18),
        if (unknown) ...[
          FilledButton.icon(
            onPressed: onCheck,
            icon: const Icon(Icons.refresh_rounded, size: 20),
            label: const Text('Sonucu sorgula'),
          ),
          TextButton(
            onPressed: onRetry,
            child: const Text('Aynı işlemi tekrar dene'),
          ),
        ] else
          FilledButton(onPressed: onFinish, child: const Text('Tamam')),
      ],
    );
  }

  String _detail(ReservationOperationResult result) => switch (result.state) {
    ReservationOperationState.unknown => 'Önce sonucu sorgula. Yalnızca tekrar denemeyi seçersen aynı istek yeniden gönderilebilir.',
    ReservationOperationState.succeeded => switch (result.reservationStatus) {
      BookingStatus.cancelledByCustomer => 'Bu rezervasyonu iptal ettin.',
      BookingStatus.cancelledByVenue => 'İşletme bu rezervasyonu iptal etti.',
      _ => 'Ayrıntıları Rezervasyonlarım’da görebilirsin.',
    },
    ReservationOperationState.rejected => switch (result.reasonCode) {
      'QUOTE_EXPIRED' => 'Özetin süresi doldu. Yeni bir özet al.',
      'PHONE_NOT_VERIFIED' || 'PROFILE_INCOMPLETE' || 'CONTACT_CHANGED' =>
        'İletişim bilgilerini kontrol edip yeni bir özet al.',
      'SELECTION_UNAVAILABLE' =>
        'Seçtiğin saat artık uygun değil. Farklı bir saat seç.',
      'PRICE_OR_CONTENT_CHANGED' =>
        'Fiyat veya içerik değişti. Yeni bir özet al.',
      _ => 'Seçime dönüp yeni bir özet al.',
    },
  };
}

class _Identifier extends StatelessWidget {
  const _Identifier(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: Theme.of(context).textTheme.labelMedium
            ?.copyWith(color: CelebrationTheme.muted),
      ),
      const SizedBox(height: 4),
      SelectableText(
        value,
        style: const TextStyle(fontSize: 13, color: CelebrationTheme.ink),
      ),
    ],
  );
}

class _ReceiptBadge extends StatelessWidget {
  const _ReceiptBadge(this.icon, this.tone);
  final IconData icon;
  final Color tone;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Center(
      child: SizedBox(
        width: 112,
        height: 86,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Transform.rotate(
              angle: -.15,
              child: Container(
                width: 80,
                height: 70,
                decoration: BoxDecoration(
                  color: CelebrationTheme.peach,
                  borderRadius: BorderRadius.circular(22),
                ),
              ),
            ),
            Transform.rotate(
              angle: .09,
              child: Container(
                width: 64,
                height: 72,
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: CelebrationTheme.line),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: const Icon(
                  Icons.receipt_long_outlined,
                  color: CelebrationTheme.berry,
                  size: 40,
                ),
              ),
            ),
            Positioned(
              right: 8,
              bottom: 0,
              child: CircleAvatar(
                radius: 18,
                backgroundColor: Colors.white,
                child: CircleAvatar(
                  radius: 15,
                  backgroundColor: tone,
                  child: Icon(icon, size: 20, color: Colors.white),
                ),
              ),
            ),
            const Positioned(
              left: 2,
              top: 10,
              child: Icon(
                Icons.auto_awesome,
                size: 16,
                color: CelebrationTheme.berry,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
