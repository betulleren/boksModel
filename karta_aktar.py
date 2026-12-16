"""Egitilmis modeli (model/boks_model.joblib) kartin okuyacagi C dosyasina cevirir.

    python karta_aktar.py

Cikti: BoksCihaz/model_veri.h  -> sonra BoksCihaz.ino'yu Arduino IDE ile karta yukle.
Modeli her yeniden egittiginde bu adimi tekrarla.
"""
import datetime
import os

import joblib
import numpy as np

import ortak

CIKTI = os.path.join(ortak.KLASOR, "BoksCihaz", "model_veri.h")


def alt_float32(t):
    """t'ye esit ya da kucuk en buyuk float32: float32 x icin  x <= t  <=>  x <= alt_float32(t)."""
    f = np.float32(t)
    if float(f) > t:
        f = np.nextafter(f, np.float32(-np.inf))
    return float(f)


def cfloat(v, basamak=None):
    """C float sabiti: her zaman ondalik nokta ya da us icerir (orn. 1 -> 1.0f)."""
    s = repr(float(v)) if basamak is None else f"{float(v):.{basamak}g}"
    if not any(ch in s for ch in ".eE"):
        s += ".0"
    return s + "f"


def satirla(degerler, bicim, satir_basi=12):
    parcalar = [bicim(v) for v in degerler]
    return ",\n".join("  " + ", ".join(parcalar[i:i + satir_basi]) for i in range(0, len(parcalar), satir_basi))


def main():
    paket = joblib.load(os.path.join(ortak.MODEL_KLASOR, "boks_model.joblib"))
    model, ayar = paket["model"], paket["ayarlar"]
    siniflar = [str(s) for s in model.classes_]
    nf = model.n_features_in_
    beklenen = len(ortak.ozellikler(np.zeros((ortak.PENCERE, 6), np.float32)))
    assert nf == beklenen, f"Model {nf} ozellik bekliyor, ozellikler() {beklenen} uretiyor"

    agac_bas, oz, esik, sol, sag, yap = [], [], [], [], [], []
    for agac in model.estimators_:
        t = agac.tree_
        bas = len(oz)
        agac_bas.append(bas)
        for n in range(t.node_count):
            if t.children_left[n] == -1:           # yaprak
                v = t.value[n, 0].astype(np.float64)
                v = v / v.sum() if v.sum() > 0 else np.full(len(siniflar), 1 / len(siniflar))
                oz.append(-1); esik.append(0.0); sol.append(len(yap)); sag.append(0)
                yap.append(v)
            else:
                oz.append(int(t.feature[n])); esik.append(alt_float32(t.threshold[n]))
                sol.append(bas + int(t.children_left[n])); sag.append(bas + int(t.children_right[n]))

    bosta = siniflar.index(ortak.BOSTA) if ortak.BOSTA in siniflar else -1
    boyut = len(oz) * (2 + 4 + 4 + 4) + len(yap) * 4 * len(siniflar)
    surum = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")

    h = []
    h.append(f"// OTOMATIK URETILDI ({surum}) - elle degistirme. Yeniden uretmek icin: python karta_aktar.py")
    h.append(f"// {len(model.estimators_)} agac, {len(oz)} dugum, {len(yap)} yaprak, ~{boyut // 1024} KB")
    h.append("#pragma once")
    h.append("#include <stdint.h>")
    h.append(f'#define MODEL_SURUM "{surum}"')
    h.append(f"const int M_HZ = {ayar['HZ']}, M_ONCE = {ayar['ONCE']}, M_SONRA = {ayar['SONRA']}, M_MIN_ARA = {ayar['MIN_ARA']};")
    h.append(f"const float M_ESIK_G = {ayar['ESIK_G']}f;")
    h.append(f"const int M_NF = {nf}, M_NC = {len(siniflar)}, M_NT = {len(model.estimators_)}, M_BOSTA = {bosta};")
    h.append("const char* const M_SINIFLAR[M_NC] = {" + ", ".join(f'"{s}"' for s in siniflar) + "};")
    h.append("const int32_t M_AGAC_BAS[M_NT] = {\n" + satirla(agac_bas, str) + "\n};")
    h.append("const int16_t M_OZ[] = {\n" + satirla(oz, str, 20) + "\n};")
    h.append("const float M_ESIK[] = {\n" + satirla(esik, cfloat, 6) + "\n};")
    h.append("const int32_t M_SOL[] = {\n" + satirla(sol, str, 16) + "\n};")
    h.append("const int32_t M_SAG[] = {\n" + satirla(sag, str, 16) + "\n};")
    h.append(f"const float M_YAP[][{len(siniflar)}] = {{\n"
             + ",\n".join("  {" + ", ".join(cfloat(p, 7) for p in v) + "}" for v in yap) + "\n};")

    os.makedirs(os.path.dirname(CIKTI), exist_ok=True)
    with open(CIKTI, "w", encoding="ascii") as f:
        f.write("\n".join(h) + "\n")
    print(f"Yazildi: BoksCihaz/model_veri.h  ({len(model.estimators_)} agac, {len(oz)} dugum, ~{boyut // 1024} KB)")
    print(f"Siniflar: {siniflar}   esik={ayar['ESIK_G']} g   surum={surum}")
    print("Simdi BoksCihaz/BoksCihaz.ino'yu karta yukle.")


if __name__ == "__main__":
    main()
