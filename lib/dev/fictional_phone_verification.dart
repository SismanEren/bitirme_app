import '../features/auth/data/phone_verification_gateway.dart';

class FictionalPhoneVerification implements PhoneVerificationGateway {
  static const sampleNumber = '+12025550123';
  static const sampleCode = '123456';

  final _pending = <String, String>{};
  final _verified = <String, String>{};

  @override
  Future<PhoneAccount> readAccount(String accountId) async =>
      (accountId: accountId, verifiedPhone: _verified[accountId]);

  @override
  Future<void> requestCode(
    String accountId,
    String phone, {
    required bool resend,
  }) async {
    if (phone != sampleNumber || (resend && _pending[accountId] != phone)) {
      throw PhoneVerificationProblem.unavailable;
    }
    _pending[accountId] = phone;
  }

  @override
  Future<void> verifyCode(String accountId, String phone, String code) async {
    if (_pending[accountId] != phone || code != sampleCode) {
      throw PhoneVerificationProblem.invalidCode;
    }
    _verified[accountId] = phone;
    _pending.remove(accountId);
  }
}
