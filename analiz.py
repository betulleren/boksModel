"""Uygulamanin yapacagi isin aynisi: "Baslat" -> verilen sure boyunca kaydet -> hangi hareketler yapildi?

Canli (kart takili):   python analiz.py --sure 30
Kayitli dosyadan:      python analiz.py --dosya veri/ham/ali_jab_20261216_120000.csv
"""
import argparse
import collections
import json
import time

import joblib
import numpy as np

import ortak

GUVEN_ESIGI = 0.5   # model bundan az eminse "belirsiz" der


def analiz_et(x, paket):
    model, ayar = paket["model"], paket["ayarlar"]
    a = ortak.ivme_buyuklugu(x)
    sonuclar = []
    for k in ortak.tepeler(a, ayar["ESIK_G"], ayar["MIN_ARA"]):
        w = ortak.pencere(x, k)
        if w is None:
            continue
        olas = model.predict_proba([ortak.ozellikler(w)])[0]
        i = int(np.argmax(olas))
        etiket = model.classes_[i]
        if etiket == ortak.BOSTA:
            continue
        if olas[i] < GUVEN_ESIGI:
            etiket = "belirsiz"
        sonuclar.append({"zaman_sn": round(k / ayar["HZ"], 2), "hareket": etiket,
                         "guven": round(float(olas[i]), 2), "guc_g": round(float(a[k]), 1)})
    return sonuclar


def rapor(sonuclar, sure):
    print("\nZaman     Hareket      Guven   Guc")
    for s in sonuclar:
        dk, sn = divmod(s["zaman_sn"], 60)
        print(f"{int(dk):02d}:{sn:04.1f}   {s['hareket']:<12s} %{s['guven'] * 100:3.0f}   {s['guc_g']:.1f} g")
    say = collections.Counter(s["hareket"] for s in sonuclar)
    print(f"\nToplam {len(sonuclar)} hareket, {sure:.0f} sn  (dakikada {len(sonuclar) / max(sure, 1) * 60:.0f})")
    for h, n in say.most_common():
        guc = [s["guc_g"] for s in sonuclar if s["hareket"] == h]
        print(f"  {h:<12s} {n:3d}   ort. guc {np.mean(guc):.1f} g")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--sure", type=float, default=30)
    p.add_argument("--dosya", default=None)
    p.add_argument("--port", default=None)
    p.add_argument("--json", default=None, help="sonucu bu dosyaya da yaz")
    a = p.parse_args()

    paket = joblib.load(f"{ortak.MODEL_KLASOR}/boks_model.joblib")

    if a.dosya:
        d = np.loadtxt(a.dosya, delimiter=",", skiprows=1, ndmin=2)
        x = d[:, 2:8].astype(np.float32)
    else:
        kart = ortak.Kart(a.port)
        time.sleep(1.0)
        input(f"\n{a.sure:.0f} sn analiz. Baslamak icin Enter...")
        ortak.bip(1000, 200)
        kart.baslat()
        bitis = time.time() + a.sure
        while time.time() < bitis:
            print(f"\r  Kalan: {bitis - time.time():4.0f} sn ", end="", flush=True)
            time.sleep(0.5)
        ortak.bip(700, 400)
        x = kart.durdur()[:, 2:8]
        kart.kapat()

    sure = len(x) / paket["ayarlar"]["HZ"]
    sonuclar = analiz_et(x, paket)
    rapor(sonuclar, sure)
    if a.json:
        with open(a.json, "w", encoding="utf-8") as f:
            json.dump({"sure_sn": sure, "hareketler": sonuclar}, f, ensure_ascii=False, indent=1)


if __name__ == "__main__":
    main()
