import 'package:flutter/material.dart';

abstract final class CelebrationTheme {
  static const berry = Color(0xFFAE3549);
  static const cream = Color(0xFFFFFAF5);
  static const peach = Color(0xFFFFE9E0);
  static const ink = Color(0xFF391E28);
  static const muted = Color(0xFF775F63);
  static const line = Color(0xFFECDeda);
  static const sage = Color(0xFF276355);
  static const amber = Color(0xFF934010);

  static const heading = TextStyle(
    fontFamily: 'serif',
    fontSize: 31,
    height: 1.16,
    color: ink,
    fontWeight: FontWeight.w400,
    letterSpacing: -1.1,
  );

  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: berry,
      primary: berry,
      onPrimary: Colors.white,
      surface: cream,
      onSurface: ink,
      onSurfaceVariant: muted,
      surfaceContainerLow: const Color(0xFFF9EEE8),
      primaryContainer: peach,
      onPrimaryContainer: ink,
      secondaryContainer: peach,
      onSecondaryContainer: ink,
      outlineVariant: line,
    );
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: cream,
      appBarTheme: AppBarTheme(
        backgroundColor: cream,
        foregroundColor: ink,
        scrolledUnderElevation: 0,
        titleTextStyle: heading.copyWith(fontSize: 22, letterSpacing: -0.5),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: ink,
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          height: 1.4,
        ),
        actionTextColor: peach,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: Colors.white,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: line),
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 46),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: Color(0xFFB79993)),
        ),
      ),
      dividerTheme: const DividerThemeData(color: line, thickness: 1),
    );
  }
}

/// Decorative ribbon from the approved birthday header.
class CelebrationRibbon extends CustomPainter {
  const CelebrationRibbon();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100, size.height / 86);
    final pen = Paint()
      ..color = CelebrationTheme.berry
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3.5;
    canvas.drawPath(
      Path()
        ..moveTo(10, 69)
        ..cubicTo(32, 64, 52, 27, 27, 32)
        ..cubicTo(3, 37, 39, 67, 60, 32)
        ..cubicTo(81, -3, 33, 4, 46, 36)
        ..cubicTo(53, 52, 69, 47, 78, 65),
      pen,
    );
    pen.color = const Color(0xFFE78C80);
    canvas.drawPath(
      Path()
        ..moveTo(15, 13)
        ..relativeLineTo(6, 8)
        ..moveTo(31, 9)
        ..relativeLineTo(-1, 8)
        ..moveTo(84, 49)
        ..relativeLineTo(6, -2)
        ..moveTo(56, 60)
        ..relativeLineTo(4, 9),
      pen,
    );
    pen
      ..style = PaintingStyle.fill
      ..color = const Color(0xFFED9857);
    void sparkle(double x, double y, double r) {
      canvas.drawPath(
        Path()
          ..moveTo(x, y - r)
          ..quadraticBezierTo(x, y, x + r, y)
          ..quadraticBezierTo(x, y, x, y + r)
          ..quadraticBezierTo(x, y, x - r, y)
          ..quadraticBezierTo(x, y, x, y - r),
        pen,
      );
    }

    sparkle(78, 25, 16);
    sparkle(41, 67, 10);
    canvas.drawCircle(const Offset(8, 48), 3, pen);
    canvas.drawCircle(
      const Offset(88, 70),
      2.4,
      pen..color = CelebrationTheme.berry,
    );
  }

  @override
  bool shouldRepaint(CelebrationRibbon oldDelegate) => false;
}
