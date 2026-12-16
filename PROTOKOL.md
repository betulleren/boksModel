# BoksCihaz ↔ Uygulama iletişim protokolü (sürüm 1)

## Bağlantı

| | |
|---|---|
| Wi-Fi ağı | `BoksTakip`, şifre `boks1234` |
| Kartın adresi | `192.168.4.1` |
| WebSocket | `ws://192.168.4.1:81` |
| Test sayfası | `http://192.168.4.1` (telefon tarayıcısından açıp gelen mesajları görebilirsin) |

- Bütün mesajlar **JSON metnidir** (UTF-8, tek satır).
- Bağlantı kurulunca kart hemen bir `durum` mesajı gönderir.
- Aynı anda birden fazla uygulama bağlanabilir. Kart mesajları hepsine gönderir.
- Bağlantı koparsa uygulama birkaç saniye sonra yeniden bağlanmalı. Süren bir antrenman bundan etkilenmez, kart saymaya devam eder.

**Simülatörle geliştirme:** Kart yokken bilgisayarda `python simulator.py` çalıştır. Adres:
- Aynı Wi-Fi'daki telefon: `ws://<bilgisayarın IP'si>:81`
- Android emülatör: `ws://10.0.2.2:81`
- iOS simülatör ve masaüstü: `ws://localhost:81`

## Uygulama → Kart (komutlar)

| Mesaj | Ne yapar |
|---|---|
| `{"komut":"baslat","sure":60}` | Antrenmanı başlatır. `sure` saniye cinsinden, 5–3600. Yazılmazsa 60. Süre dolunca kart kendisi bitirir. |
| `{"komut":"durdur"}` | Antrenmanı erken bitirir. Kart `bitti` gönderir. |
| `{"komut":"durum"}` | Kart bir `durum` mesajı gönderir. |
| `{"komut":"ham","acik":true}` | Ham sensör verisi akışını açar, saniyede 25 mesaj. `false` ile kapanır. Canlı grafik için. |
| `{"komut":"kalibre"}` | Jiroskopu kalibre eder. Sensör 2 saniye **hareketsiz** durmalı. Bitince `durum` gelir. |

Anlaşılmayan bir komuta kart `{"tip":"hata","mesaj":"..."}` ile cevap verir.

## Kart → Uygulama (mesajlar)

### `durum`
```json
{"tip":"durum","surum":1,"sensor":true,"calisiyor":false,"gecen":0.0,"sure":60,
 "siniflar":["aparkat","duz","jab","krose"],"istemci":1}
```
- `sensor`: MPU bulundu mu? `false` ise kablo bağlantısını kontrol et.
- `calisiyor`: antrenman sürüyor mu?
- `gecen` / `sure`: antrenman başladıktan sonra geçen süre ve toplam süre, saniye.
- `siniflar`: kartın tanıyabildiği hareketler. Ekrandaki listeyi buna göre kurabilirsin.

### `basladi`
```json
{"tip":"basladi","sure":60}
```

### `hareket`: her tanınan hareket için bir tane
```json
{"tip":"hareket","no":7,"hareket":"jab","guven":0.93,"guc":3.1,"t":12.4}
```
| Alan | Anlamı |
|---|---|
| `no` | Bu antrenmandaki sıra numarası, 1'den başlar |
| `hareket` | `siniflar`'dan biri ya da `"belirsiz"` (model %50'den az emin) |
| `guven` | 0–1 arası, modelin ne kadar emin olduğu |
| `guc` | Tepe ivme, g cinsinden (1 g = yerçekimi). Hafif yumruk ~2, sert ~5+ |
| `t` | Antrenman başlangıcından itibaren saniye |

Yumruk olmayan hareketler ("bosta") **gönderilmez**.

### `bitti`
```json
{"tip":"bitti","sure":60.0,"toplam":23,"dakikada":23.0,
 "sayilar":{"jab":10,"duz":5,"krose":4,"aparkat":3,"belirsiz":1},
 "ort_guc":{"jab":2.9,"duz":3.4,"krose":3.8,"aparkat":3.1,"belirsiz":2.1}}
```
- `sure`: gerçek antrenman süresi. `durdur` ile erken bittiyse kısa olur.
- `sayilar` ve `ort_guc`: sadece yapılan hareketleri içerir. Hiç yapılmayan hareket listede yer almaz.

### `ham` (sadece `ham` açıkken)
```json
{"tip":"ham","ax":0.12,"ay":-0.98,"az":0.10,"gx":3.1,"gy":-1.2,"gz":0.4,"a":0.99}
```
- İvme g, jiroskop derece/sn cinsinden. `a` toplam ivmedir: dururken ~1, yumrukta 2'nin üstü.

### `hata`
```json
{"tip":"hata","mesaj":"bilinmeyen komut"}
```

## Örnek akış

```
App  → {"komut":"baslat","sure":30}
Kart → {"tip":"basladi","sure":30}
Kart → {"tip":"hareket","no":1,"hareket":"jab","guven":0.97,"guc":2.8,"t":1.9}
Kart → {"tip":"hareket","no":2,"hareket":"krose","guven":0.88,"guc":3.6,"t":4.2}
...
Kart → {"tip":"bitti","sure":30.0,"toplam":9,...}
```

## Flutter örneği

```dart
import 'dart:convert';
import 'package:web_socket_channel/web_socket_channel.dart';

final kanal = WebSocketChannel.connect(Uri.parse('ws://192.168.4.1:81'));

kanal.stream.listen((ham) {
  final m = jsonDecode(ham as String) as Map<String, dynamic>;
  switch (m['tip']) {
    case 'hareket': print('${m['t']} sn: ${m['hareket']} (${m['guc']} g)'); break;
    case 'bitti':   print('Bitti: ${m['sayilar']}'); break;
  }
}, onDone: () { /* bağlantı koptu: yeniden bağlan */ });

kanal.sink.add(jsonEncode({'komut': 'baslat', 'sure': 60}));
```

**Android:**
- `AndroidManifest.xml` dosyasına `<uses-permission android:name="android.permission.INTERNET"/>` ekle. `<application>` etiketine de `android:usesCleartextTraffic="true"` ekle.
- Kartın ağında internet olmadığı için Android veriyi mobil veriden göndermeye çalışabilir. O zaman uygulama karta ulaşamaz. Bunu önlemek için `wifi_iot` paketiyle `WiFiForIoTPlugin.forceWifiUsage(true)` kullan ya da mobil veriyi kapat.

**iOS:** `Info.plist` dosyasına `NSLocalNetworkUsageDescription` ekle. `NSAppTransportSecurity` altına da `NSAllowsLocalNetworking = true` ekle.
