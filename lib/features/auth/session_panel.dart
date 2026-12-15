import 'package:flutter/material.dart';

import '../../design/celebration_theme.dart';
import 'auth_session_controller.dart';
import 'preparation_components.dart';

class SessionPanel extends StatelessWidget {
  const SessionPanel({
    super.key,
    required this.controller,
    this.onOpenProfile,
    this.onOpenReservations,
    this.onOpenReservationOperations,
    this.buildVenueCalendarEntry,
    this.showSignOut = true,
    this.previewAction,
  });

  final bool showSignOut;
  final Widget? previewAction;

  final VoidCallback? onOpenProfile;
  final VoidCallback? onOpenReservations;
  final VoidCallback? onOpenReservationOperations;
  final Widget Function(String ownerId)? buildVenueCalendarEntry;

  final AuthSessionController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, child) {
        final message = switch (controller.status) {
          SessionStatus.signedOut => 'Oturum açık değil.',
          SessionStatus.signedIn => 'Oturum açık.',
          SessionStatus.restoring => 'Oturum doğrulanıyor…',
          SessionStatus.restoreUnconfirmed => 'Oturum henüz doğrulanamadı.',
          SessionStatus.signingOut => 'Çıkış yapılıyor…',
          SessionStatus.localCleanupFailed => 'Bu cihazdaki oturum silinemedi.',
          SessionStatus.serverSignOutUnconfirmed =>
            'Bu cihazda çıkış yapıldı. Sunucu sonucu doğrulanamadı.',
        };
        final signedIn = controller.status == SessionStatus.signedIn;
        final menu =
            onOpenProfile != null ||
            onOpenReservations != null ||
            onOpenReservationOperations != null ||
            buildVenueCalendarEntry != null;
        final login = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (controller.status != SessionStatus.signedOut ||
                (!menu && showSignOut))
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Semantics(
                  liveRegion: true,
                  child: Text(message, textAlign: TextAlign.center),
                ),
              ),
            if (controller.googleMessage case final googleMessage?)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    googleMessage,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: CelebrationTheme.muted),
                  ),
                ),
              ),
            if (controller.canStartGoogleSignIn)
              FilledButton(
                onPressed: controller.startGoogleSignIn,
                child: const Text('Google ile giriş yap'),
              ),
            if (controller.canCancelGoogleSignIn)
              TextButton(
                onPressed: controller.cancelGoogleSignIn,
                child: const Text('Girişi iptal et'),
              ),
          ],
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!signedIn && menu)
              PreparationCard(
                title: 'Hoş geldin',
                description:
                    'Rezervasyonlarını görmek ve yönetmek için giriş yap.',
                children: [login],
              )
            else if (!signedIn || !menu)
              login
            else if (controller.googleMessage case final notice?)
              Semantics(liveRegion: true, child: Text(notice)),
            if (signedIn && onOpenReservations != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _ReservationShortcut(onTap: onOpenReservations!),
              ),
            if (signedIn &&
                (onOpenProfile != null || onOpenReservationOperations != null))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _AccountShortcuts(
                  profile: onOpenProfile,
                  operations: onOpenReservationOperations,
                ),
              ),
            if (controller.signedInUserId case final ownerId?
                when buildVenueCalendarEntry != null)
              buildVenueCalendarEntry!(ownerId),
            ?previewAction,
            if (showSignOut && controller.canSignOut) ...[
              if (menu) const SizedBox(height: 4),
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: CelebrationTheme.muted,
                ),
                onPressed: controller.signOut,
                icon: const Icon(Icons.logout_rounded, size: 18),
                label: Text(
                  controller.status == SessionStatus.localCleanupFailed
                      ? 'Tekrar dene'
                      : 'Çıkış yap',
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _ReservationShortcut extends StatelessWidget {
  const _ReservationShortcut({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: CelebrationTheme.berry,
    borderRadius: BorderRadius.circular(22),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 12, 16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Rezervasyonlarım',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.4,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Icon(Icons.east_rounded, color: Colors.white, size: 23),
                ],
              ),
            ),
            if (MediaQuery.textScalerOf(context).scale(19) < 24 &&
                MediaQuery.sizeOf(context).width >= 340)
              const CustomPaint(size: Size(86, 68), painter: _TicketArt()),
          ],
        ),
      ),
    ),
  );
}

class _TicketArt extends CustomPainter {
  const _TicketArt();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..isAntiAlias = true;
    canvas.save();
    canvas.translate(43, 34);
    canvas.rotate(-.25);
    final ticket = Path.combine(
      PathOperation.difference,
      Path()..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(-33, -20, 66, 40),
          const Radius.circular(7),
        ),
      ),
      Path()
        ..addOval(Rect.fromCircle(center: const Offset(13, -20), radius: 4))
        ..addOval(Rect.fromCircle(center: const Offset(13, 20), radius: 4)),
    );
    canvas.drawPath(
      ticket.shift(const Offset(-3, 5)),
      paint..color = const Color(0xFFEC897F),
    );
    canvas.drawPath(ticket, paint..color = CelebrationTheme.peach);
    paint
      ..color = CelebrationTheme.berry
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    for (double y = -12; y < 13; y += 6) {
      canvas.drawLine(Offset(13, y), Offset(13, y + 2), paint);
    }
    canvas.drawPath(
      Path()
        ..moveTo(-10, 9)
        ..cubicTo(-26, -1, -16, -13, -10, -6)
        ..cubicTo(-4, -13, 6, -1, -10, 9),
      paint,
    );
    canvas.restore();
    paint.color = const Color(0xffffd88d);
    for (final (x, y, r) in [
      (8.0, 15.0, 6.0),
      (76.0, 55.0, 8.0),
      (21.0, 5.0, 3.5),
    ]) {
      canvas.drawPath(
        Path()
          ..moveTo(x, y - r)
          ..quadraticBezierTo(x, y, x + r, y)
          ..quadraticBezierTo(x, y, x, y + r)
          ..quadraticBezierTo(x, y, x - r, y)
          ..quadraticBezierTo(x, y, x, y - r),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TicketArt oldDelegate) => false;
}

class _AccountShortcuts extends StatelessWidget {
  const _AccountShortcuts({this.profile, this.operations});
  final VoidCallback? profile;
  final VoidCallback? operations;

  @override
  Widget build(BuildContext context) {
    final links = [
      if (profile case final action?)
        _AccountTile(
          label: 'Profilim',
          icon: Icons.person_outline_rounded,
          background: CelebrationTheme.peach,
          tone: CelebrationTheme.berry,
          onTap: action,
        ),
      if (operations case final action?)
        Tooltip(
          message: 'Rezervasyon işlemlerim',
          child: _AccountTile(
            label: 'İşlemlerim',
            icon: Icons.history_rounded,
            background: const Color(0xFFE1EFE7),
            tone: CelebrationTheme.sage,
            onTap: action,
          ),
        ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        if (links.length == 1) return links.single;
        if (box.maxWidth <
            2 * MediaQuery.textScalerOf(context).scale(102) + 76) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [links.first, const SizedBox(height: 10), links.last],
          );
        }
        return Row(
          children: [
            Expanded(child: links.first),
            const SizedBox(width: 12),
            Expanded(child: links.last),
          ],
        );
      },
    );
  }
}

class _AccountTile extends StatelessWidget {
  const _AccountTile({
    required this.icon,
    required this.label,
    required this.background,
    required this.tone,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final Color background;
  final Color tone;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: background,
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Icon(icon, color: tone, size: 25),
                Icon(Icons.north_east_rounded, color: tone, size: 17),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              label,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: CelebrationTheme.ink,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
