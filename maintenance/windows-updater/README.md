# PharmaLog Windows güncelleyicisi

1.0.28 için klasör seçimine izin veren EXE kurucusu. Kısayollardan, bilinen kurulum konumlarından ve Windows kaldırma kayıtlarından mevcut kurulumu arar. Birden fazla kurulum varsa veya otomatik bulamazsa kullanıcı klasörü seçer. Seçilen klasörde `server.js`, `package.json` ve `database.sqlite` bulunmadan kuruluma izin verilmez.

Go başlatıcı, sabit SHA256 ile doğrulanmış 1.0.28 ZIP paketini ve PowerShell kurulum arayüzünü içerir. İnternetten kurulum kodu indirmez. PowerShell betiği, Windows PowerShell 5.1'in Türkçe karakterleri doğru okuması için UTF-8 BOM ile açılır. Komutlar kabuk metni oluşturmadan ayrı argümanlarla başlatılır; boşluk ve Türkçe karakter içeren yollar desteklenir.

Kurucu yalnızca seçilen kuruluma ait Node sürecini durdurur; açık veritabanı varsa işlemi reddeder. Veritabanı, WAL/journal dosyaları, uploads ve yerel ayarların yedeği kurulum klasörüne alınır. Program dosyaları da geri alma için yedeklenir. `server.js`, sürüm/not dosyaları, `src`, `dist`, `public` ve paket tanımları güncellenir. Veritabanı, uploads, node_modules, ortam dosyaları ve SQL ayarları güncelleme paketinden kopyalanmaz. Kopyalama hatasında program dosyaları geri alınır; veritabanının üzerine yazılmaz.

## Derleme

Go 1.24 ve Python gerekir; Go üçüncü taraf modülü yoktur.

```sh
python maintenance/windows-updater/build.py /path/to/go
```

Kaynaklar ve 1.0.28 ZIP paketi `work/windows-updater-build` içinde birleştirilir. Önce Go testleri çalışır, sonra Windows amd64 GUI EXE'si üretilir. Çıktı `updates/PharmaLog_Guncelleme_1.0.28_Klasor_Secimli.exe` ve SHA256 dosyasıdır.

## Kontroller

```powershell
pwsh -NoProfile -File maintenance/windows-updater/test-installer.ps1
```

30 PowerShell kontrolü geçti: farklı kullanıcı/özel yol/Türkçe karakterler, klasör doğrulama, yedekleme, SQLite WAL, veri ve SQL/ortam ayarlarının korunması, eksik paket, kısmi yazma hatası, otomatik geri alma ve eski sürümlerin backend/frontend dosyalarının birlikte yenilenmesi. Go testleri gömülü paketin SHA256 ve sürümünü, Türkçe metni/BOM'u ve çıkarma hata durumunu doğrular.

Testler geçici sahte kurulum klasörlerinde Linux PowerShell ile çalıştırıldı. Windows Forms arayüzü, Windows süreç yönetimi ve gerçek Windows kurulumu bu ortamda uçtan uca çalıştırılmadı. Botanik iş mantığı paketinin önceki 20 HTTP/SQLite entegrasyon testi değişmedi; gömülü ZIP aynı test edilmiş dosyadır.
