# BoksTakip Flutter uygulaması (taslak)

Uygulamanın bütün kodu `lib/main.dart` dosyasında. Tek bağımlılık `web_socket_channel`.

**Ekranda neler var:**
- Bağlantı durumu, kopunca otomatik yeniden bağlanma ve "canlı" anahtarı (ham ivmeyi gösterir).
- Süre seçimi, Başlat/Durdur ve Kalibre düğmeleri.
- Geri sayım.
- Hareket sayıları.
- Gelen hareketlerin canlı listesi.
- Antrenman bitince özet.

## Kurulum

```powershell
flutter create boks_takip
```
Bu klasördeki `pubspec.yaml` ve `lib/main.dart` dosyalarını oluşan projenin içine kopyala, üzerine yaz. Sonra:
```powershell
cd boks_takip
```
```powershell
flutter pub get
```
```powershell
flutter run
```

## Android ayarı (gerekli)

`android/app/src/main/AndroidManifest.xml`:
```xml
<manifest ...>
    <uses-permission android:name="android.permission.INTERNET"/>
    <application
        android:usesCleartextTraffic="true"
        ...>
```

**Kartın ağında internet yoksa:** Android veriyi mobil veriden göndermeye çalışabilir. O zaman uygulama karta bağlanamaz. Denerken mobil veriyi kapat. Kalıcı çözüm, sonraki adımda `wifi_iot` paketiyle `WiFiForIoTPlugin.forceWifiUsage(true)` eklemek.

## iOS ayarı

`ios/Runner/Info.plist`:
```xml
<key>NSLocalNetworkUsageDescription</key>
<string>Boks sensörüne bağlanmak için</string>
<key>NSAppTransportSecurity</key>
<dict><key>NSAllowsLocalNetworking</key><true/></dict>
```

## Hangi adres?

Adres, uygulamada sağ üstteki ⚙ düğmesinden değiştirilir.

| Durum | Adres |
|---|---|
| Gerçek kart (telefon `BoksTakip` ağında) | `ws://192.168.4.1:81` (varsayılan) |
| Simülatör, telefon ve bilgisayar aynı Wi-Fi'da | `ws://<bilgisayarın IP'si>:81`. `simulator.py` başlarken IP'yi ekrana yazar. |
| Simülatör, Android emülatör | `ws://10.0.2.2:81` |
| Simülatör, Windows/web/iOS simülatör | `ws://localhost:81` |
