# BoksModel

Boks hareketlerini ivmeölçer ve jiroskop verileriyle tanıyan uçtan uca bir sistem. Sistem, ESP32-S3 kartı üzerindeki MPU6050 sensöründen 100 Hz örnekler toplar, hareketleri makine öğrenmesi modeliyle sınıflandırır ve sonuçları Flutter uygulamasına WebSocket üzerinden aktarır.

Desteklenen hareketler veri toplama sürecinde eklenen sınıflara göre değişir. Varsayılan örnek sınıflar: `jab`, `duz`, `krose`, `aparkat` ve `bosta`.

## Rapor

Projenin teknik ve deneysel içeriği IEEE bildiri formatında hazırlanmıştır: [BoksModel IEEE Raporu](./BoksModel_IEEE_Raporu.md)

## Özellikler

- MPU6050'ten 100 Hz ivme ve jiroskop verisi toplama
- Hareket başına 1 saniyelik veri penceresi çıkarma
- Random Forest tabanlı hareket sınıflandırması
- Eğitim verisini ayrı oturumlar ve kişiler üzerinden doğrulama
- Eğitilmiş modeli ESP32 kartına taşınabilir C koduna dönüştürme
- Kart üzerinde anlık hareket algılama
- Kart ile WebSocket üzerinden antrenman başlatma, durdurma ve sonuç alma
- Kart olmadan geliştirme için gerçek zamanlı Flutter simülatörü

## Sistem Bileşenleri

```text
MPU6050 -> VeriToplama.ino -> USB Seri Port -> Python veri toplama
                                                      |
                                                      v
                                              Veri seti olusturma
                                                      |
                                                      v
                                           Random Forest modeli
                                      /                       \
                                     v                         v
                         boks_model.joblib             model_veri.h
                                     |                         |
                                     v                         v
                         Python analiz.py                BoksCihaz.ino
                                                               |
                                                               v
                                              WebSocket :81 -> Flutter
```

| Yol | Açıklama |
|---|---|
| `VeriToplama/VeriToplama.ino` | USB üzerinden ham MPU6050 verisi gönderir |
| `kaydet.py` | Etiketli eğitim kayıtları oluşturur |
| `egit.py` | Veri setini ve `boks_model.joblib` dosyasını eğitir |
| `analiz.py` | Karttan veya kayıt dosyasından hareket analizi yapar |
| `karta_aktar.py` | Eğitilmiş modeli `BoksCihaz/model_veri.h` dosyasına çevirir |
| `BoksCihaz/BoksCihaz.ino` | ESP32 üzerinde tanıma ve Wi-Fi sunucusu |
| `simulator.py` | Kart yerine çalışan WebSocket test sunucusu |
| `flutter_app/` | Antrenmanı ve sonuçları gösteren Flutter uygulaması |
| `PROTOKOL.md` | Kart ile uygulama arasındaki mesaj protokolü |
| `ortak.py` | 100 Hz, eşik, pencere ve özellik çıkarma ayarlar |

## Donanım

- Kart: Waveshare ESP32-S3-Zero
- Sensör: MPU6050
- Bağlantı kablosu: USB veri kablosu

I2C bağlantısı:

| MPU6050 | ESP32-S3-Zero |
|---|---|
| VCC | 3V3 |
| GND | GND |
| SDA | GPIO 8 |
| SCL | GPIO 9 |

Arduino IDE kurulumu için ESP32-S3-Zero kartında `USB CDC On Boot: Enabled` seçeneğinin açık olması gerekir.

## Python Kurulumu

Windows PowerShell:

```powershell
cd C:\Users\<kullanici>\Desktop\BoksModel\BoksModel

python -m venv .venv
.venv\Scripts\Activate.ps1
python -m pip install --upgrade pip
pip install -r requirements.txt
```

Gerekli paketler NumPy, scikit-learn, joblib, pyserial ve websockets paketleridir.

PowerShell yürütme politikası etkinleşmeyi engellerse şu komutu deneyin:

```powershell
.venv\Scripts\activate
```

## Veri Toplama

1. ESP32-S3-Zero kartına `VeriToplama/VeriToplama.ino` dosyasını Arduino IDE ile yükleyin.
2. Kartın açıkken sensörü bileğe takın.
3. Her kayıtta sensörü ve gard pozisyonunu değiştirmeden aynı konumu koruyun.
4. Komut vermeden önce cihazı 1.5 saniye hareketsiz tutun.
5. Her kayıt için yeterli ve çeşitlendirilmiş örnek toplayın.

Örnek tek hareket kayıtları:

```powershell
python kaydet.py --kisi ali --hareket jab --tekrar 30
python kaydet.py --kisi ali --hareket duz --tekrar 30
python kaydet.py --kisi ali --hareket krose --tekrar 30
python kaydet.py --kisi ali --hareket aparkat --tekrar 30
```

Karışık hareket kaydı gerçek kullanım akışına en yakın veri kaynağıdır:

```powershell
python kaydet.py --kisi ali --hareket karisik --tekrar 40
```

Her bipte veya sesli komutta hareketi bir kez yapın ve gard pozisyonuna dönün. Bazen hafif, bazen normal, bazen güçlü yaparak hareket çeşidini artırın.

Yumruk olmayan hareketler için `bosta` kaydı alın:

```powershell
python kaydet.py --kisi ali --hareket bosta --sure 90
```

`bosta` sırasında yumruk atmadan hızlı ama yumruk dışı hareketler yapın: kol sallama, adım, gard değiştirme, omuz çevirme veya yavaş/yüksek hareketsizlik çeşitliliği. Her hareket sınıfı için en az 60–100 örnek iyi başlangıç hedefidir.

`--kol`, `--port`, `--aralik`, `--sure` ve `--hemen` seçenekleri kaydı özelleştirir:

```powershell
python kaydet.py --kisi ali --hareket karisik --tekrar 40 --kol sag --hemen
python kaydet.py --kisi ali --hareket bosta --sure 120 --port COM5
```

Kayıtlar `veri/ham/` klasörüne CSV ve JSON dosyaları olarak kaydedilir. CSV dosyası sensör örneklerini, JSON dosyası kişi, hareket, yön, zaman işaretleri ve kayıt bilgisini tutar.

**Dikkat:** Kartta `BoksCihaz.ino` yüklüyken `kaydet.py` çalışmaz. Yeni veri toplamak için önce `VeriToplama.ino` dosyasını tekrar yükleyin.

## Model Eğitimi

```powershell
python egit.py
```

Eğitim sonucunda:

- `model/veri_seti.npz`: Pencere ve özellikler için ham eğitim matrisi
- `model/boks_model.joblib`: Sınıflandırma modeli

Değerlendirme mümkünse farklı kayıt oturumlarını test kümesi olarak ayırarak gerçekçi doğruluk hesaplar. Birden fazla kişi olduğunda kişi bazlı test de çalıştırılır.

## Bilgisayarda Analiz

Eğitimli modelle karttan canlı analiz:

```powershell
python analiz.py --sure 30
```

Varsayılan seri port bulunamazsa:

```powershell
python analiz.py --sure 30 --port COM5
```

Kayıt dosyasıyla analiz:

```powershell
python analiz.py --dosya veri/ham/ali_karisik_20261216_225514.csv
python analiz.py --dosya veri/ham/ali_karisik_20261216_225514.csv --json sonuc.json
```

## ESP32 Kartına Model Aktarma

Model güncellendiğinde C modelini yeniden üretin:

```powershell
python karta_aktar.py
```

Komut `BoksCihaz/model_veri.h` dosyasını üretir. Ardından Arduino IDE'de `BoksCihaz/BoksCihaz.ino` dosyasını açıp kartınıza yükleyin.

Arduino IDE'den gerekli kütüphane:

- `WebSockets` — Markus Sattler

Kart açıldığında:

- Wi-Fi ağ adı: `BoksTakip`
- Şifre: `boks1234`
- Kart adresi: `192.168.4.1`
- WebSocket: `ws://192.168.4.1:81`
- Test sayfası: `http://192.168.4.1`

Karttaki modelin Python modelinden farklı sonuç vermediğini kontrol etmek için:

```powershell
python dogrula.py
python dogrula.py --dosya veri/ham/ali_jab_20261216_223651.json
```

## Kart Protokolü

Uygulama karttan aldığı mesajlar için:

- `durum`: Bağlantı, sensör ve antrenman durumu
- `basladi`: Antrenman başlangışı
- `hareket`: Tanınan tek hareket, güven, güç ve zaman
- `bitti`: Süre, toplam sayı ve hareket başına özet
- `ham`: İsteğe bağlı ham sensör akışı
- `hata`: Komut hatası

Karttan uygulamaya gönderilen komut örnekleri:

```json
{"komut":"baslat","sure":60}
{"komut":"durdur"}
{"komut":"durum"}
{"komut":"ham","acik":true}
{"komut":"kalibre"}
```

Tüm mesaj formatları ve alan açıklamaları için [PROTOKOL.md](./PROTOKOL.md) dosyasına bakın.

## Flutter Uygulaması

Kart olmadan geliştirme için simülatörü başlatın:

```powershell
python simulator.py
```

Varsayılan port `81`'dir. Telefon veya bilgisayarla aynı Wi-Fi'daysanız simülatörün ekrana yazdığı adresi Flutter uygulamasında ayarlar menüsünden girin.

Flutter uygulaması:

```powershell
cd flutter_app
flutter pub get
flutter run
```

Bağlantı adresleri:

| Ortam | Adres |
|---|---|
| Gerçek kart; telefon `BoksTakip` ağında | `ws://192.168.4.1:81` |
| Aynı Wi-Fi'daki fiziksel telefon | `ws://<bilgisayar-IP-adresi>:81` |
| Android emülatörü | `ws://10.0.2.2:81` |
| Windows, iOS veya masaüstü simülatörü | `ws://localhost:81` |

Android projesinde internet ve şeffaf HTTP/WebSocket erişimi zaten `AndroidManifest.xml` içinde tanımlıdır:

- `android.permission.INTERNET`
- `android:usesCleartextTraffic="true"`

Kartın ağı internetsiz olduğundan Android cihazın mobil veriyi tercih etmesi bağlantıyı engelleyebilir. Bağlantı sırasında mobil veriyi kapatın veya Wi-Fi yönlendirmesini uygulamaya özel olarak güçlendirin.

iOS için yerel ağ kullanım izni ve yerel ağın şeffaf trafik politikasına izin vermesi gerekir. Ayrıntılar [flutter_app/KURULUM.md](./flutter_app/KURULUM.md) dosyasındadır.

## Ayarlar

Ana ayarlar `ortak.py` dosyasındadır:

| Ayar | Varsayılan | Kullanım |
|---|---:|---|
| `HZ` | 100 | 100 örnek/saniye |
| `ONCE` / `SONRA` | 50 / 50 | Tepeden önce ve sonra 0.5 saniye |
| `ESIK_G` | 1.6 g | Hareket olasılığı için ivme eşik değeri |
| `MIN_ARA` | 30 örnek | İki algılanan hareket arasındaki minimum süre |

Eşik düşükse gereksiz hareket algılanabilir. Yüksekse hafif hareketler kaçabilir. Ayar değiştikten sonra model yeniden eğitilmeli ve kartta yeni `model_veri.h` kullanılmalıdır.

## Önerilen Çalışma Akışı

```powershell
# 1. Veri toplama kartını yükle
# Arduino IDE: VeriToplama/VeriToplama.ino

# 2. Veri topla
python kaydet.py --kisi ali --hareket jab --tekrar 30
python kaydet.py --kisi ali --hareket duz --tekrar 30
python kaydet.py --kisi ali --hareket krose --tekrar 30
python kaydet.py --kisi ali --hareket aparkat --tekrar 30
python kaydet.py --kisi ali --hareket bosta --sure 90
python kaydet.py --kisi ali --hareket karisik --tekrar 40

# 3. Modeli eğit
python egit.py

# 4. Modeli karta aktar
python karta_aktar.py

# 5. Arduino IDE: BoksCihaz/BoksCihaz.ino dosyasını karta yükle

# 6. Kartta modeli doğrula
python dogrula.py

# 7. Flutter geliştirmesi için simülatörü çalıştır
python simulator.py
cd flutter_app
flutter pub get
flutter run
```

## Sorun Giderme

**Kart bulunamıyor**

- USB veri kablosu kullanın.
- Arduino IDE'de doğru COM portunu seçin.
- `VeriToplama.ino` veya `BoksCihaz.ino` düzgün yüklenmiş mi kontrol edin.
- `python kaydet.py --port COM5 ...` şeklinde portu açıkça verebilirsiniz.

**MPU6050 bulunamadı**

- 3V3, GND, GPIO 8 ve GPIO 9 bağlantılarını kontrol edin.
- `VCC` yerine 5V veya `3V3` dışında bir pin kullanmayın.
- SDA/SCL kablosu tersse firmware iki I2C yönünü otomatik denese de bağlantıyı düzeltin.

**Kayıtlarda hareket algılanmıyor**

- Hareketi komuttan sonra daha hızlı yapın.
- `ESIK_G` değerini düşürün.
- Sensörü gardda sabit tutun ve aynı yönü koruyun.
- `bosta` kaydında hareketleri çok yavaş yapmayın.

**Flutter karta bağlanamıyor**

- Telefonun `BoksTakip` ağına bağlı olduğundan emin olun.
- Kart AP adresinin `192.168.4.1` olduğundan emin olun.
- Mobil veriyi kapatın.
- Simülatörde kartın bilgisayar IP adresini uygulamada güncelleyin.
- Android için şeffaf WebSocket/HTTP erişiminin açık olduğuna emin olun.
