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
from sklearn.ensemble import RandomForestClassifier
from sklearn.metrics import classification_report, confusion_matrix
from sklearn.model_selection import StratifiedGroupKFold, StratifiedKFold, cross_val_predict

import ortak


def veri_seti_olustur():
    X, y, oturum, kisi = [], [], [], []
    kayitlar = ortak.tum_kayitlar()
    if not kayitlar:
        raise SystemExit("veri/ham klasorunde kayit yok. Once kaydet.py ile veri topla.")
    print(f"{len(kayitlar)} kayit okunuyor...")
    for s, yol in enumerate(kayitlar):
        meta, x = ortak.kayit_yukle(yol)
        a = ortak.ivme_buyuklugu(x)
        h = meta["hareket"]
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
            alinan += 1
        print(f"  {os.path.basename(yol)[:-5]:45s} -> {alinan} ornek")
    return np.array(X), np.array(y), np.array(oturum), np.array(kisi)


def main():
    W, y, oturum, kisi = veri_seti_olustur()
    sayim = collections.Counter(str(v) for v in y)
    print("\nSinif basina ornek:", dict(sayim))
    if len(sayim) < 2:
        raise SystemExit("En az 2 farkli hareket (ornegin jab ve bosta) kaydetmelisin.")
    az = [h for h, n in sayim.items() if n < 10]
    if az:
        print(f"UYARI: Su siniflarda 10'dan az ornek var: {az}. Sonuclar guvenilir olmaz.")

    os.makedirs(ortak.MODEL_KLASOR, exist_ok=True)
    np.savez_compressed(os.path.join(ortak.MODEL_KLASOR, "veri_seti.npz"),
                        pencereler=W, etiketler=y, oturum=oturum, kisi=kisi,
                        kanallar=np.array(ortak.KANALLAR), hz=ortak.HZ)

    F = np.stack([ortak.ozellikler(w) for w in W])
    model = RandomForestClassifier(n_estimators=300, class_weight="balanced",
                                   min_samples_leaf=2, random_state=0, n_jobs=-1)

    # ---- Degerlendirme: model hic gormedigi kayitlarda ne kadar dogru?
    oturum_say = collections.Counter()
    for h in sayim:
        oturum_say[h] = len(set(oturum[y == h]))
    en_az_oturum = min(oturum_say.values())
    en_az_ornek = min(sayim.values())
    kat = min(5, en_az_ornek)
    if en_az_oturum >= 2:
        kat = min(kat, en_az_oturum)
        cv = StratifiedGroupKFold(n_splits=kat, shuffle=True, random_state=0)
        tahmin = cross_val_predict(model, F, y, cv=cv, groups=oturum)
        print(f"\nDegerlendirme: {kat} katli, AYRI KAYITLAR uzerinde (gercekci).")
    elif kat >= 2:
        cv = StratifiedKFold(n_splits=kat, shuffle=True, random_state=0)
        tahmin = cross_val_predict(model, F, y, cv=cv)
        print(f"\nDegerlendirme: {kat} katli, ayni kayitlarin icinden (iyimser).")
        print("  Daha gercekci sonuc icin her hareketten en az 2 AYRI kayit yap.")
    else:
        tahmin = None
        print("\nDegerlendirme icin yeterli veri yok.")

    if tahmin is not None:
        siniflar = sorted(sayim)
        print(f"Dogruluk: {(tahmin == y).mean():.1%}\n")
        print(classification_report(y, tahmin, labels=siniflar, zero_division=0))
        cm = confusion_matrix(y, tahmin, labels=siniflar)
        print("Karisiklik matrisi (satir = gercek, sutun = tahmin):")
        gen = max(len(s) for s in siniflar) + 2
        print(" " * gen + "".join(f"{s[:8]:>9s}" for s in siniflar))
        for s, satir in zip(siniflar, cm):
            print(f"{s:<{gen}s}" + "".join(f"{v:9d}" for v in satir))

    if len(set(kisi)) >= 2:
        print("\nKisi bazli test (bir kisiyi disarida birakip digerleriyle egitince):")
        for k in sorted(set(kisi)):
            m = kisi == k
            if len(set(y[~m])) < 2:
                continue
            model.fit(F[~m], y[~m])
            print(f"  {k:12s}: %{(model.predict(F[m]) == y[m]).mean() * 100:.0f}")

    # ---- Son model: tum veriyle
    model.fit(F, y)
    siniflar = [str(s) for s in model.classes_]
    joblib.dump({"model": model, "siniflar": siniflar,
                 "ayarlar": {"HZ": ortak.HZ, "ONCE": ortak.ONCE, "SONRA": ortak.SONRA,
                             "ESIK_G": ortak.ESIK_G, "MIN_ARA": ortak.MIN_ARA}},
                os.path.join(ortak.MODEL_KLASOR, "boks_model.joblib"))
    print(f"\nModel kaydedildi: model/boks_model.joblib  ({len(y)} ornek, siniflar: {siniflar})")


if __name__ == "__main__":
    main()
