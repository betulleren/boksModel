"""Etiketli veri kaydi.

Tek hareket (ornek: 30 jab):
    python kaydet.py --kisi ali --hareket jab --tekrar 30
  Her bip sesinde bir kez o hareketi yap.

Karisik (EN ONEMLISI - gercek kullanima en yakin):
    python kaydet.py --kisi ali --hareket karisik --tekrar 40
  Bilgisayar her seferinde rastgele bir hareketin adini SOYLER (ve ekrana yazar); onu yap.
  Hangi hareketlerin sorulacagi: --hareketler jab,duz,krose,aparkat

Bosta (yumruk OLMAYAN ama hizli hareketler):
    python kaydet.py --kisi ali --hareket bosta --sure 90

Dosyalar: veri/ham/<kisi>_<hareket>_<tarih>.csv + .json
"""
import argparse
import datetime
import json
import os
import random
import time

import numpy as np

import ortak

ARAMA = 2.0   # komuttan sonra hareketin aranacagi sure (sn)


def kaydi_kontrol_et(x, isaretler, hareket, etiketler=None):
    """Kayit bittiginde hizli kalite raporu."""
    a = ortak.ivme_buyuklugu(x)
    sure = len(x) / ortak.HZ
    print(f"\n  Kayit: {len(x)} ornek, {sure:.1f} sn, en yuksek ivme {a.max():.1f} g")
    if hareket == ortak.BOSTA:
        n = len(ortak.tepeler(a))
        print(f"  Esigi ({ortak.ESIK_G} g) asan {n} an var. Bunlar 'yumruk degil' ornegi olarak kullanilir.")
        if n < 15:
            print("  UYARI: Cok az! Bosta kaydinda HIZLI ama yumruk olmayan hareketler yapmalisin:")
            print("         kollari silkele, sicra, gardi hizla degistir, kolu hizla indir/kaldir, omuz cevir.")
            print("         Bu kaydi silip tekrar yapman iyi olur.")
        return
    tepeler = []
    for c in isaretler:
        bolge = a[max(0, c - 20): c + int(ARAMA * ortak.HZ)]
        tepeler.append(bolge.max() if len(bolge) else 0)
    tepeler = np.array(tepeler)
    bulunan = int((tepeler >= ortak.ESIK_G).sum())
    print(f"  {len(isaretler)} komuttan {bulunan} tanesinde hareket algilandi.")
    if etiketler:
        for h in sorted(set(etiketler)):
            m = np.array(etiketler) == h
            print(f"    {h:<10s} {m.sum():3d} komut, algilanan {int((tepeler[m] >= ortak.ESIK_G).sum()):3d}, "
                  f"ort. guc {tepeler[m].mean():.1f} g")
    elif len(tepeler):
        print(f"  Guc: ortalama {tepeler.mean():.1f} g, en dusuk {tepeler.min():.1f}, en yuksek {tepeler.max():.1f}")
    if bulunan < 0.8 * len(isaretler):
        print(f"  UYARI: Bircok tekrar algilanmadi. Daha hizli yap ya da ESIK_G'yi "
              f"(simdi {ortak.ESIK_G} g) ortak.py'de dusur.")


def yon_kontrol(x):
    """Kaydin ilk 1.5 sn'si (gard, hareketsiz) ile sensorun takilis yonunu olcer ve ilk kayitla karsilastirir."""
    bas = x[:150]
    a = ortak.ivme_buyuklugu(bas)
    v = bas[:, :3].mean(0)
    if a.std() > 0.15 or abs(np.linalg.norm(v) - 1) > 0.2:
        print("  Yon kontrolu yapilamadi: kaydin basinda gardda hareketsiz beklemedin.")
        return None
    v = v / np.linalg.norm(v)
    ref_yol = os.path.join(os.path.dirname(ortak.HAM_KLASOR), "yon_referansi.json")
    if not os.path.exists(ref_yol):
        with open(ref_yol, "w") as f:
            json.dump({"yercekimi": v.tolist()}, f)
        print(f"  Sensor yonu referans olarak kaydedildi: {np.round(v, 2)}")
        return v.tolist()
    with open(ref_yol) as f:
        ref = np.array(json.load(f)["yercekimi"])
    aci = np.degrees(np.arccos(np.clip(np.dot(v, ref), -1, 1)))
    if aci > 30:
        print(f"  !!! UYARI: Sensor ilk kayittan {aci:.0f} derece farkli takilmis ya da gardin farkli.")
        print("  !!! Bu kayit modeli bozar. Sensoru ayni yone cevir, kaydi sil ve tekrarla.")
    else:
        print(f"  Sensor yonu tamam (referanstan {aci:.0f} derece fark).")
    return v.tolist()


def main():
    p = argparse.ArgumentParser(description="BoksModel veri kaydi")
    p.add_argument("--kisi", required=True, help="kaydi yapan kisi (kucuk harf, bosluksuz)")
    p.add_argument("--hareket", required=True, help="jab, duz, krose, aparkat, bosta ya da karisik")
    p.add_argument("--hareketler", default="jab,duz,krose,aparkat", help="karisik modda sorulacak hareketler")
    p.add_argument("--kol", default="sag", choices=["sol", "sag"], help="sensor hangi kolda")
    p.add_argument("--tekrar", type=int, default=30, help="kac komut verilecek")
    p.add_argument("--aralik", type=float, default=2.5, help="komutlar arasi saniye")
    p.add_argument("--sure", type=float, default=90, help="bosta kaydi suresi (sn)")
    p.add_argument("--port", default=None)
    p.add_argument("--hemen", action="store_true", help="Enter beklemeden geri sayima basla")
    a = p.parse_args()
    hareket = a.hareket.strip().lower()
    karisik = hareket == "karisik"
    liste = [h.strip() for h in a.hareketler.split(",") if h.strip()]

    os.makedirs(ortak.HAM_KLASOR, exist_ok=True)
    kart = ortak.Kart(a.port)
    ses = ortak.Konusmaci() if karisik else None
    time.sleep(1.0)

    print("\n" + "=" * 60)
    if hareket == ortak.BOSTA:
        print(f"  BOSTA kaydi: {a.sure:.0f} sn. YUMRUK ATMA, ama HAREKETSIZ de durma!")
        print("  Kollarini silkele, sicra, gardi hizla degistir, kolunu hizla indir/kaldir,")
        print("  omuz cevir, yuzunu sil, adim at... Hizli ama yumruk olmayan her sey.")
    elif karisik:
        print(f"  KARISIK kayit: {a.tekrar} komut. Hareketler: {', '.join(liste)}")
        print("  Bilgisayar hareketin adini soyler: hemen o hareketi BIR kez yap, garda don.")
        print("  Gucunu degistir: bazen hafif, bazen sert. Ayaklarin da hareket edebilir.")
    else:
        print(f"  '{hareket}' kaydi: {a.tekrar} tekrar, {a.aralik} sn arayla.")
        print("  Her bipte BIR kez hareketi yap, sonra gard pozisyonuna don.")
        print("  Gucunu degistir: bazen hafif, bazen orta, bazen sert.")
    if not a.hemen:
        print("  Baslamak icin Enter'a bas (iptal: Ctrl+C)")
    print("=" * 60)
    if not a.hemen:
        input()

    for i in (3, 2, 1):
        print(f"  {i}...")
        ortak.bip(500, 100)
        time.sleep(0.9)

    kart.baslat()
    isaretler, etiketler = [], []
    print("  Gard al ve 1.5 sn kipirdama (sensor yonu olculuyor)...")
    try:
        if hareket == ortak.BOSTA:
            time.sleep(1.5)
            ortak.bip(900, 150)
            bitis = time.time() + a.sure
            while time.time() < bitis:
                print(f"\r  Kalan: {bitis - time.time():4.0f} sn  ", end="", flush=True)
                time.sleep(0.5)
            print()
        else:
            time.sleep(1.5)
            # karisik modda her hareket esit sayida, rastgele sirayla
            if karisik:
                sira = (liste * (a.tekrar // len(liste) + 1))[:a.tekrar]
                random.shuffle(sira)
            for i in range(a.tekrar):
                isaretler.append(len(kart.ornekler))     # komut anindaki ornek sirasi
                if karisik:
                    etiketler.append(sira[i])
                    ses.soyle(sira[i])
                    print(f"  [{i + 1:2d}/{a.tekrar}]  >>> {sira[i].upper()} <<<")
                    time.sleep(a.aralik + 0.3 + random.uniform(0, 0.8))
                else:
                    ortak.bip(1200, 120)
                    print(f"  [{i + 1:2d}/{a.tekrar}]  VUR!")
                    time.sleep(a.aralik + random.uniform(0, 0.6))  # tahmin edip erken vurma
            time.sleep(1.0)
    except KeyboardInterrupt:
        print("\n  Erken durduruldu, o ana kadarki kayit saklanacak.")
        etiketler = etiketler[:len(isaretler)]
    veri = kart.durdur()
    kart.kapat()
    if ses:
        ses.kapat()

    if len(veri) < ortak.HZ:
        raise SystemExit("Neredeyse hic veri gelmedi; kayit saklanmadi.")

    kayip = int(veri[-1, 0] + 1 - len(veri))
    if kayip > 0:
        print(f"  Not: {kayip} ornek kayip ({kayip / len(veri):.1%}).")

    tarih = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    ad = f"{a.kisi}_{hareket}_{tarih}"
    csv_yolu = os.path.join(ortak.HAM_KLASOR, ad + ".csv")
    np.savetxt(csv_yolu, veri, delimiter=",", fmt=["%d", "%d"] + ["%.3f"] * 3 + ["%.1f"] * 3,
               header="sira,ms," + ",".join(ortak.KANALLAR), comments="")
    meta = {
        "kisi": a.kisi, "hareket": hareket, "kol": a.kol, "tarih": tarih,
        "hz": ortak.HZ, "isaretler": isaretler, "ornek_sayisi": int(len(veri)),
        "arama_sn": ARAMA,
        "yercekimi": yon_kontrol(veri[:, 2:8]),
    }
    if karisik:
        meta["etiketler"] = etiketler
    with open(os.path.join(ortak.HAM_KLASOR, ad + ".json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, indent=1)

    kaydi_kontrol_et(veri[:, 2:8], isaretler, hareket, etiketler if karisik else None)
    print(f"  Kaydedildi: veri/ham/{ad}.csv\n")


if __name__ == "__main__":
    main()
