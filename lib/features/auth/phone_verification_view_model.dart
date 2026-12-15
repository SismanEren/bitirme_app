import 'dart:async';

import 'package:flutter/foundation.dart';

import 'data/phone_verification_gateway.dart';

enum PhoneVerificationStatus { number, code, confirmed, uncertain, blocked }

class PhoneVerificationViewModel extends ChangeNotifier {
  PhoneVerificationViewModel(this._gateway, this._accountId);

  static final _internationalPhone = RegExp(r'^\+[1-9][0-9]{1,14}$');
  static final _localPhone = RegExp(r'^0?[1-9][0-9]{9}$');
  static final _numberSeparators = RegExp(r'[\s()-]');
  static final _codePattern = RegExp(r'^[0-9]+$');
  static const _timeout = Duration(seconds: 10);

  final PhoneVerificationGateway _gateway;
  final String _accountId;
  PhoneVerificationStatus _status = PhoneVerificationStatus.number;
  String? _target;
  String? _message;
  bool _busy = false;
  bool _disposed = false;
  int _resendSeconds = 0;
  Timer? _resendTimer;

  PhoneVerificationStatus get status => _status;
  String? get target => _target;
  String? get message => _message;
  bool get busy => _busy;
  int get resendSeconds => _resendSeconds;

  Future<void> checkAccount() => _run(() async {
    try {
      final account = await _gateway.readAccount(_accountId).timeout(_timeout);
      if (_disposed) return;
      _applyAccount(account);
    } catch (_) {
      if (_disposed) return;
      _status = PhoneVerificationStatus.uncertain;
      _message = 'Telefon durumu kontrol edilemedi.';
    }
  });

  Future<void> send(String input) async {
    if (_disposed ||
        _busy ||
        _resendSeconds > 0 ||
        _status != PhoneVerificationStatus.number) {
      return;
    }
    final compact = input.trim().replaceAll(_numberSeparators, '');
    final phone = _localPhone.hasMatch(compact)
        ? '+90${compact.startsWith('0') ? compact.substring(1) : compact}'
        : compact;
    if (!_internationalPhone.hasMatch(phone)) {
      _message = 'Numarayı ülke koduyla gir. Örnek +1 202 555 0123.';
      notifyListeners();
      return;
    }

    _target = phone;
    await _requestCode(resend: false);
  }

  Future<void> resend() async {
    if (_status != PhoneVerificationStatus.code || _resendSeconds > 0) return;
    await _requestCode(resend: true);
  }

  Future<void> _requestCode({required bool resend}) => _run(() async {
    final phone = _target!;
    _startCooldown();
    try {
      await _gateway
          .requestCode(_accountId, phone, resend: resend)
          .timeout(_timeout);
      if (_disposed) return;
      _status = PhoneVerificationStatus.code;
      _message = null;
    } on PhoneVerificationProblem {
      if (_disposed) return;
      _status = resend
          ? PhoneVerificationStatus.code
          : PhoneVerificationStatus.number;
      _message = 'Kod isteği tamamlanamadı. Biraz sonra tekrar dene.';
    } catch (_) {
      if (_disposed) return;
      await _checkUncertainResult('Kod isteğinin sonucu doğrulanamadı.');
    }
  });

  Future<void> verify(String input) async {
    if (_disposed || _busy || _status != PhoneVerificationStatus.code) return;
    final code = input.trim();
    if (!_codePattern.hasMatch(code)) {
      _message = 'Doğrulama kodunu rakamlarla gir.';
      notifyListeners();
      return;
    }

    await _run(() async {
      try {
        await _gateway.verifyCode(_accountId, _target!, code).timeout(_timeout);
      } on PhoneVerificationProblem catch (error) {
        if (_disposed) return;
        _message = error == PhoneVerificationProblem.invalidCode
            ? 'Kod yanlış veya süresi dolmuş. Tekrar dene.'
            : 'Kod kontrol edilemedi. Biraz sonra tekrar dene.';
        return;
      } catch (_) {
        if (_disposed) return;
        await _checkUncertainResult('Kodun sonucu doğrulanamadı.');
        return;
      }
      if (_disposed) return;
      await _checkUncertainResult('Hesabın etkin telefonu henüz doğrulanmadı.');
    });
  }

  Future<void> _checkUncertainResult(String message) async {
    _status = PhoneVerificationStatus.uncertain;
    _message = message;
    notifyListeners();
    try {
      final account = await _gateway.readAccount(_accountId).timeout(_timeout);
      if (_disposed) return;
      _applyAccount(account, fallbackMessage: message);
    } catch (_) {
      // A fresh read is required before showing confirmed or resending.
    }
  }

  void _applyAccount(PhoneAccount account, {String? fallbackMessage}) {
    if (account.accountId != _accountId) {
      _status = PhoneVerificationStatus.blocked;
      _message = 'Oturum değişti. Telefon doğrulamasını yeniden aç.';
      return;
    }
    final verifiedPhone = account.verifiedPhone;
    if (verifiedPhone != null &&
        (_target == null || _target == verifiedPhone)) {
      _target = verifiedPhone;
      _status = PhoneVerificationStatus.confirmed;
      _message = null;
    } else if (_target != null) {
      _status = PhoneVerificationStatus.code;
      _message = fallbackMessage;
    } else {
      _status = PhoneVerificationStatus.number;
      _message = null;
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || _disposed || _status == PhoneVerificationStatus.blocked) {
      return;
    }
    _busy = true;
    notifyListeners();
    try {
      await action();
    } finally {
      if (!_disposed) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  void _startCooldown() {
    _resendTimer?.cancel();
    _resendSeconds = 60;
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _resendSeconds--;
      if (_resendSeconds == 0) timer.cancel();
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _resendTimer?.cancel();
    super.dispose();
  }
}
