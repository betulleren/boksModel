# BoksModel: veri seti toplama ve model eğitimi

Amaç: Kullanıcı "Başlat" dediğinde, verilen süre içinde hangi boks hareketlerini yaptığını çıkarmak.

## Nasıl çalışır

```
sensör (100 Hz) → |ivme| tepesi bul → tepe çevresinden 1 sn pencere kes → özellik çıkar → model → hareket
```

- **Algılayıcı:** İvme 2 g'yi aşınca "burada bir hareket olabilir" der. Bu basit bir kuraldır.
- **Model:** O pencerenin hangi hareket olduğunu söyler: `jab`, `duz`, `krose`, `aparkat`, …
- **"bosta" sınıfı:** Yumruk olmayan her şeyi temsil eder: kol sallamak, adım atmak, gard değiştirmek. Model bunu tanırsa o hareket sayılmaz. Bu sınıf olmazsa her ani kol hareketi bir yumruk sanılır.

Uygulamanda da aynı adımlar uygulanmalı. Sıra `ortak.py` içinde: `tepeler` → `pencere` → `ozellikler`.

## Dosyalar

| Dosya | Ne yapar |
|---|---|
| `VeriToplama/VeriToplama.ino` | Karta yüklenir. Ham sensör verisini USB'den gönderir. Wi-Fi kapalı, işlemci 80 MHz, kart az ısınır. |
| `kaydet.py` | Etiketli kayıt alır. Her bip sesinde hareketi yaparsın. |
| `egit.py` | Kayıtlardan veri setini oluşturur, modeli eğitir ve doğruluğu raporlar. |
| `analiz.py` | Uygulamanın yapacağı işi yapar: X saniye kaydeder ve hareketleri listeler. |
| `ortak.py` | Ortak ayarlar: pencere boyu, eşik, özellikler. |
| `veri/ham/` | Kayıtlar. Her kayıt bir `.csv` (veri) ve bir `.json` (etiket ve bip anları) dosyasından oluşur. |
| `model/` | `veri_seti.npz` (tüm pencereler) ve `boks_model.joblib`. |

## Kurulum (bir kez)

```powershell
cd BoksModel
python -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt
```

## Kayıt protokolü

**Sensörü her seferinde aynı kola, aynı yere ve aynı yöne tak.** Örneğin bilekte, çip yukarı bakacak, kablo dirseğe doğru. Yön değişirse model şaşırır.

1. Kartı masaya koyup tak. Açılışta 2 saniye kıpırdatma, kart jiroskopu kalibre ediyor. Sonra koluna tak.
2. Her hareket için ayrı kayıt al:
   ```powershell
   python kaydet.py --kisi ali --hareket jab --tekrar 30
   python kaydet.py --kisi ali --hareket duz --tekrar 30
   python kaydet.py --kisi ali --hareket krose --tekrar 30
   python kaydet.py --kisi ali --hareket aparkat --tekrar 30
   python kaydet.py --kisi ali --hareket bosta --sure 90
   ```
   - Her bipte **bir kez** hareketi yap ve gard pozisyonuna dön. **Gücünü değiştir:** bazen hafif, bazen sert.
   - `bosta` kaydında yumruk atma ama **hareketsiz de durma.** Kollarını silkele, sıçra, gardı hızla değiştir, kolunu hızla indir. Hızlı ama yumruk olmayan her şey. Kayıt sonunda "eşiği aşan an" sayısı 15'in altındaysa kaydı tekrarla.
   - **Karışık kayıt (en önemlisi):** `python kaydet.py --kisi ali --hareket karisik --tekrar 40`. Bilgisayar rastgele bir hareketin adını söyler, sen hemen onu yaparsın. Gerçek kullanıma en yakın veri budur.
   - Her kaydın sonunda "30 bipten 28 tanesinde hareket algılandı" gibi bir kontrol satırı çıkar.
3. **Bunu farklı zamanlarda 2–3 kez tekrarla.** Örneğin bir gün dinlenmişken, bir gün yorgunken. Her harekete toplam 60–100 örnek iyi bir başlangıçtır.
4. Mümkünse **başka kişilere de kaydettir** (`--kisi` farklı olsun). Model yalnız seninle eğitilirse başkasında daha kötü çalışır.

Hareket adları serbest. `--hareket sol_krose` ya da `--hareket blok` da olabilir, yeter ki hep aynı yazılsın.

**Önemli:** Tek sensör sadece takılı olduğu kolu görür. Sağ koldaysa sol kolun jab'ını göremez.

## Eğitim

```powershell
python egit.py
```

Çıktıda şunlar yer alır:
- **Doğruluk.** Her hareketten en az 2 ayrı kayıt varsa, model hiç görmediği kayıtlarda test edilir. Bu gerçekçi bir sonuçtur.
- **Karışıklık matrisi.** Hangi hareket hangisiyle karışıyor? Kroşe ile aparkat karışıyorsa o ikisinden daha fazla, daha temiz örnek topla.
- **Kişi bazlı test.** Birden fazla kişi varsa, model hiç görmediği bir kişide ne kadar iyi çalışıyor?

## Deneme (uygulamanın yapacağı iş)

```powershell
python analiz.py --sure 30
```

30 saniye boyunca karışık hareketler yap. Bitince zaman çizelgesi ve hareket sayıları çıkar.

## Ayarlar (`ortak.py`)

- `ESIK_G = 2.0`: Hafif yumruklar algılanmıyorsa düşür, gereksiz algılama çoksa yükselt. Değiştirince yeniden eğit.
- `ONCE` / `SONRA`: Pencere boyu. Varsayılan tepeden önce 0,5 sn ve sonra 0,5 sn.

## Kart + uygulama (Wi-Fi)

| Dosya | Ne yapar |
|---|---|
| `BoksCihaz/BoksCihaz.ino` | Asıl kart programı. Hareketleri kartta tanır, `BoksTakip` Wi-Fi ağında WebSocket ile gönderir. |
| `BoksCihaz/model_veri.h` | Modelin C hali. `karta_aktar.py` üretir, elle değiştirme. |
| `karta_aktar.py` | `model/boks_model.joblib` dosyasını `model_veri.h`'ye çevirir. |
| `dogrula.py` | Karttaki model Python'la aynı sonucu veriyor mu? Kayıtları USB'den karta gönderip karşılaştırır. |
| `simulator.py` | Kart yokken uygulamayı geliştirmek için kart gibi davranan WebSocket sunucusu. |
| `PROTOKOL.md` | Uygulamanın göndereceği ve alacağı mesajlar. |

**Modeli yeniden eğittikten sonra:**
```powershell
.venv\Scripts\python.exe egit.py
```
```powershell
.venv\Scripts\python.exe karta_aktar.py
```
Ardından `BoksCihaz.ino`'yu Arduino IDE ile karta yükle (gerekli kütüphane: **WebSockets**, Markus Sattler). Son olarak doğrula:
```powershell
.venv\Scripts\python.exe dogrula.py
```

**Not:** Kartta BoksCihaz yüklüyken `kaydet.py` çalışmaz. Yeni veri toplamak için önce `VeriToplama.ino`'yu yükle.

## Uygulamaya taşıma (sonraki adım)

`model/veri_seti.npz` ham pencereleri içerir. Uygulama hangi platformda yazılacaksa, bu veriyle oraya uygun bir model üretilir:
- **Telefonda (Android/iOS/Flutter):** Aynı veriyle küçük bir 1D-CNN eğitilip **TensorFlow Lite**'a çevrilir.
- **Kartın içinde:** Model C koduna çevrilir. Kart sadece "jab, 4.1 g" gibi sonuçları Bluetooth'tan gönderir.
