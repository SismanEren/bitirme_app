import 'package:bitirme_app/design/celebration_theme.dart';
import 'package:bitirme_app/dev/booking_preparation_preview.dart';
import 'package:bitirme_app/features/auth/booking_account_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

void main() {
  testWidgets('service change preview can be declined and starts fresh', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: CelebrationTheme.light(),
        locale: const Locale('tr'),
        supportedLocales: const [Locale('tr')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const Scaffold(body: BookingPreparationPreviewEntry()),
      ),
    );
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    final demo = find.text('Hizmet değişimini dene');
    final photo = find.byKey(const ValueKey('photo'));
    final decoration = find.byKey(const ValueKey('decoration'));
    for (final accept in [false, true]) {
      await tap(demo);
      await tap(photo);
      expect(find.text('Toplam 2.400,00 TL'), findsOneWidget);
      await tap(decoration);
      expect(find.text('Fotoğraf artık sunulmuyor.'), findsOneWidget);
      expect(find.text('Toplam 2.000,00 TL'), findsOneWidget);
      await tap(find.text(accept ? 'Seçimi güncelle' : 'Vazgeç'));
      if (accept) {
        expect(photo, findsNothing);
        expect(tester.widget<CheckboxListTile>(decoration).value, isTrue);
        expect(find.text('Rezervasyona devam et'), findsNothing);
      } else {
        expect(demo.hitTestable(), findsOneWidget);
      }
    }
  });
  testWidgets(
    'local preparation preview uses example data and resets on exit',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: CelebrationTheme.light(),
          home: const Scaffold(body: BookingPreparationPreviewEntry()),
        ),
      );
      Future<void> tap(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('Rezervasyon hazırlığını önizle');
      expect(find.text('Google ile giriş yap'), findsNothing);
      await tap('Örnek hesapla devam et');
      await tap('Profili tamamla');
      expect(find.text('Deneme'), findsOneWidget);
      await tap('Örneğe devam et');
      expect(find.text('+12025550123'), findsOneWidget);
      await tap('Kod gönder');
      await tester.enterText(find.byType(TextField), '000000');
      await tap('Kodu doğrula');
      expect(
        find.text('Kod yanlış veya süresi dolmuş. Tekrar dene.'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), '123456');
      await tap('Kodu doğrula');
      expect(find.text('Onay özetini incele'), findsNothing);
      await tap('Önizlemeyi bitir');
      await tap('Rezervasyon hazırlığını önizle');
      await tap('Örnek hesapla devam et');
      expect(find.text('Profili tamamla'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('missing surname is shown before review is available', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BookingProfileStep(
            accountId: 'test',
            load: () async => (firstName: 'Deneme', lastName: ' '),
            openProfile: () async {},
            phoneDemo: null,
            serverReviewAvailable: true,
            onReview: (_) => fail('Incomplete profile'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Devam etmek için soyadını tamamla.'), findsOneWidget);
    expect(find.text('Onay özetini incele'), findsNothing);
  });
}
