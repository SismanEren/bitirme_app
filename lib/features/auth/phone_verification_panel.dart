import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../design/booking_components.dart';
import '../../design/celebration_theme.dart';
import '../../design/feedback_components.dart';
import 'data/phone_verification_gateway.dart';
import 'phone_verification_view_model.dart';

class PhoneVerificationPanel extends StatelessWidget {
  const PhoneVerificationPanel({
    super.key,
    required this.accountId,
    required this.gateway,
    required this.onReview,
    this.preview = false,
    this.previewNumber,
  });

  final String accountId;
  final PhoneVerificationGateway gateway;
  final ValueChanged<String> onReview;
  final bool preview;
  final String? previewNumber;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      key: ValueKey(accountId),
      create: (_) {
        final model = PhoneVerificationViewModel(gateway, accountId);
        unawaited(model.checkAccount());
        return model;
      },
      child: _PhoneForm(
        onReview: onReview,
        preview: preview,
        previewNumber: previewNumber,
      ),
    );
  }
}

class _PhoneForm extends StatefulWidget {
  const _PhoneForm({
    required this.onReview,
    required this.preview,
    required this.previewNumber,
  });

  final ValueChanged<String> onReview;
  final bool preview;
  final String? previewNumber;

  @override
  State<_PhoneForm> createState() => _PhoneFormState();
}

class _PhoneFormState extends State<_PhoneForm> {
  late final _phone = TextEditingController(text: widget.previewNumber);
  final _code = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final model = context.watch<PhoneVerificationViewModel>();
    final seconds = model.resendSeconds;
    final busy = model.busy;
    final confirmed = model.status == PhoneVerificationStatus.confirmed;
    void send() {
      FocusScope.of(context).unfocus();
      unawaited(model.send(_phone.text));
    }

    void verify() {
      FocusScope.of(context).unfocus();
      final input = _code.text;
      _code.clear();
      unawaited(model.verify(input));
    }

    return BookingPanel(
      children: [
        Row(
          children: [
            CircleAvatar(
              backgroundColor: confirmed
                  ? const Color(0xffe1efe7)
                  : CelebrationTheme.peach,
              foregroundColor: confirmed
                  ? CelebrationTheme.sage
                  : CelebrationTheme.berry,
              child: Icon(switch (model.status) {
                PhoneVerificationStatus.confirmed => Icons.check_rounded,
                PhoneVerificationStatus.code => Icons.sms_outlined,
                _ => Icons.phone_android_rounded,
              }),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Telefon doğrulaması',
                style: CelebrationTheme.heading.copyWith(
                  fontSize: 21,
                  letterSpacing: -.5,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (!widget.preview)
          const BookingLine(
            Icons.info_outline,
            'Emülatör denemesi • Kurgusal numara ve kod',
            tone: CelebrationTheme.amber,
          ),
        if (busy) const BookingLoading('Telefon durumu yükleniyor'),
        ...switch (model.status) {
          PhoneVerificationStatus.number => [
            Text(
              widget.preview
                  ? 'Örnek numara hazır. Bu denemede SMS gönderilmez.'
                  : 'Deneme numarasını ülke koduyla birlikte gir.',
              style: const TextStyle(color: CelebrationTheme.muted),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('phone-number'),
              controller: _phone,
              enabled: !busy,
              readOnly: widget.preview,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => send(),
              decoration: const InputDecoration(
                labelText: 'Telefon numarası',
                hintText: '+1 202 555 0123',
              ),
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: busy || seconds > 0 ? null : send,
              child: Text(
                seconds > 0 ? 'Kod gönder ($seconds sn)' : 'Kod gönder',
              ),
            ),
          ],
          PhoneVerificationStatus.code => [
            Text(
              'Sonu ${model.target!.substring(model.target!.length > 4 ? model.target!.length - 4 : 0)} ile biten numara için kodu gir.',
              style: const TextStyle(color: CelebrationTheme.muted),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('verification-code'),
              controller: _code,
              enabled: !busy,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(12),
              ],
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 21,
                letterSpacing: 3,
                fontWeight: FontWeight.w600,
              ),
              decoration: const InputDecoration(
                labelText: 'Doğrulama kodu',
                labelStyle: TextStyle(fontSize: 15, letterSpacing: 0),
              ),
              onSubmitted: (_) => verify(),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: busy ? null : verify,
              child: const Text('Kodu doğrula'),
            ),
            TextButton(
              onPressed: busy || seconds > 0 ? null : model.resend,
              child: Text(
                seconds > 0 ? 'Yeniden gönder ($seconds sn)' : 'Yeniden gönder',
              ),
            ),
          ],
          PhoneVerificationStatus.confirmed => [
            const BookingLine(
              Icons.verified_outlined,
              'Telefon kurgusal olarak doğrulandı.',
              tone: CelebrationTheme.sage,
              strong: true,
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: busy ? null : () => widget.onReview(model.target!),
              child: Text(
                widget.preview ? 'Önizlemeyi bitir' : 'Onay özetini incele',
              ),
            ),
          ],
          PhoneVerificationStatus.uncertain => [
            TextButton(
              onPressed: busy ? null : model.checkAccount,
              child: const Text('Telefon durumunu kontrol et'),
            ),
          ],
          PhoneVerificationStatus.blocked => const <Widget>[],
        },
        if (model.message case final message?)
          Semantics(
            liveRegion: true,
            child: BookingLine(
              Icons.info_outline,
              message,
              tone: CelebrationTheme.amber,
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }
}
