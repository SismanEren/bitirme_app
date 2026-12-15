import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/booking_components.dart';
import '../../design/celebration_theme.dart';
import '../../design/feedback_components.dart';
import 'auth_session_controller.dart';
import 'data/profile_repository.dart';

class AccountProfileScreen extends StatelessWidget {
  const AccountProfileScreen({
    super.key,
    required this.controller,
    required this.repository,
  });

  final AuthSessionController controller;
  final ProfileRepository repository;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final accountId = controller.signedInUserId;
        if (accountId == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Profilim')),
            body: const Center(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Text('Profilini görmek için giriş yap.'),
              ),
            ),
          );
        }
        return ProfileScreen(
          key: ValueKey(accountId),
          load: () => repository.load(accountId),
          save: (firstName, lastName) =>
              repository.save(accountId, firstName, lastName),
          suggestedName: controller.suggestedProfileName,
        );
      },
    );
  }
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.load,
    required this.save,
    this.suggestedName,
    this.preview = false,
  });

  final Future<ProfileName> Function() load;
  final Future<ProfileName> Function(String firstName, String lastName) save;
  final ProfileName? suggestedName;
  final bool preview;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  static final _controlCharacters = RegExp(r'[\u0000-\u001F\u007F-\u009F]');
  static const _saved = 'Profil kaydedildi.';
  static const _requestTimeout = Duration(seconds: 10);

  final _form = GlobalKey<FormState>();
  final _firstName = TextEditingController();
  final _lastName = TextEditingController();

  bool _loading = true;
  bool _loadFailed = false;
  bool _saving = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_loadFailed) {
      setState(() {
        _loading = true;
        _loadFailed = false;
      });
    }
    try {
      final name = await widget.load().timeout(_requestTimeout);
      if (!mounted) return;
      final suggestion = name.firstName == null && name.lastName == null
          ? widget.suggestedName
          : null;
      _firstName.text = name.firstName ?? suggestion?.firstName ?? '';
      _lastName.text = name.lastName ?? suggestion?.lastName ?? '';
      setState(() => _loading = false);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  String? _validateName(String? input) {
    final name = input?.trim() ?? '';
    if (name.isEmpty) return 'Bu alan gerekli.';
    if (name.runes.length > 80 || _controlCharacters.hasMatch(name)) {
      return 'En fazla 80 karakterlik geçerli bir ad gir.';
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      final name = await widget
          .save(_firstName.text.trim(), _lastName.text.trim())
          .timeout(_requestTimeout);
      if (!mounted) return;
      _firstName.text = name.firstName ?? '';
      _lastName.text = name.lastName ?? '';
      if (widget.preview) {
        Navigator.pop(context);
        return;
      }
      setState(() => _message = _saved);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _message = 'Kayıt sonucu doğrulanamadı. Tekrar deneyebilirsin.';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Profilim')),
      body: SafeArea(
        child: _loading
            ? const Center(child: BookingLoading('Profil yükleniyor…'))
            : _loadFailed
            ? CenteredNotice('Profil yüklenemedi.', onRetry: _load)
            : Form(
                key: _form,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    BookingPanel(
                      children: [
                        Row(
                          children: [
                            const CircleAvatar(
                              backgroundColor: CelebrationTheme.peach,
                              foregroundColor: CelebrationTheme.berry,
                              child: Icon(Icons.badge_outlined),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Adın ve soyadın',
                                style: CelebrationTheme.heading.copyWith(
                                  fontSize: 23,
                                  letterSpacing: -.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          widget.preview
                              ? 'Önizleme için örnek adı kullanabilirsin. Hesabına kaydedilmez.'
                              : 'Rezervasyonlarında görünecek adı ve soyadı gir.',
                          style: const TextStyle(color: CelebrationTheme.muted),
                        ),
                        const SizedBox(height: 20),
                        TextFormField(
                          controller: _firstName,
                          autofillHints: widget.preview
                              ? null
                              : const [AutofillHints.givenName],
                          enabled: !_saving,
                          textCapitalization: TextCapitalization.words,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Ad',
                            errorMaxLines: 3,
                          ),
                          validator: _validateName,
                          onChanged: (_) => _clearMessage(),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _lastName,
                          autofillHints: widget.preview
                              ? null
                              : const [AutofillHints.familyName],
                          enabled: !_saving,
                          textCapitalization: TextCapitalization.words,
                          textInputAction: TextInputAction.done,
                          decoration: const InputDecoration(
                            labelText: 'Soyad',
                            errorMaxLines: 3,
                          ),
                          validator: _validateName,
                          onChanged: (_) => _clearMessage(),
                          onFieldSubmitted: (_) => _save(),
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _saving ? null : _save,
                          child: Text(
                            _saving
                                ? 'Kaydediliyor…'
                                : widget.preview
                                ? 'Örneğe devam et'
                                : 'Kaydet',
                          ),
                        ),
                        if (_message case final message?)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Semantics(
                              liveRegion: true,
                              child: BookingLine(
                                message == _saved
                                    ? Icons.check_circle_outline
                                    : Icons.info_outline,
                                message,
                                tone: message == _saved
                                    ? CelebrationTheme.sage
                                    : CelebrationTheme.amber,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  void _clearMessage() {
    if (_message != null) setState(() => _message = null);
  }

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    super.dispose();
  }
}
