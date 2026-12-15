import 'package:flutter/material.dart';

import '../design/celebration_theme.dart';
import '../features/auth/booking_account_screen.dart';
import '../features/auth/data/profile_repository.dart';
import '../features/auth/preparation_components.dart';
import '../features/auth/profile_screen.dart';
import 'fictional_phone_verification.dart';

/// Local design walkthrough. No account, reservation or server dependencies.
class BookingPreparationPreviewEntry extends StatelessWidget {
  const BookingPreparationPreviewEntry({super.key});
  @override
  Widget build(BuildContext context) => TextButton.icon(
    icon: const Icon(Icons.preview_outlined, size: 20),
    label: const Text(
      'Rezervasyon hazırlığını önizle',
      textAlign: TextAlign.center,
    ),
    onPressed: () => Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const _PreparationPreview()),
    ),
  );
}

class _PreparationPreview extends StatefulWidget {
  const _PreparationPreview();
  @override
  State<_PreparationPreview> createState() => _PreparationPreviewState();
}

class _PreparationPreviewState extends State<_PreparationPreview> {
  final _phone = FictionalPhoneVerification();
  ProfileName _name = (firstName: null, lastName: null);
  bool _started = false;

  Future<void> _openProfile() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => ProfileScreen(
        load: () async => _name,
        suggestedName: (firstName: 'Deneme', lastName: 'Kullanıcı'),
        save: (first, last) async => _name = (firstName: first, lastName: last),
        preview: true,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Rezervasyon hazırlığı')),
    body: SafeArea(
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text(
            _name.firstName == null
                ? 'Önizleme · Gerçek hesabın değişmez.'
                : 'Önizleme · Deneme kodu ${FictionalPhoneVerification.sampleCode}',
            style: const TextStyle(
              color: CelebrationTheme.amber,
              fontWeight: FontWeight.w500,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          if (!_started)
            BookingSignIn(
              phoneStep: true,
              action: FilledButton(
                onPressed: () => setState(() => _started = true),
                child: const Text(
                  'Örnek hesapla devam et',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          else
            BookingProfileStep(
              load: () async => _name,
              openProfile: () async {
                await _openProfile();
                if (mounted) setState(() {});
              },
              accountId: 'local-preview',
              phoneDemo: _phone,
              serverReviewAvailable: false,
              preview: true,
              previewNumber: FictionalPhoneVerification.sampleNumber,
              onReview: (_) => Navigator.pop(context),
            ),
        ],
      ),
    ),
  );
}
