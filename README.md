# KasaFlow
### Küçük İşletmeler İçin Gelir-Gider Takip Uygulaması

**Ders:** Mobil Uygulama Programlama

**Hazırlayan:** Mehmet Berhum

**Öğrenci Numarası:** 2203022026

**Proje Türü:** Bireysel

## Proje Hakkında

KasaFlow, küçük işletmelerin gelirlerini, giderlerini ve bütçelerini kolayca takip edebilmesi amacıyla Flutter ve Dart kullanılarak geliştirilmiş bir Android uygulamasıdır.

Uygulama, finansal işlemleri tek bir platformda yönetmeyi, harcamaları analiz etmeyi ve günlük kasa takibini kolaylaştırmayı amaçlamaktadır.

## Uygulama Özellikleri

- Gelir ve gider ekleme, düzenleme ve silme
- Güncel kasa bakiyesi hesaplama
- İşlem arama, kategori ve tarih filtreleme
- Aylık bütçe hedefi belirleme
- Altı aylık gelir-gider analizi
- Harcama kategorilerinin incelenmesi
- SQLite veritabanında gelir-gider kayıtlarının saklanması
- Kamera ile market fişi tarama
- Fiş üzerindeki toplam tutarı otomatik algılama ve gider formuna aktarma
- İnternet bağlantısı gerektirmeyen yerel veri yönetimi

## Kamera ile Fiş Tarama

Gider ekleme ekranında bulunan **Fiş Tara** özelliği sayesinde kullanıcı, market fişinin fotoğrafını çekebilir veya galeriden bir fiş görseli seçebilir.

Google ML Kit metin tanıma teknolojisi kullanılarak fiş üzerindeki toplam tutar algılanmaya çalışılır. Algılanan tutar gider formuna aktarılır.

Kullanıcı, tutarı kontrol ederek gerekli düzeltmeleri yaptıktan sonra gider kaydını tamamlayabilir.

Bu özellik yalnızca gider işlemleri için geliştirilmiştir.

## SQLite Veritabanı

Uygulamada gelir ve gider kayıtlarının saklanması için SQLite veritabanı kullanılmıştır.

SQLite sayesinde:

- Gelir ve gider kayıtları yerel veritabanında tutulur.
- İşlemler eklenebilir, güncellenebilir ve silinebilir.
- Uygulama kapatılıp yeniden açıldığında kayıtlar korunur.
- Temel finansal işlemler internet bağlantısı olmadan gerçekleştirilebilir.

Aylık bütçe gibi uygulama ayarlarının saklanmasında SharedPreferences kullanılmaktadır.

## Kullanılan Teknolojiler

- **Flutter:** Mobil uygulama geliştirme
- **Dart:** Programlama dili
- **Material 3:** Kullanıcı arayüzü tasarımı
- **SQLite / sqflite:** Yerel veritabanı yönetimi
- **SharedPreferences:** Uygulama ayarlarının saklanması
- **Google ML Kit:** Fiş üzerindeki metinlerin tanınması
- **image_picker:** Kamera ve galeriden görsel seçimi
- **JSON:** Veri dönüştürme
- **Android Studio:** Android emülatörü ve geliştirme araçları
- **Visual Studio Code:** Kod geliştirme ortamı

## Kurulum ve Çalıştırma

Flutter SDK ve Android geliştirme araçları kurulu bir bilgisayarda proje indirildikten sonra terminal üzerinden aşağıdaki komutlar çalıştırılabilir:

```bash
flutter pub get
flutter run
```

Android APK dosyasını oluşturmak için:

```bash
flutter build apk --release
```

## Sonuç

KasaFlow projesiyle küçük işletmelere yönelik gelir-gider yönetimi, bütçe takibi, finansal analiz, SQLite veritabanı kullanımı ve kamera destekli fiş okuma özellikleri tek bir Android uygulamasında bir araya getirilmiştir.
