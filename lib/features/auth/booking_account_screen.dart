import 'package:flutter/material.dart';

import '../../design/booking_components.dart';
import '../../design/celebration_theme.dart';
import '../../design/feedback_components.dart';
import 'auth_session_controller.dart';
import 'data/phone_verification_gateway.dart';
import 'data/profile_repository.dart';
import 'phone_verification_panel.dart';
import 'session_panel.dart';
import 'preparation_components.dart';

typedef BookingReviewContact = ({
  String accountId,
  ({String fullName, String phone})? demoContact,
});

class BookingAccountScreen extends StatelessWidget {
  const BookingAccountScreen({
    super.key,
    required this.controller,
    required this.repository,
    required this.openProfile,
    this.phoneDemo,
    this.selectionSummary,
    this.serverReviewAvailable = false,
  });

  final Widget? selectionSummary;
  final AuthSessionController controller;
  final ProfileRepository repository;
  final Future<void> Function() openProfile;
  final PhoneVerificationGateway? phoneDemo;
  final bool serverReviewAvailable;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Rezervasyon hazırlığı')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final accountId = controller.signedInUserId;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                ?selectionSummary,
                if (accountId == null)
                  BookingSignIn(
                    phoneStep: phoneDemo != null,
                    action: SessionPanel(
                      controller: controller,
                      showSignOut: false,
                    ),
                  )
                else
                  BookingProfileStep(
                    key: ValueKey(accountId),
                    load: () => repository.load(accountId),
                    openProfile: openProfile,
                    phoneDemo: phoneDemo,
                    serverReviewAvailable: serverReviewAvailable,
                    accountId: accountId,
                    onReview: (contact) {
                      if (controller.signedInUserId == contact.accountId) {
                        Navigator.of(context).pop(contact);
                      }
                    },
                  ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Seçime dön'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class BookingProfileStep extends StatefulWidget {
  const BookingProfileStep({
    super.key,
    required this.load,
    required this.openProfile,
    required this.accountId,
    required this.phoneDemo,
    required this.onReview,
    required this.serverReviewAvailable,
    this.preview = false,
    this.previewNumber,
  });

  final String accountId;
  final bool preview;
  final String? previewNumber;

  final Future<ProfileName> Function() load;
  final Future<void> Function() openProfile;
  final PhoneVerificationGateway? phoneDemo;
  final ValueChanged<BookingReviewContact> onReview;
  final bool serverReviewAvailable;

  @override
  State<BookingProfileStep> createState() => _BookingProfileStepState();
}

class _BookingProfileStepState extends State<BookingProfileStep> {
  late Future<ProfileName> _pending = _load();
  bool _openingProfile = false;

  Future<ProfileName> _load() =>
      widget.load().timeout(const Duration(seconds: 10));

  void _refresh() {
    final pending = _load();
    setState(() {
      _pending = pending;
    });
  }

  Future<void> _editProfile() async {
    if (_openingProfile) return;
    _openingProfile = true;
    try {
      await widget.openProfile();
      if (mounted) _refresh();
    } finally {
      _openingProfile = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ProfileName>(
      future: _pending,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const BookingLoading('Profil kontrol ediliyor');
        }
        final profile = snapshot.data;
        if (profile == null) {
          return BookingNotice(
            'Profil bilgileri kontrol edilemedi.',
            onRetry: _refresh,
          );
        }
        final first = profile.firstName?.trim() ?? '';
        final last = profile.lastName?.trim() ?? '';
        final demo = widget.phoneDemo;
        final complete = first.isNotEmpty && last.isNotEmpty;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PreparationProgress(
              complete ? PreparationStage.contact : PreparationStage.profile,
              phoneStep: demo != null,
            ),
            if (!complete)
              PreparationCard(
                icon: Icons.edit_note_rounded,
                title: 'Rezervasyon kimin adına?',
                description: first.isNotEmpty
                    ? 'Devam etmek için soyadını tamamla.'
                    : last.isNotEmpty
                    ? 'Devam etmek için adını tamamla.'
                    : 'Devam etmek için adını ve soyadını tamamla.',
                children: [
                  FilledButton(
                    onPressed: _editProfile,
                    child: const Text('Profili tamamla'),
                  ),
                ],
              )
            else if (demo != null)
              PhoneVerificationPanel(
                accountId: widget.accountId,
                gateway: demo,
                preview: widget.preview,
                previewNumber: widget.previewNumber,
                onReview: (phone) => widget.onReview((
                  accountId: widget.accountId,
                  demoContact: (fullName: '$first $last', phone: phone),
                )),
              )
            else if (widget.serverReviewAvailable)
              PreparationCard(
                icon: Icons.badge_outlined,
                title: 'Rezervasyon sahibi',
                description: 'İletişim bilgilerini, toplam ücreti ve iptal koşullarını onay özetinde kontrol edebilirsin.',
                children: [
                  Material(
                    color: const Color(0xffe1efe7),
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: _editProfile,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.person_outline_rounded,
                              color: CelebrationTheme.sage,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '$first $last',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const Icon(
                              Icons.edit_outlined,
                              size: 18,
                              semanticLabel: 'Profili düzenle',
                              color: CelebrationTheme.sage,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => widget.onReview((
                      accountId: widget.accountId,
                      demoContact: null,
                    )),
                    child: const Text(
                      'Onay özetini incele',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              )
            else
              const BookingPanel(
                children: [
                  BookingLine(
                    Icons.phone_outlined,
                    'Ad ve soyad hazır. Sonraki adım telefon doğrulaması.',
                  ),
                ],
              ),
          ],
        );
      },
    );
  }
}
