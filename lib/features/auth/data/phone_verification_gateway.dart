typedef PhoneAccount = ({String accountId, String? verifiedPhone});

enum PhoneVerificationProblem implements Exception { invalidCode, unavailable }

abstract interface class PhoneVerificationGateway {
  Future<PhoneAccount> readAccount(String accountId);

  Future<void> requestCode(
    String accountId,
    String phone, {
    required bool resend,
  });

  Future<void> verifyCode(String accountId, String phone, String code);
}
