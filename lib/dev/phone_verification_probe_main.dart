import 'package:flutter/foundation.dart';

import '../main.dart' as app;
import 'fictional_phone_verification.dart';

Future<void> main() {
  if (!kDebugMode) {
    throw UnsupportedError(
      'The phone verification probe requires a debug build.',
    );
  }
  return app.startBitirmeApp(phoneDemo: FictionalPhoneVerification());
}
