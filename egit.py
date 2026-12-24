"""veri/ham icindeki kayitlardan veri seti olusturur, modeli egitir ve degerlendirir.

    python egit.py

Cikti:
  model/veri_seti.npz   -> pencereler (N x 100 x 6), etiketler, oturum/kisi bilgisi
                           (ileride baska bir model, ornegin telefona TFLite, egitmek icin)
  model/boks_model.joblib -> egitilmis model (analiz.py kullanir)
"""
import collections
import os

import joblib
import numpy as np
from sklearn.ensemble import ExtraTreesClassifier
from sklearn.metrics import classification_report, confusion_matrix

import ortak

# Modele ogretilmeyecek hareketler (karisik kayitlarin icindekiler de atlanir).
# Geri almak icin: HARIC = set()
HARIC = {"duz"}

# Sensor her seferinde biraz farkli aciyla takiliyor. Her ornegin dondurulmus kopyalari da
# ogretilir ki model takilis acisina takilmasin (derece; x, y, z ekseni).
KOPYA = 10
ACI = (20, 60, 20)


def dondur(w, aci):
    """Pencereyi, sensor x/y/z ekseninde 'aci' derece donuk takilmis gibi cevirir."""
    a, b, c = np.radians(aci)
    rx = np.array([[1, 0, 0], [0, np.cos(a), -np.sin(a)], [0, np.sin(a), np.cos(a)]])
    ry = np.array([[np.cos(b), 0, np.sin(b)], [0, 1, 0], [-np.sin(b), 0, np.cos(b)]])
    rz = np.array([[np.cos(c), -np.sin(c), 0], [np.sin(c), np.cos(c), 0], [0, 0, 1]])
    m = (rz @ ry @ rx).T
    return np.hstack([w[:, 0:3] @ m, w[:, 3:6] @ m]).astype(np.float32)


def yeni_model():
    # Egitimde kullanilan model: 40 karar agacindan olusan ExtraTreesClassifier.
    # Agaclar dengeli sinif agirligiyla kurulur ve Farkli calismalarinda random_state sabit tutulur.
    # 40 agac: kartta ~150 KB yer tutar.
    return ExtraTreesClassifier(n_estimators=40, class_weight="balanced",
                                min_samples_leaf=15, random_state=0, n_jobs=-1)


def veri_seti_olustur():
    # Ham kayitlardan ornek pencere ve etiket listeleri olusturulur.
    # Her pencerenin orijinal oturumu, kisi ve kayittaki konumu da ayrim olarak saklanir;
    # bunlar model egitiminde degil, olcme/grup ayrimi ve raporlama icin kullanilir.
    X, y, oturum, kisi, yer = [], [], [], [], []
    kayitlar = ortak.tum_kayitlar()
    if not kayitlar:
        raise SystemExit("veri/ham klasorunde kayit yok. Once kaydet.py ile veri topla.")
    print(f"{len(kayitlar)} kayit okunuyor...")
    for s, yol in enumerate(kayitlar):
        meta, x = ortak.kayit_yukle(yol)
        a = ortak.ivme_buyuklugu(x)
        h = meta["hareket"]
        if h in HARIC:
            print(f"  {os.path.basename(yol)[:-5]:45s} -> atlandi ({h})")
            continue
        alinan = 0
        if h == ortak.BOSTA:
            # Uygulamada da ayni algilayici calisacak: bosta iken esigi asan her an "yumruk degil" ornegi
            konumlar = ortak.tepeler(a)
            # Az sayida rastgele pencere de ekle (sinif bos kalmasin)
            rng = np.random.default_rng(s)
            if len(x) > ortak.PENCERE * 2:
                konumlar += list(rng.integers(ortak.ONCE, len(x) - ortak.SONRA, size=10))
        else:
            konumlar = []
            arama = int(meta.get("arama_sn", 1.5) * ortak.HZ)
            etiketler = meta.get("etiketler") or [h] * len(meta["isaretler"])
            for c, e in zip(meta["isaretler"], etiketler):
                if e in HARIC:
                    continue
                bas = max(0, c - 20)
                bolge = a[bas: c + arama]
                if len(bolge) and bolge.max() >= ortak.ESIK_G:
                    konumlar.append((bas + int(np.argmax(bolge)), e))
        for k in konumlar:
            k, e = k if isinstance(k, tuple) else (k, h)
            w = ortak.pencere(x, k)
            if w is None:
                continue
            X.append(w); y.append(e); oturum.append(s); kisi.append(meta["kisi"])
            yer.append(k / len(x))
            alinan += 1
        print(f"  {os.path.basename(yol)[:-5]:45s} -> {alinan} ornek")
    return np.array(X), np.array(y), np.array(oturum), np.array(kisi), np.array(yer)


def main():
    # 1) Ham kayitlari yukle ve pencerelere ayir. W sensor pencereleri, y hareket etiketlerini tutar.
    W, y, oturum, kisi, yer = veri_seti_olustur()
    sayim = collections.Counter(str(v) for v in y)
    print("\nSinif basina ornek:", dict(sayim))
    if len(sayim) < 2:
        raise SystemExit("En az 2 farkli hareket (ornegin jab ve bosta) kaydetmelisin.")
    az = [h for h, n in sayim.items() if n < 10]
    if az:
        print(f"UYARI: Su siniflarda 10'dan az ornek var: {az}. Sonuclar guvenilir olmaz.")

    os.makedirs(ortak.MODEL_KLASOR, exist_ok=True)
    # Ham on islenmis veri seti model egitiminden bagimsiz olarak NPZ dosyasina kaydedilir.
    np.savez_compressed(os.path.join(ortak.MODEL_KLASOR, "veri_seti.npz"),
                        pencereler=W, etiketler=y, oturum=oturum, kisi=kisi,
                        kanallar=np.array(ortak.KANALLAR), hz=ortak.HZ)

    # 2) Her sensor penceresinden ortak.ozellikler() ile sayisal ozellikler hesaplanir.
    # Bu ozellik matrisi ExtraTrees modelinin girdisidir.
    F = np.stack([ortak.ozellikler(w) for w in W])
    # 3) Veriyi sensorun farkli takilma acilarina karsi daha dayanikli yapmak icin
    # her ornekten rastgele donuslu ek kopyalar uretilir.
    print(f"Her ornekten {KOPYA} dondurulmus kopya uretiliyor...")
    rng = np.random.default_rng(0)
    # FK[i]: i. ornegin ozellikleri + o ornegin dondurulmus kopyalarinin ozellikleri.
    FK = np.stack([[f] + [ortak.ozellikler(dondur(w, [rng.uniform(-a, a) for a in ACI])) for _ in range(KOPYA)]
                   for w, f in zip(W, F)])

    def egit(sec):
        # Modelin egitildigi yer: sec ile secilen kayitlarin tum orijinal ve kopya ozellikleri
        # yeni_model() ile olusturulan ExtraTreesClassifier'a fit edilir.
        return yeni_model().fit(np.concatenate(FK[sec]), np.repeat(y[sec], KOPYA + 1))

    def olc(grup):
        """Her grubu sirayla disarida birakip kalanlarla egitir. Kopyalar teste hic girmez."""
        tahmin, guven = np.full(len(y), "?", dtype=object), np.zeros(len(y))
        for g in sorted(set(grup)):
            test = grup == g
            if len(set(y[~test])) < 2:
                continue
            m = egit(~test)
            o = m.predict_proba(F[test])
            tahmin[test], guven[test] = m.classes_[o.argmax(1)], o.max(1)
        return tahmin.astype(str), guven

    # ---- Degerlendirme: model hic gormedigi kayitlarda ne kadar dogru?
    # Her kayit sirayla disarida birakilir. Bosta kaydi az oldugu icin 3 parcaya bolunur.
    grup = np.array([f"{s}_{min(2, int(3 * p)) if h == ortak.BOSTA else 0}" for s, p, h in zip(oturum, yer, y)])
    tahmin, guven = olc(grup)
    siniflar = sorted(sayim)
    yumruk = y != ortak.BOSTA
    print("\nDegerlendirme: her kayit, kendisi haric digerleriyle egitilen modelle test edildi.")
    if yumruk.any():
        print(f"Yumruk dogrulugu: {(tahmin == y)[yumruk].mean():.1%}   (emin olunamayan, 'belirsiz': "
              f"{(guven[yumruk] < 0.5).mean():.1%})")
    if (~yumruk).any():
        print(f"Bosta dogrulugu:  {(tahmin == y)[~yumruk].mean():.1%}")
        hareketli = [s for s in set(oturum) if ((oturum == s) & ~yumruk).sum() >= 25]
        if len(hareketli) < 2:
            print("  DIKKAT: Hareketli bosta kaydi 2'den az; bosta sonucu iyimser. Bir tane daha kaydet.")
    print("\nKayit bazinda (dusuk olan kayitta sensor farkli takilmis olabilir):")
    for s in sorted(set(oturum)):
        m = oturum == s
        print(f"  {os.path.basename(ortak.tum_kayitlar()[s])[:-5]:35s} {(tahmin == y)[m].mean():6.0%}  ({m.sum()} ornek)")
    print()
    print(classification_report(y, tahmin, labels=siniflar, zero_division=0))
    cm = confusion_matrix(y, tahmin, labels=siniflar)
    print("Karisiklik matrisi (satir = gercek, sutun = tahmin):")
    gen = max(len(s) for s in siniflar) + 2
    print(" " * gen + "".join(f"{s[:8]:>9s}" for s in siniflar))
    for s, satir in zip(siniflar, cm):
        print(f"{s:<{gen}s}" + "".join(f"{v:9d}" for v in satir))

    if len(set(kisi)) >= 2:
        print("\nKisi bazli test (bir kisiyi disarida birakip digerleriyle egitince):")
        t, _ = olc(kisi)
        for k in sorted(set(kisi)):
            print(f"  {k:12s}: %{(t == y)[kisi == k].mean() * 100:.0f}")

    # ---- Son model: tum veriyle
    # Degerlendirme bittikten sonra kaydedilecek nihai model, hicbir ornek disari birakilmadan
    # tum orijinal ve donuslu kopyalarla tekrar egitilir.
    model = egit(np.ones(len(y), bool))
    siniflar = [str(s) for s in model.classes_]
    joblib.dump({"model": model, "siniflar": siniflar,
                 "ayarlar": {"HZ": ortak.HZ, "ONCE": ortak.ONCE, "SONRA": ortak.SONRA,
                             "ESIK_G": ortak.ESIK_G, "MIN_ARA": ortak.MIN_ARA}},
                os.path.join(ortak.MODEL_KLASOR, "boks_model.joblib"))
    print(f"\nModel kaydedildi: model/boks_model.joblib  ({len(y)} ornek, siniflar: {siniflar})")


if __name__ == "__main__":
    main()