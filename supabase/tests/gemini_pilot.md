# Gemini ile akıllı mekân araması

Android kataloğu · Normal kullanıcı akışı ve ayrı ölçüm araçları

## Kurulum

- Bu test projesinde `gemini_pilot_limits` ve `venue-search-draft` yayında. İşlevin JWT doğrulamasını açık tut. Model anahtarını yalnızca projenin Edge Functions → Secrets bölümünde `GEMINI_API_KEY` adıyla sakla. Flutter, Git veya geliştirme günlüğüne koyma.
- Katalog için Supabase adresi ve yayımlanabilir anahtarla [uygulamayı başlat](../../README.md). Android uygulamasında Google dönüş adresi `tr.bitirmeapp.dev://auth/callback` olarak kayıtlıdır. Supabase yönlendirme izinleri bu adresi kapsamalıdır.
- Gemini normal akışta açıktır. Ölçüm ve kesinti simülasyonu için ayrıca geliştirme sürümünde `--dart-define=AK36=true` kullanılabilir. Bunlar normal sürümde görünmez.
- Gemini için test hesabıyla giriş gerekir. Cihazda arama oturumsuz çalışır. Canlı model yanıtı alındı. Hesabın kesin kota değerleri ayrı doğrulanmalıdır. Ücretli geçiş yapılmaz.

## Elle deneme

1. Yapay zekâ ile ara → Gemini. 18 yaş ve üzeri deneme kullanıcısı yalnızca kişisel bilgi içermeyen kurgusal metin kullanır.
2. “Yarın İzmit’te on iki kişilik bir doğum günü için saat 14.00’ten 16.00’ya kadar bir yer arıyorum. Süsleme istiyorum. Toplam bütçem en fazla 3.500 TL.”
3. Gemini ile hazırla → Vazgeç. Metin kalmalı ve model çağrısı yapılmamalı. Tekrar hazırla ve göndermeyi onayla. İstanbul gününe göre yarın, 12 kişi, 14.00, 2 saat, süsleme ve üst sınır 3.500 TL beklenir. Canlı sonuç ayrıca doğrulanmalıdır.
4. Filtrelere aktar. Uygula öncesinde katalog değişmemeli. Akıllı aramaya dönüldüğünde metin düzenlenebilmeli. Cihazda seçeneği ile aynı metin ayrı olarak denenebilir.
5. Otomatik doğrulama için proje kökünde `flutter analyze --no-pub`, `flutter test --no-pub` ve Node 24 ile `node --test supabase/tests/gemini_search.test.mjs` çalıştır. Node testi sahte HTTP yanıtları kullanır.

## Sınırlar

- İlk aday `gemini-3.5-flash-lite`. Kişisel bilgi uyarısı ve temel telefon/e-posta kontrolü bütün kişisel bilgileri ayıklama garantisi vermez. Supabase'deki teknik tabloda ham metin veya model cevabı tutulmaz.
- Proje genelinde hareketli 60 saniyede 5, İstanbul gününde 50 çağrı. Eşzamanlı sınır hesap başına bir, proje genelinde iki. Bu sınırlar gerçek sağlayıcı kotası ve token/dakika ölçümü yerine geçmez. Ziyaretçi erişimi ve genel dağıtım kapalıdır.
- Mobilde 5 saniyede yerel devam seçeneği çıkar. 30 saniye sonunda yanıt forma uygulanmaz. Sunucunun toplam bütçesi 60 saniyedir. Belirsiz çağrıda kabul durur. Sadece süre geçti diye yeniden açma. Önce sağlayıcı tarafındaki çağrı durumunu doğrula. Teknik kayıtlar 7 günden sonra saatlik temizlenir, duraklatma kendiliğinden kalkmaz.
- Denemede şemanın tamamı denetlenir. Mobil uygulamaya mevcut filtrelerin desteklediği alanlar ve inceleme uyarıları döner. Ayrıntılı kaynak gösterimi ve akademik değerlendirme ayrı çalışmalardır.

## Günlük dilde bütçe kontrolü

- Gemini → Kutlama hazır örneğini değiştirmeden dene. “Süsleme ve fotoğraf dahil bütçem 3.500 TL” için üst sınır 3.500 TL olmalı. “Kutlama” tek başına bir etkinlik türü seçmez.
- “Kişi başı bütçem 500 TL” veya “Bütçem 3.500 TL ya da 4.500 TL” ile otomatik bir üst sınır beklenmez. “Nişan kutlaması” için etkinlik kapsamı uyarısı korunmalı.
- Sunucu, modelin bütçe türü belirsizse tek ve açık TL bütçesini doğrudan metinden okuyabilir. Bu ek kontrol aynı istekte yapılır. Kullanıcının aktarma ve uygulama adımları korunur.

## 13 Aralık 2026 · Emülatör denemeleri

- **Kutlama, canlı doğrulandı.** Sunucu güncellemesinden sonra kullanıcı hazır örneği değiştirmeden tekrar gönderdi. İki uyarının da kalktığını ve üst sınırın 3.500 TL olarak göründüğünü doğruladı. Bu bir geliştirme örneği ve AK-36 ölçümüne dahil edilmiyor.
- **Akşam, canlı doğrulandı.** Kullanıcı aynı metni emülatörde yeniden denedi. Taslakta yarın, 12 kişi, üç saat ve süsleme doğru göründü. Kesin bir başlangıç saati atanmadı. Kişi başı 500 TL toplam bütçeye aktarılmadı. Bu geliştirme örneği AK-36 ölçümüne dahil edilmiyor.
- **Akşam, filtre kontrolü doğrulandı.** Kullanıcı saat ve bütçe uyarılarını emülatörde gördü. Saat seçip üst bütçeye 6.000 TL girdiğinde arama başladı.
- **Toplantı, filtre kontrolü doğrulandı.** Kullanıcı emülatörde önceki filtrelerin temizlendiğini, kişi sayısı boşken uyarı verildiğini ve 10 kişi girince aramanın başladığını doğruladı.
- **İzmit dışı, canlı doğrulandı.** Kullanıcı Gebze örneğinde uyarıyı gördü. Filtrelere aktar pasif kaldı, metin ve önceki filtreler korundu.
- **Gece, 14 Aralık 2026 tarihinde emülatörde doğrulandı.** Kullanıcı gece yarısını geçen örnekte ve filtrelerde süre değiştirildiğinde sorun görmediğini bildirdi.

## 13 Aralık 2026 · Akşam denemesi ve servis kesintisi

- İlk Akşam denemesi taslak üretmedi. Google AI Studio Usage ekranında proje anahtarı için ilgili dakikada bir istek, bir 503 ServiceUnavailable ve modelde çıktı görünmedi. Supabase tarafında aynı aralığa ait tek kabul var. Eşleştirme dakikalık ölçüme dayanıyor. Tekil içerik kaydı yok. Bu deneme başarılı örnek sayılmıyor.
- Duraklatma sırasında PostgREST, koşulsuz UPDATE işlemini reddetti (21000). `gemini_pilot_scoped_pause` ile kabul, sonlandırma ve saklama süresi temizliğinde yalnızca kontrol satırı hedeflenir. Koruma ayarları değiştirilmedi.
- `supabase/tests/gemini_scoped_pause.sql` test projesinde tek parça olarak çalışır. Sahiplik, tekrar yazma, duraklatma ve zaman aşımı kontrol edilir. Geçici veriler işlem sonunda geri alınır. Temizlik görevinin SQL tanımı kontrol edilir.
- Sunucu sonucu belirsizse veya bitiş kaydını doğrulayamıyorsa taslak döndürmez. Teknik uyarıda sadece aşama, HTTP durum kodu, sonuç sınıfı ve kaydın onay bilgisi bulunur. Tek başına Edge 503 yanıtına bakarak kilit kaldırılmaz. Otomatik tekrar yoktur.
- Düzeltmeden sonra kullanıcı aynı metinle başarılı bir canlı taslak aldı. Aynı metinle Cihazda devam et ayrı bir yerel kontroldür.

## 14 Aralık 2026 · Ek istekler

- Cihazda veya Gemini seçeneğinde Ek istekler örneğini hazırla. Cumartesi, 14.00–16.00, 16 kişi ve süsleme beklenir.
- Aktarımı incele ile pasta ve ses sistemi açıklamaları açılmalı. Taslağa dön ile metin korunmalı ve arama başlamamalı. Tekrar incelemek yeni Gemini isteği göndermez.
- Yalnızca filtreleri aktar ile formu aç. Hizmetlerde yalnızca süsleme seçilmeli. Arama Uygula ile başlar.
- Uygulama bu iki başlığı metindeki ifadelerden tanır. Gemini ek istek bildirip bu ifadeler bulunmadığında genel bir açıklama gösterir. Açıklamalar mekânın imkânları hakkında garanti vermez.

- İlk Ek istekler denemesi 14 Aralık 04.14’te (İstanbul) taslak üretmedi. Supabase işlevi sağlayıcıdan 503 aldığını kaydetti. Google AI Studio’da aynı saat aralığındaki tek istek için 503 ServiceUnavailable ve sıfır çıktı tokenı görüldü. Bu kayıt provider_503 olarak kapatıldı. Başka açık işlem kalmayınca deneme yeniden açıldı. Kabul kontrolü geri alınan işlemde doğrulandı. Kota değiştirilmedi ve Gemini’ye otomatik tekrar gönderilmedi.
- **Ek istekler, Gemini ile emülatörde doğrulandı.** Kullanıcı aynı metni yeniden denedi. Pasta ve ses sistemi açıklamalarını gördü. Taslağa döndüğünde metin korundu. Cumartesi 14.00–16.00 ve 16 kişi forma aktarıldı. Hizmetlerden yalnızca süsleme seçildi. Uygula öncesinde arama başlamadı. Bu geliştirme örneği AK-36 ölçümüne dahil edilmiyor.

## 14 Aralık 2026 · Gemini kesintisinde cihazda devam

Yalnızca Gemini denemesi açık olan debug sürümünde kullanılabilir. Bu düğme uygulamanın hata işleme yolunu çalıştırır. Planı sunucuya göndermez, kota tüketmez ve bağlantı ayarlarını değiştirmez. Gerçek servis kesintisi veya canlı model başarısı olarak değerlendirilmez.

1. Akıllı arama → Gemini → Ek istekler. Metinde 16 kişiyi 18 olarak değiştir.
2. Metnin altındaki **Göndermeden kesintiyi dene** düğmesine dokun. Gönderim onayı açılmadan kesinti uyarısı ve **Cihazda devam et** görünmeli.
3. **Cihazda devam et** ile uyarı kaybolmalı, yazdığın metin aynen kalmalı. **Taslağı hazırla** ile cumartesi 14.00–16.00, 18 kişi ve süsleme beklenir.
4. **Aktarımı incele** ile pasta ve ses sistemi açıklamalarını kontrol et. **Yalnızca filtreleri aktar** seçildiğinde arama kendiliğinden başlamamalı. Akıllı aramaya dönünce düzenlenmiş metin görünmeli.

**Emülatörde doğrulandı (API24_Test, sürüm 4028).** Kullanıcı kesinti denemesinde cihazda devam etti. Kişi sayısı 18 olarak kaldı. Pasta ve ses sistemi açıklamaları göründü. Filtreler doğru aktarıldı ve akıllı arama yeniden açıldığında düzenlenen metin korundu.

## 14 Aralık 2026 · Pilot kotası

- İlk pilotta proje sınırı 2/dakika ve 10/gündü. `gemini_pilot_quota_feedback` ile 5/dakika ve 50/gün oldu. Bugünkü kabuller korunur. Günlük sayaç Türkiye saatiyle 00.00’da yenilenir. Dakikalık sınır son 60 saniye içindir.
- Kota bilgisi son kabul anına aittir ve ortaktır. Kota dolduğunda ölçüm düğmesi bekler. Süre bittiğinde kullanıcı yeniden onaylar. Başka bir kullanıcının isteği ve sağlayıcının kendi sınırları nedeniyle sunucu yeniden kontrol yapar.
- `gemini_quota.sql` boş bir dakikada, günün ilk iki dakikası dışında ve en az 6 hak varken test projesinde tek işlemde çalıştırılır. Yalnızca geçici teknik kayıtlar kullanır, son adımda geri alınır.

## 14 Aralık 2026 · Kapasite reddi ve deneme aralığı

17.10 ve 17.15 (İstanbul) A14 isteklerinde sağlayıcı 503 döndürdü. Google AI Studio'daki dakika bazlı 503 verisiyle sunucu kayıtları karşılaştırıldı. Bu geçmiş kayıtlar tek tek kontrol edilerek provider_503 olarak kapatıldı. Ölçüm ve kota geçmişi korunur.

Sunucu sürümü 7, yalnızca doğrudan Gemini yanıtında tam JSON hata gövdesi, 503, UNAVAILABLE ve tanınan aşırı yoğunluk ifadesi birlikte geldiyse isteği refused ile kapatır. Başka üst alanlar, bozuk gövde, bağlantı kaybı, tanınmayan 503 veya bitiş kaydının onaylanmaması güvenli duraklatma yolunu korur. Bu değişiklik üretimi, modeli, istemi veya puanlamayı değiştirmez.

4032'de AK-36 ölçüm ekranı art arda gelen açık yoğunluk retlerinde 15, 30 ve 60 saniye bekletir. Günlük sınır ve daha uzun dakika beklemesi önceliklidir. Sayaç ekrandaki oturuma aittir. Yalnızca kullanıcının onayladığı yeni bir istek gönderilebilir. Sunucu sayaçları ekran kapanınca sıfırlanmaz. Başarılı taslak beklemeyi ilk değere döndürür.

[Gemini hata yönetimi](https://ai.google.dev/gemini-api/docs/troubleshooting) · [Google AI Developers Forum kapasite notu](https://discuss.ai.google.dev/t/handling-429-503-errors-from-the-gemini-api/124640)
