# Akıllı arama karşılaştırması · 100 · v3

## Sürümler ve karşılaştırma

- **v2** ilk tamamlanan ölçümdür. 100 eşleşmede Gemini destekli uygulama 82, cihaz kuralları 70 tam doğru verdi. İstem `extract-tr-v1`, sunucu doğrulaması `tr-v2` idi. Eski kayıt `paired-100-mixed-v2.json` adıyla kalır. Önceki yedekleri okumak için `node supabase/tests/export_paired.mjs "ham.json dosyasının yolu"` kullanılabilir.
- **v3** aynı cümleleri ve etiketleri ayrı bir dosyada (`paired-100-mixed-v3.json`) ölçer. Gemini modeli ve cihaz kuralları korunur. İstem `extract-tr-v2`, sunucu doğrulaması `tr-v3` olmalıdır. Yeni sürüm, konum belirtilmemesiyle İzmit dışı talebi ayırır ve gündelik TL bütçe ifadelerini işler. Kişi başı tutarlar veya para birimi belirtilmeyen bütçeler kontrol gerektirir.
- Değişikliklerde v2 hatalarından yararlanıldığı için aynı setle tekrar ölçüm, düzeltmelerin etkisini izler. Genelleme için ayrıca daha önce görülmemiş cümleler gerekir. Örnek yanıtlarla yapılan yerel testler canlı Gemini puanına dahil edilmez. Tarihe bağlı cevaplar her isteğin kendi İstanbul referansına göre değerlendirilir.
- Hızlı manuel kontrol için normal aramada “Yarın 16 kişi toplantı 4.500 TL”, “İstanbul’da 12 kişilik bir doğum günü” ve “İzmit’te 10 kişi, kişi başı 500 TL” kullanılabilir. İlkinde toplam sınır 4.500 TL olmalı. İkincisinde filtre aktarımı engellenmeli. Üçüncüde otomatik toplam üretilmemeli.

## Amaç
Aynı Türkçe mekân taleplerinden Gemini destekli uygulama akışının ve cihazdaki kuralların ne ölçüde doğru filtreler çıkardığını karşılaştırmak. Eski 20’şer örneklik iki turun yüzdeleri bu çalışmaya eklenmez.

## Örnekler ve kapsam

[Karışık v2 setinde](../../lib/dev/paired_cases.dart) ilk 30 cümleyi proje geliştiricisi yazdı (U01–U30). Diğer 70 cümle yapay zekâ tarafından oluşturuldu. Bağımsız katılımcı yoktur. U01–U10 serbest, U11–U20 koşullu, U21–U30 eksik ayrıntılı talep yönergeleriyle ilişkilidir. Sınıflandırma içerik üzerinden yapılır. Pilotun ilk üç ölçümü ve puanları bu sete dahil edilmez.

25 açık anlatım, 15 eksik veya belirsiz talep, 15 günlük dil ve yazım, 15 tarih ve saat, 15 bütçe ve 15 kapsam dışı istek vardır. Bu oranlar gerçek kullanım sıklığını temsil etmez. İki kaynak farklı zorlukta olabileceğinden kaynak bazlı farklar tek başına genellenemez.

### Puanlama kararları

- “Önümüzdeki perşembe” bugünden sonraki ilk perşembedir. “Haftaya” ile gün adı varsa sonraki takvim haftası (pazartesi başlangıçlı) kullanılır. “Haftaya bu gün” yedi gün sonrasıdır. Hafta veya ay tek başına tarih üretmez.
- U05 ve U07 için öğleden sonra kesin başlangıç sağlamaz, saat kontrolü gerekir. U27 bugüne bağlı 23.00–01.00 aralığıdır ve iki saat sürer. Geçmiş saat reddini karıştırmamak için U27’yi İstanbul saatiyle 23.00’ten önce ölçün.
- U06 için tahmini 20 kişi kabul edilir. U16 aralık, U26 çelişki içerdiği için tek sayı beklenmez. U15’te 500 TL korunur. U08, U17 ve U20 para birimi belirtmez. Bu üçünde ve U22, U26 belirsiz bütçelerinde tutar boş kalır ve bütçe kontrolü beklenir.
- U02 Kartepe ve U24 İstanbul için İzmit dışı uyarısı beklenir. Metindeki diğer açık bilgiler de puanlanır. Yalnızca konum nedeniyle işlemi erken kesen bir yöntem konumu doğru bulsa da tam puan alamayabilir.
- Metinlerdeki yazım hataları korunur. Sonuç görüldükten sonra etiketleri değiştirmeyin. Değişiklik gerekirse yeni set adıyla yeniden ölçün.

## Uygulama

1. Normal Supabase yapılandırmasıyla debug derlemesine `--dart-define=AK36=true` ekleyin. Ana sayfadan **Yapay zekâ ile ara → Ölçüm → 100 · v3** yolunu izleyin.
2. Bir cümle seçip gönderimi onaylayın. Yalnızca o cümle gönderilir. Beklenen cevaplar Gemini’ye gitmez. Cihazdaki çözümleyici aynı metni sunucunun döndürdüğü İstanbul referansıyla işler. Örneğin yarın, o yerel takvim gününe bir gün eklenerek hesaplanır.
3. İki tabloyu inceleyin. Sonraki örneğe geçin. Uygulamayı tekrar açtığınızda ilk eksik örneğe dönersiniz. Saat, model, kurallar ve sunucu sürümünü çalışma boyunca tutarlı tutun. Günlük kota diğer aramalarla paylaşılır.
4. İlk kayıttan itibaren proje klasöründe `node supabase/tests/export_paired.mjs` çalıştırın. Android emülatörü emulator-5554 ve debug sürümü gereklidir. Verileri temizlemeden veya sürüm değiştirmeden önce yedek alın.

## Sırayla ölçüm

Tek tek gönderime alternatif olarak **Kalan örnekleri sırayla ölç** düğmesiyle yalnızca eksik örnekler için toplu gönderimi onaylayabilirsiniz. Uygulamayı açık tutun. Her istek tek cümle taşır. Yanıttan sonra en az 13 saniye ve varsa sunucunun bildirdiği ek bekleme süresi gözetilir. Geçersiz taslak, geçici yoğunluk ve dakikalık sınır durumlarında ilgili örnek sıranın sonuna alınabilir. Bir turda örnek başına en fazla üç girişim ve tüm tur için en fazla 12 ek istek vardır. Oturum ve bağlantı sorunlarında ya da günlük kota dolduğunda sıra durur. **Sırayı durdur** düğmesi yeni gönderimleri keser. Devam eden işlemin sonucu yine kaydedilir.

20 Aralık 2026 tarihinde ilk 42 çift tek tek ölçüldü. Sonraki ölçümler için sıra seçeneği eklendi. Model, istem, doğrulama, yerel ayrıştırıcı, 100 cümlenin etiketleri ve ilk kullanılabilir sonuç kuralı korundu. Uygulamanın ortak günlük sınırı yalnızca bu İstanbul takvim günü için 50’den 120’ye çıkarıldı. Dakikalık üst sınır 5 olarak kaldı. Bu uygulama sınırları Google’ın proje kotalarından bağımsızdır.

21 Aralık 2026 tarihli v3 ölçümü için günlük sınır yalnızca o gün 120 istektir. 22 Aralık saat 00.00 itibarıyla İstanbul saatine göre 50 isteğe döner. Dakikada 5 istek sınırı korunur.

## Sonuçları okuma

Her iki tarafta tarih, başlangıç saati, süre, kişi sayısı, alt ve üst bütçe (kuruş), hizmetler, ek istekler, saat kontrolü, bütçe kontrolü ve İzmit dışı bilgisi karşılaştırılır. Liste sırası önemsizdir. Eksik alan için beklenen boş değer de puanlanır. 11 alanın tümü eşleşirse cümle tam doğrudur. Gemini’ye özel uyarı kodları ve durum ayrıca saklanır. Etkinlik türünü anlama başarısı bu puandan çıkarılamaz. Özellikle toplantı uyarısı ve benzeri durumlar için ayrı inceleme gerekir. İzmit dışı iki örnek vardır.

- **ham.json** cihazdaki araştırma kaydının kopyasıdır. Cümleleri, etiketleri, sürümleri, ilk kullanılabilir iki uygulama çıktısını, farkları ve kaydedilen başarısız denemeleri içerir. Modelin doğrulama öncesi ham yanıtı tutulmaz.
- **karsilastirma.csv** her cümleye bir satır ayırır. “Eşleşti” iki sonuç bulunduğunu belirtir. Fark sütunları hatalı alanları verir.
- **ozet.json** toplam, kaynak ve grup bazında sonuçları verir. Tam doğruluk paydası `paired`, payları `geminiExact` ve `localExact` değerleridir. Payda sıfırsa oran hesaplamayın. `both`, `geminiOnly`, `localOnly`, `neither` sayılarını birlikte raporlayın. Her alandaki hata sayılarını `fields` altında bulabilirsiniz.

İlk kullanılabilir Gemini sonucu yanlış olsa dahi tekrar puanlanmaz. Kullanılabilir yanıt alınamazsa o cümle için çift oluşmaz. İlk denemede yanıt alınan cümle sayısını, sonuçsuz deneme sayısını ve tamamlanma oranını ayrıca bildirin. Kota nedeniyle eksik kalanları doğru veya yanlış saymayın. Gemini süresi ağ ve sunucu doğrulamasını içerir. Cihaz süresi yalnızca yerel çözümleme süresidir. Farklı birimlere dikkat edin. Çıktılar kullanıcı klasöründeki Bitirme-Olcum dizinine zaman damgasıyla yazılır.
