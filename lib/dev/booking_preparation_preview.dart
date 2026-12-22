import 'package:flutter/material.dart';

import '../design/booking_components.dart';
import '../design/celebration_theme.dart';
import '../features/reservations/quote_approval.dart';
import '../features/venues/venue_format.dart';
import '../features/auth/booking_account_screen.dart';
import '../features/auth/data/profile_repository.dart';
import '../features/auth/preparation_components.dart';
import '../features/auth/profile_screen.dart';
import 'fictional_phone_verification.dart';
import 'service_change_preview.dart';

/// Local design walkthrough. No account, reservation or server dependencies.
class BookingPreparationPreviewEntry extends StatelessWidget {
  const BookingPreparationPreviewEntry({super.key});
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const ServiceChangePreview(),
      TextButton.icon(
        icon: const Icon(Icons.price_change_outlined, size: 20),
        label: const Text('Fiyat değişimini dene'),
        onPressed: () => Navigator.of(
          context,
        ).push<void>(MaterialPageRoute(builder: (_) => const _PricePreview())),
      ),
      TextButton.icon(
        icon: const Icon(Icons.preview_outlined, size: 20),
        label: const Text(
          'Rezervasyon hazırlığını önizle',
          textAlign: TextAlign.center,
        ),
        onPressed: () => Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => const _PreparationPreview()),
        ),
      ),
    ],
  );
}

// These examples only exercise the approval UI. No reservation is submitted.
class _PricePreview extends StatefulWidget {
  const _PricePreview();

  @override
  State<_PricePreview> createState() => _PricePreviewState();
}

class _PricePreviewState extends State<_PricePreview> {
  static const previous = 480000;
  int total = 500000;
  bool done = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Fiyat değişimi')),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 6, 18, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const BookingLine(
              Icons.science_outlined,
              'Örnek tutarlar · Gerçek rezervasyon oluşturulmaz.',
              tone: CelebrationTheme.amber,
            ),
            const SizedBox(height: 16),
            Text(
              'Kâğıt Uçak Salonu',
              style: CelebrationTheme.heading.copyWith(fontSize: 26),
            ),
            const SizedBox(height: 6),
            const Text(
              'Seçim sırasında toplam 4.800,00 TL idi. Onay ekranında hangi durumu görmek istersin?',
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (label, amount) in const [
                  ('Artış', 500000),
                  ('Düşüş', 460000),
                  ('Aynı fiyat', previous),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: total == amount,
                    onSelected: (selected) {
                      if (selected) {
                        setState(() {
                          total = amount;
                          done = false;
                        });
                      }
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            if (done)
              BookingPanel(
                children: [
                  BookingLine(
                    Icons.check_circle_outline,
                    '${formatVenuePrice(context, total)} onaylandı. Rezervasyon oluşturulmadı.',
                    tone: CelebrationTheme.sage,
                    strong: true,
                  ),
                  TextButton(
                    onPressed: () => setState(() => done = false),
                    child: const Text('Tekrar dene'),
                  ),
                ],
              )
            else ...[
              if (total == previous) ...[
                BookingPanel(
                  children: [
                    BookingTotal(formatVenuePrice(context, total)),
                    const BookingLine(
                      Icons.check_circle_outline,
                      'Tutar değişmedi.',
                      tone: CelebrationTheme.sage,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              QuoteApproval(
                previousKurus: previous,
                totalKurus: total,
                cannotCancel: false,
                actionLabel: 'Onayı dene',
                onConfirm: (_, _) => setState(() => done = true),
              ),
            ],
          ],
        ),
      ),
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
