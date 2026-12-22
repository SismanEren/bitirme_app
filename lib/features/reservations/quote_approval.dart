import 'package:flutter/material.dart';

import '../../design/booking_components.dart';
import '../../design/celebration_theme.dart';
import '../venues/venue_format.dart';

class QuoteApproval extends StatefulWidget {
  const QuoteApproval({
    super.key,
    required this.previousKurus,
    required this.totalKurus,
    required this.cannotCancel,
    required this.onConfirm,
    this.actionLabel = 'Rezervasyonu kesinleştir',
  });

  final int? previousKurus;
  final int totalKurus;
  final bool cannotCancel;
  final void Function(int amount, bool cancellationAccepted) onConfirm;
  final String actionLabel;

  @override
  State<QuoteApproval> createState() => _QuoteApprovalState();
}

class _QuoteApprovalState extends State<QuoteApproval> {
  bool _acceptedPrice = false;
  bool _acceptedCancellation = false;

  @override
  void didUpdateWidget(QuoteApproval oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.previousKurus != widget.previousKurus ||
        oldWidget.totalKurus != widget.totalKurus ||
        oldWidget.cannotCancel != widget.cannotCancel) {
      _acceptedPrice = false;
      _acceptedCancellation = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final previous = widget.previousKurus;
    final total = widget.totalKurus;
    final changed = previous != null && previous != total;
    final ready =
        (!changed || _acceptedPrice) &&
        (!widget.cannotCancel || _acceptedCancellation);
    String price(int amount) => formatVenuePrice(context, amount);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (changed) ...[
          BookingPanel(
            tinted: total > previous,
            children: [
              Text(
                'Toplam değişti',
                style: CelebrationTheme.heading.copyWith(
                  fontSize: 22,
                  letterSpacing: -.4,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Önceki toplam ${price(previous)}',
                style: const TextStyle(color: CelebrationTheme.muted),
              ),
              const SizedBox(height: 4),
              BookingTotal(price(total)),
              BookingLine(
                total > previous
                    ? Icons.trending_up_rounded
                    : Icons.trending_down_rounded,
                total > previous
                    ? '${price(total - previous)} arttı'
                    : '${price(previous - total)} azaldı',
                tone: total > previous
                    ? CelebrationTheme.amber
                    : CelebrationTheme.sage,
                strong: true,
              ),
              const Divider(height: 16),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text('${price(total)} tutarını onaylıyorum.'),
                value: _acceptedPrice,
                onChanged: (value) =>
                    setState(() => _acceptedPrice = value ?? false),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (widget.cannotCancel)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text(
              'Bu rezervasyonu müşteri olarak iptal edemeyeceğimi anladım.',
            ),
            value: _acceptedCancellation,
            onChanged: (value) =>
                setState(() => _acceptedCancellation = value ?? false),
          ),
        FilledButton(
          onPressed: ready
              ? () => widget.onConfirm(total, _acceptedCancellation)
              : null,
          child: Text(widget.actionLabel),
        ),
      ],
    );
  }
}
