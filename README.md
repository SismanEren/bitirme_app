# İzmit’te mekân arama ve rezervasyon

Android için Flutter ile geliştirilen bitirme projesi. Kullanıcı İzmit’teki kurgusal mekânları kişi sayısı, tarih, saat, bütçe ve hizmetlere göre arayabilir. İsterse planını Türkçe anlatıp önerilen filtreleri düzenleyebilir. Arama kullanıcının onayıyla başlar.

## Kodu incelemek için

| Konu | Başlangıç noktası |
| --- | --- |
| Uygulama başlangıcı, oturum ve yönlendirme | [lib/main.dart](lib/main.dart) |
| Mekân kataloğu, müsaitlik, fiyat ve işletme takvimi | [lib/features/venues](lib/features/venues) |
| Google ile giriş, profil ve oturum saklama | [lib/features/auth](lib/features/auth) |
| Rezervasyon özeti, kesinleştirme, iptal ve değerlendirme | [lib/features/reservations](lib/features/reservations) |
| Veritabanı tabloları, erişim kuralları ve sorgular | [supabase/migrations](supabase/migrations) |
| Cihazda çalışan kurallar ve Gemini yanıtlarının kontrolü | [Yerel ayrıştırıcı](lib/features/venues/data/local_search_draft.dart) · [Sunucu işlevi](supabase/functions/venue-search-draft) |
| Deneme ekranları ve otomatik testler | [lib/dev](lib/dev) · [test](test) · [Sunucu testleri](supabase/tests) |

## Yerel kontroller

Geliştirme ortamı Flutter 3.47.9, Dart 3.13.7 ve Android SDK kullanıyor. Proje kökünde aşağıdaki komutlarla Flutter testlerini çalıştırabilirsiniz. Bu kontroller için Supabase veya Gemini anahtarı gerekmez.

```powershell
flutter pub get
flutter analyze
flutter test
```

Gemini yanıtlarını örnek verilerle sınayan testler Node.js 24 ile çalışır.

```powershell
node --test supabase/tests/gemini_search.test.mjs
```

## Android uygulamasını çalıştırma

1. Android emülatörünü açın veya USB hata ayıklaması etkin bir telefon bağlayın. `flutter devices` ile cihazı kontrol edin.
2. Tam katalog için yapılandırılmış bir Supabase test projesi gerekir. Yeni ve ayrı bir test ortamında [SQL dosyalarını](supabase/migrations) dosya adı sırasıyla uygulayın. [Örnek katalog](supabase/seed.sql) 10 kurgusal mekân içerir. Tarihli aramalar için örnek müsaitlik ve ücret verilerini de hazırlayın. [Yerel test yönergelerindeki](supabase/tests/README.md) geçici kimlik doğrulama altyapısını barındırılan projede çalıştırmayın.
3. Aşağıdaki komutta proje adresini ve o projeye ait yayımlanabilir istemci anahtarını değiştirin. Birden fazla cihaz varsa `flutter run` sonrasına `-d CIHAZ_KIMLIGI` ekleyin.

```powershell
flutter run --dart-define=SUPABASE_URL=https://PROJE_KIMLIGI.supabase.co --dart-define=SUPABASE_PUBLISHABLE_KEY=sb_publishable_ORNEK
```

Bağlantı bilgileri olmadan `flutter run` temel deneme ekranını açar. Google ile giriş için sağlayıcı ve uygulamaya dönüş adresi ayrıca yapılandırılır. [Akıllı arama](lib/features/venues/smart_search_screen.dart) normal Android sürümünde ana sayfadan ve filtrelerden açılır. Gemini için ek derleme ayarı gerekmez. [Sunucu kurulumu ve örnek akış](supabase/tests/gemini_pilot.md).

1. **Yapay zekâ ile ara** seçeneğini açın. Gerekirse aynı ekranda Google ile giriş yapın. Kişisel bilgi içermeyen kurgusal bir plan yazın.
2. **Gemini ile hazırla** seçeneğinden sonra gönderimi onaylayın. Giriş yapmak metni göndermez. Giriş yapmadan veya bağlantı sorunu yaşarsanız aynı metinle **Cihazda** seçeneğini kullanabilirsiniz. Cihazdaki kurallar Gemini çağrısı yapmaz.
3. Taslağı inceleyin ve **Filtrelere aktar** seçeneğiyle düzenleyin. **Uygula** ile katalog aramasını başlatın.

## Test ortamının sınırları

- Gemini anahtarı ve Twilio kimlik bilgileri sunucuda kalır. Supabase yönetici anahtarını uygulamaya veya Git’e eklemeyin.
- Telefon doğrulama ve gerçek SMS denemeleri [ayrı test betiklerinde](supabase/tests) yer alır. Canlı denemeleri yalnızca ayrılmış test hesabı ile çalıştırın. `run_live_phone_binding_probe.mjs` yayımlanabilir anahtarı `SUPABASE_PUBLISHABLE_KEY` ortam değişkeninden okur.
- AK-36 akıllı arama taslağının doğruluğunu, AK-37 normal arama sonuçlarının gösterim süresini ölçer. Bu ekranlar geliştirme sürümüne özeldir. [100 cümlelik karşılaştırma ve dışa aktarma](supabase/tests/paired_100.md) · [Önceki AK-36 yöntemi](supabase/tests/ak36_v2.md) · [AK-37 örnekleri](lib/dev/ak37_run.dart)
- [Temsili mekân fotoğrafları ve kaynakları](assets/demo_venues.md)
