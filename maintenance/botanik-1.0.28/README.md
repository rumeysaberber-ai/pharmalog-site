# Botanik aktariminda tekrar kayit duzeltmesi (1.0.28)

1.0.27 sadece externalSaleId ile ziyaret eslestiriyordu. Fis kimligi degisince ayni gunun ayni urunleri tekrar eklenebiliyordu. Ayni kimlikle tekrar aktarim da degismemis veriyi yeniden yaziyordu.

1.0.28 danisanin ayni kaynaga ait ziyaretlerinde Turkiye takvim gununu ve siralamadan bagimsiz urun/adet/fiyat icerigini karsilastirir. Degismemis satislar yazilmadan atlanir; eski kimlik replaceRange temizliginde korunur. Eszamanli manuel/otomatik aktarim istekleri siraya alinir. Ayni satis kimliginde degisen miktar/fiyat yenilenmeye devam eder.

## Paket

`updates/pharmalog-1.0.28.zip`, yayindaki 1.0.27 paketinden uretilmistir. Mevcut dosyalardan yalnizca `server.js`, `pharmalog_version.json`, `GUNCELLEME_NOTU.txt` degisti. Entegrasyon testi eklendi. Veritabani, uploads, oturum, kullanici verisi veya SQL ayari icermez. Arayuz ve bagimliliklar aynidir.

SHA256: `4052b18fcd2921a95a154d83ff5f6e5de8c0abe01eab189d0cea1b711a1fc33c`

Kullanici talebiyle site indirme baglantisi ve `updates/manifest.json` 1.0.28 surumune guncellendi. EXE ve ZIP birlikte sunulur; installerUrl EXE kurucuya, packageUrl uygulama ici guncelleyici icin ZIP paketine yonelir. Kurulum talimati paketin `GUNCELLEME_NOTU.txt` dosyasinda ve `updates/pharmalog-1.0.28-kurulum.txt` adresindedir.

## Dogrulama

Paketi ayri test klasorune acin, Node.js ile:

```sh
npm ci --omit=dev --cache ./npm-cache
node --check server.js
node --test tests/botanik.import.integration.test.js
```

Test kendi gecici SQLite veritabanini, sahte danisanlarini ve HTTP sunucusunu kurar; bitince temizler. Test sonucunda 20/20 basarili. Gercek Botanik SQL baglantisi ve Windows kurulumu bu Linux ortaminda test edilmedi.

1.0.27 sunucusu ayni test duzeneginde degisen fis/satir kimligi senaryosunda testi gecemedi (beklenen skipped=1, gercek=0). Duzeltilmis sunucu testi gecti. Kapsam: tekrarli aktarim, kimlik degisikligi, urun sirasi, bolunmus satirlar, tarih araligi temizligi, onizleme, miktar/fiyat guncellemesi, farkli danisan/kaynak, manuel ziyaretlerin korunmasi, eszamanli istekler ve Turkiye saat diliminde gun sinirlari.

## EXE güncelleme kurucusu

Klasör seçimi destekleyen kurucu `maintenance/windows-updater` kaynaklarından derlenir. Eski sabit kurulum yolu varsayımı kaldırıldı. Hem standart EXE adresi hem `PharmaLog_Guncelleme_1.0.28_Klasor_Secimli.exe` bu kurucuyu sunar. Derleme ve kontrol ayrıntıları `maintenance/windows-updater/README.md` dosyasındadır.
