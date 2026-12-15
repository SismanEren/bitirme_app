import 'package:flutter/material.dart';

import '../../design/booking_components.dart';
import '../../design/celebration_theme.dart';

enum PreparationStage { signIn, profile, contact }

class PreparationProgress extends StatelessWidget {
  const PreparationProgress(this.stage, {super.key, required this.phoneStep});
  final PreparationStage stage;
  final bool phoneStep;

  @override
  Widget build(BuildContext context) {
    final labels = ['Giriş', 'Profil', phoneStep ? 'Telefon' : 'Kontrol'];
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final step in PreparationStage.values)
            Expanded(
              child: Semantics(
                label:
                    '${labels[step.index]}, ${step.index + 1}. adım${step.index < stage.index ? ', tamamlandı' : ''}',
                selected: step == stage,
                child: ExcludeSemantics(
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: step.index == 0
                                ? const SizedBox()
                                : Divider(
                                    color: step.index <= stage.index
                                        ? CelebrationTheme.sage
                                        : CelebrationTheme.line,
                                  ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 240),
                              width: 30,
                              height: 30,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: step == stage
                                    ? CelebrationTheme.berry
                                    : step.index < stage.index
                                    ? CelebrationTheme.sage
                                    : const Color(0xfff3e8e1),
                              ),
                              child: step.index < stage.index
                                  ? const Icon(
                                      Icons.check_rounded,
                                      size: 18,
                                      color: Colors.white,
                                    )
                                  : Text(
                                      '${step.index + 1}',
                                      textScaler: TextScaler.noScaling,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        color: step == stage
                                            ? Colors.white
                                            : CelebrationTheme.muted,
                                      ),
                                    ),
                            ),
                          ),
                          Expanded(
                            child: step.index == 2
                                ? const SizedBox()
                                : Divider(
                                    color: step.index < stage.index
                                        ? CelebrationTheme.sage
                                        : CelebrationTheme.line,
                                  ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        labels[step.index],
                        style: TextStyle(
                          fontWeight: step == stage
                              ? FontWeight.w700
                              : FontWeight.w500,
                          fontSize: 13,
                          color: step == stage
                              ? CelebrationTheme.berry
                              : CelebrationTheme.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class PreparationCard extends StatelessWidget {
  const PreparationCard({
    super.key,
    required this.title,
    required this.description,
    required this.children,
    this.icon,
    this.success = false,
  });
  final String title;
  final String description;
  final IconData? icon;
  final bool success;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => BookingPanel(
    children: [
      const SizedBox(height: 4),
      if (icon == null)
        const Center(
          child: CustomPaint(size: Size(124, 84), painter: _Invitation()),
        )
      else
        Center(
          child: CircleAvatar(
            radius: 26,
            foregroundColor: success
                ? CelebrationTheme.sage
                : CelebrationTheme.berry,
            backgroundColor: success
                ? const Color(0xffe1efe7)
                : CelebrationTheme.peach,
            child: Icon(icon, size: 26),
          ),
        ),
      const SizedBox(height: 12),
      Semantics(
        header: true,
        child: Text(
          title,
          textAlign: TextAlign.center,
          style: CelebrationTheme.heading.copyWith(
            fontSize: 26,
            letterSpacing: -.7,
          ),
        ),
      ),
      const SizedBox(height: 8),
      Text(
        description,
        textAlign: TextAlign.center,
        style: const TextStyle(color: CelebrationTheme.muted, height: 1.4),
      ),
      const SizedBox(height: 20),
      ...children,
    ],
  );
}

class BookingSignIn extends StatelessWidget {
  const BookingSignIn({
    super.key,
    required this.action,
    required this.phoneStep,
  });
  final Widget action;
  final bool phoneStep;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PreparationProgress(PreparationStage.signIn, phoneStep: phoneStep),
      PreparationCard(
        title: 'Hoş geldin',
        description: 'Rezervasyona devam etmek için giriş yap.',
        children: [action],
      ),
    ],
  );
}

class _Invitation extends CustomPainter {
  const _Invitation();

  @override
  void paint(Canvas canvas, Size size) {
    final brush = Paint();
    canvas.save();
    canvas.translate(62, 45);
    canvas.rotate(-.13);
    canvas.drawPath(
      Path()
        ..moveTo(-37, -10)
        ..lineTo(0, -36)
        ..lineTo(37, -10)
        ..lineTo(37, 26)
        ..lineTo(-37, 26)
        ..close(),
      brush..color = CelebrationTheme.berry,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-29, -24, 58, 44),
        const Radius.circular(5),
      ),
      brush..color = CelebrationTheme.peach,
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, -1)
        ..cubicTo(-18, -11, -5, -19, 0, -13)
        ..cubicTo(5, -19, 18, -11, 0, -1),
      brush..color = CelebrationTheme.berry,
    );
    canvas.drawPath(
      Path()
        ..moveTo(-37, -10)
        ..lineTo(0, 10)
        ..lineTo(37, -10)
        ..lineTo(37, 28)
        ..lineTo(-37, 28)
        ..close(),
      brush..color = const Color(0xffed887d),
    );
    canvas.drawPath(
      Path()
        ..moveTo(-37, 28)
        ..lineTo(0, 4)
        ..lineTo(37, 28)
        ..close(),
      brush..color = const Color(0xfffcafa0),
    );
    canvas.restore();
    brush.color = const Color(0xffed9857);
    for (final (x, y, r) in [
      (14.0, 25.0, 9.0),
      (107.0, 13.0, 7.0),
      (114.0, 57.0, 5.0),
    ]) {
      canvas.drawPath(
        Path()
          ..moveTo(x, y - r)
          ..quadraticBezierTo(x, y, x + r, y)
          ..quadraticBezierTo(x, y, x, y + r)
          ..quadraticBezierTo(x, y, x - r, y)
          ..quadraticBezierTo(x, y, x, y - r),
        brush,
      );
    }
  }

  @override
  bool shouldRepaint(_Invitation oldDelegate) => false;
}
