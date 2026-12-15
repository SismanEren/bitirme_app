import 'package:flutter/material.dart';

import 'celebration_theme.dart';

class BookingLoading extends StatelessWidget {
  const BookingLoading(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    liveRegion: true,
    excludeSemantics: true,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2.4,
              backgroundColor: CelebrationTheme.peach,
              color: CelebrationTheme.berry,
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              label,
              style: const TextStyle(color: CelebrationTheme.muted),
            ),
          ),
        ],
      ),
    ),
  );
}

class BookingNotice extends StatelessWidget {
  const BookingNotice(
    this.message, {
    super.key,
    this.onRetry,
    this.actionLabel = 'Tekrar dene',
  });
  final String message;
  final VoidCallback? onRetry;
  final String actionLabel;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      constraints: const BoxConstraints(maxWidth: 440),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF2E6),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFF2D8C3)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.info_outline_rounded,
                color: CelebrationTheme.amber,
                size: 21,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: const TextStyle(
                    color: CelebrationTheme.ink,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
          if (onRetry != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded, size: 19),
                label: Text(actionLabel),
              ),
            ),
        ],
      ),
    ),
  );
}

class CenteredNotice extends StatelessWidget {
  const CenteredNotice(this.message, {super.key, this.onRetry});
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: BookingNotice(message, onRetry: onRetry),
    ),
  );
}
