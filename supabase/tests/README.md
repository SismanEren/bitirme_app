# Yerel rezervasyon testleri

Komutları depo kökünde, yeni açılmış ve yalnız test için kullanılan yerel PostgreSQL veritabanına bağlı bir Bash oturumunda çalıştır. Oturumun `PGHOST`, `PGPORT`, `PGUSER` ve `PGDATABASE` değerlerini bu yerel örneğe ayarla. Testler, Supabase Auth'un yerini tutan kurgusal hesaplar oluşturur.

```bash
set -e
psql -X -v ON_ERROR_STOP=1 -f supabase/tests/reservation_test_bootstrap.sql
for migration in supabase/migrations/*.sql; do
  psql -X -v ON_ERROR_STOP=1 -f "$migration"
done
psql -X -v ON_ERROR_STOP=1 -f supabase/tests/reservation_test_fixture.sql
psql -X -v ON_ERROR_STOP=1 -f supabase/tests/reservation_workflow.sql
psql -X -v ON_ERROR_STOP=1 -f supabase/tests/venue_calendar.sql
psql -X -v ON_ERROR_STOP=1 -f supabase/tests/venue_open_window.sql
psql -X -v ON_ERROR_STOP=1 -f supabase/tests/venue_manual_block.sql
psql -X -v ON_ERROR_STOP=1 -f supabase/tests/venue_external_reservation.sql
psql -X -v ON_ERROR_STOP=1 -f supabase/tests/venue_reservation_list.sql
psql -X -v ON_ERROR_STOP=1 -f supabase/tests/venue_reservation_detail.sql
psql -X -v ON_ERROR_STOP=1 -f supabase/tests/venue_reservation_cancel.sql
psql -X -v ON_ERROR_STOP=1 -f supabase/tests/venue_reviews.sql
psql -X -v ON_ERROR_STOP=1 -f supabase/tests/venue_search_services.sql
bash supabase/tests/reservation_concurrency.sh
psql -X -v ON_ERROR_STOP=1 -f supabase/tests/reservation_list.sql
bash supabase/tests/venue_review_concurrency.sh
```

Yarış testleri aynı anda açık bağımsız bağlantılar kullanır ve test veritabanına rezervasyon ve değerlendirme yazar. Sonraki çalıştırma için yeni bir boş veritabanı kullan. Liste testi, yarış testinin oluşturduğu kayıtları kullanır.
