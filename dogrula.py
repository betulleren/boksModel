"""Karttaki modelin Python'daki modelle ayni sonucu verdigini kontrol eder.

    python dogrula.py

Kartta BoksCihaz yuklu ve USB ile bagli olmali. Kayitlar seri porttan karta gonderilir,
kart her birini kendi algilayici + modeliyle isler; sonuclar Python'unkiyle karsilastirilir.
"""
import argparse
import os
import threading
import time

import joblib
import numpy as np

import ortak


def python_sonucu(x, paket):
    ayar, model = paket["ayarlar"], paket["model"]
    a = ortak.ivme_buyuklugu(x)
    out = []
    for k in ortak.tepeler(a, ayar["ESIK_G"], ayar["MIN_ARA"]):
        w = ortak.pencere(x, k)
        if w is None:
            continue
        olas = model.predict_proba([ortak.ozellikler(w)])[0]
        e = int(np.argmax(olas))
        out.append((k, paket["siniflar"][e], float(olas[e])))
    return out


class Okuyucu:
    def __init__(self, ser):
        self.ser = ser
        self.satirlar = []
        self.ack = 0
        self.calis = True
        threading.Thread(target=self._oku, daemon=True).start()

    def _oku(self):
        while self.calis:
            s = self.ser.readline().decode("ascii", "ignore").strip()
            if not s:
                continue
            if s.startswith("K,"):
                self.ack = int(s[2:])
            else:
                self.satirlar.append(s)

    def bekle(self, onek, sure=10):
        bitis = time.time() + sure
        while time.time() < bitis:
            for s in self.satirlar:
                if s.startswith(onek):
                    return s
            time.sleep(0.05)
        return None


def kart_sonucu(ser, oku, ham):
    oku.satirlar.clear()
    oku.ack = 0
    ser.write(b"TEST\n")
    if not oku.bekle("TEST_HAZIR"):
        raise SystemExit("Kart test moduna girmedi. BoksCihaz yuklu mu?")
    oku.satirlar.clear()
    # 50'serli parcalar halinde gonder, kart her parcayi onaylayinca devam et (tampon tasmasin)
    for bas in range(0, len(ham), 50):
        parca = ham[bas:bas + 50]
        ser.write("".join(f"S,{s}\n" for s in parca).encode())
        gonderilen = bas + len(parca)
        if len(parca) == 50:
            bitis = time.time() + 10
            while oku.ack < gonderilen and time.time() < bitis:
                time.sleep(0.001)
    ser.write(b"END\n")
    son = oku.bekle("TEST_BITTI", 30)
    if not son:
        raise SystemExit("Kart TEST_BITTI gondermedi.")
    alinan = int(son.split(",")[1])
    if alinan != len(ham):
        print(f"  UYARI: {len(ham)} ornek gonderildi, kart {alinan} aldi.")
    out = []
    for s in oku.satirlar:
        if s.startswith("H,"):
            _, k, etiket, guven, _ = s.split(",")
            out.append((int(k), etiket, float(guven)))
    return out


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--port", default=None)
    p.add_argument("--dosya", nargs="*", help="sadece bu kayitlar (.json)")
    a = p.parse_args()

    import serial
    paket = joblib.load(os.path.join(ortak.MODEL_KLASOR, "boks_model.joblib"))
    ser = serial.Serial()
    ser.port = a.port or ortak.port_bul()
    ser.baudrate = 115200
    ser.timeout = 0.1
    ser.rts = False
    ser.dtr = True
    ser.open()
    time.sleep(0.5)
    oku = Okuyucu(ser)

    dosyalar = a.dosya or ortak.tum_kayitlar()
    top_py = top_esles = top_etiket = 0
    guven_fark = []
    for yol in dosyalar:
        meta, x = ortak.kayit_yukle(yol)
        csv = yol[:-5] + ".csv"
        with open(csv) as f:
            ham = [",".join(s.strip().split(",")[2:8]) for s in f.readlines()[1:] if s.strip()]
        py = python_sonucu(x, paket)
        kt = kart_sonucu(ser, oku, ham)
        kart_k = {k: (e, g) for k, e, g in kt}
        esles = sum(1 for k, _, _ in py if k in kart_k)
        ayni = sum(1 for k, e, _ in py if k in kart_k and kart_k[k][0] == e)
        guven_fark += [abs(g - kart_k[k][1]) for k, _, g in py if k in kart_k]
        print(f"{os.path.basename(yol)[:-5]:32s} python {len(py):3d} tepe | kart {len(kt):3d} | "
              f"ayni yerde {esles:3d} | ayni etiket {ayni:3d}")
        top_py += len(py); top_esles += esles; top_etiket += ayni
    oku.calis = False
    ser.close()
    if top_py:
        print(f"\nTOPLAM: {top_py} tepe, kart ayni yerde {top_esles} (%{top_esles / top_py * 100:.1f}), "
              f"ayni etiket {top_etiket} (%{top_etiket / top_py * 100:.1f})")
        if guven_fark:
            print(f"Guven farki: ortalama {np.mean(guven_fark):.4f}, en fazla {np.max(guven_fark):.4f}")


if __name__ == "__main__":
    main()
