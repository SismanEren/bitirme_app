import 'package:flutter/material.dart';

import 'celebration_theme.dart';

class BookingPanel extends StatelessWidget {
  const BookingPanel({super.key, required this.children, this.tinted = false});

  final List<Widget> children;
  final bool tinted;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    color: tinted ? CelebrationTheme.peach : Colors.white,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

class BookingLine extends StatelessWidget {
  const BookingLine(
    this.icon,
    this.label, {
    super.key,
    this.tone = CelebrationTheme.muted,
    this.strong = false,
  });

  final IconData icon;
  final String label;
  final Color tone;
  final bool strong;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 18, color: tone),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: tone,
              fontWeight: strong ? FontWeight.w600 : FontWeight.normal,
            ),
          ),
        ),
      ],
    ),
  );
}

class BookingTotal extends StatelessWidget {
  const BookingTotal(this.amount, {super.key});

  final String amount;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text.rich(
      TextSpan(
        text: 'Toplam ',
        style: const TextStyle(
          fontSize: 16,
          color: CelebrationTheme.ink,
          fontWeight: FontWeight.w600,
        ),
        children: [
          TextSpan(
            text: amount,
            style: const TextStyle(
              fontSize: 22,
              letterSpacing: -.5,
              fontWeight: FontWeight.w700,
              color: CelebrationTheme.berry,
            ),
          ),
        ],
      ),
    ),
  );
}
