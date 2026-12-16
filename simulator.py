"""Kart simulatoru: kart yokken Flutter uygulamasini gelistirmek icin.

    python simulator.py                 # ws://0.0.0.0:81
    python simulator.py --port 8765

Kartla AYNI protokolu konusur (PROTOKOL.md). "baslat" gelince veri/ham'daki gercek bir kaydi
gercek zamanli olarak modelden gecirir ve hareketleri tanidikca gonderir.
Kayit ya da model yoksa rastgele hareketler uretir.

Telefon ayni Wi-Fi'daysa adres: ws://<bu bilgisayarin IP'si>:81  (ipconfig ile bak)
Android emulator: ws://10.0.2.2:81
Windows ilk calistirmada guvenlik duvari izni sorabilir: "Ozel aglar" icin izin ver.
"""
import argparse
import asyncio
import glob
import json
import os
import random
import socket
import time

import numpy as np
import websockets

import ortak

PROTOKOL_SURUM = 1
GUVEN_ESIGI = 0.5


class Simulator:
    def __init__(self):
        self.istemciler = set()
        self.gorev = None
        self.ham_acik = False
        self.durum = {"calisiyor": False, "baslangic": 0.0, "sure": 60}
        self.model = None
        yol = os.path.join(ortak.MODEL_KLASOR, "boks_model.joblib")
        if os.path.exists(yol):
            import joblib
            self.model = joblib.load(yol)
        self.kayitlar = [p for p in ortak.tum_kayitlar() if "karisik" in p] or ortak.tum_kayitlar()
        kaynak = "gercek kayitlar + model" if (self.model and self.kayitlar) else "rastgele hareketler"
        print(f"Simulator kaynagi: {kaynak}")

    def siniflar(self):
        if self.model:
            return [s for s in self.model["siniflar"] if s != ortak.BOSTA]
        return ["aparkat", "duz", "jab", "krose"]

    def durum_mesaji(self):
        d = self.durum
        return {"tip": "durum", "surum": PROTOKOL_SURUM, "model": "simulator", "sensor": True,
                "calisiyor": d["calisiyor"],
                "gecen": round(time.time() - d["baslangic"], 1) if d["calisiyor"] else 0.0,
                "sure": d["sure"], "siniflar": self.siniflar(), "istemci": len(self.istemciler)}

    async def yayinla(self, m):
        metin = json.dumps(m, ensure_ascii=False)
        if m["tip"] != "ham":
            print("  ->", metin)
        for ws in list(self.istemciler):
            try:
                await ws.send(metin)
            except Exception:
                pass

    # ------------------------------------------------------------ antrenman
    async def antrenman(self, sure):
        d = self.durum
        d.update(calisiyor=True, baslangic=time.time(), sure=sure)
        await self.yayinla({"tip": "basladi", "sure": sure})
        sayilar, guc = {}, {}
        no = 0
        try:
            async for olay in self.olaylar(sure):
                if olay["tip"] == "ham":
                    if self.ham_acik:
                        await self.yayinla(olay)
                    continue
                no += 1
                olay["no"] = no
                await self.yayinla({"tip": "hareket", "no": no, "hareket": olay["hareket"],
                                    "guven": olay["guven"], "guc": olay["guc"], "t": olay["t"]})
                sayilar[olay["hareket"]] = sayilar.get(olay["hareket"], 0) + 1
                guc.setdefault(olay["hareket"], []).append(olay["guc"])
        except asyncio.CancelledError:
            pass
        gecen = time.time() - d["baslangic"]
        d["calisiyor"] = False
        toplam = sum(sayilar.values())
        await self.yayinla({"tip": "bitti", "sure": round(gecen, 1), "toplam": toplam,
                            "dakikada": round(toplam / gecen * 60, 1) if gecen > 0 else 0,
                            "sayilar": sayilar,
                            "ort_guc": {h: round(float(np.mean(v)), 1) for h, v in guc.items()}})

    async def olaylar(self, sure):
        """Gercek zamanli olay akisi: {"tip":"ham",...} ya da {"tip":"hareket",...}"""
        bas = time.time()
        if self.model and self.kayitlar:
            _, x = ortak.kayit_yukle(random.choice(self.kayitlar))
            ayar = self.model["ayarlar"]
            a = ortak.ivme_buyuklugu(x)
            tepe_list = ortak.tepeler(a, ayar["ESIK_G"], ayar["MIN_ARA"])
            hz = ayar["HZ"]
            n = min(len(x), int(sure * hz))
            # her tepe, penceresi dolunca (kartta oldugu gibi) siniflandirilir
            hazir = sorted((k + ayar["SONRA"], k) for k in tepe_list if k + ayar["SONRA"] <= n)
            j = 0
            for i in range(0, n, 4):                       # 25 Hz adim
                hedef = bas + i / hz
                await asyncio.sleep(max(0, hedef - time.time()))
                v = x[i]
                yield {"tip": "ham", "ax": round(float(v[0]), 2), "ay": round(float(v[1]), 2),
                       "az": round(float(v[2]), 2), "gx": round(float(v[3]), 1), "gy": round(float(v[4]), 1),
                       "gz": round(float(v[5]), 1), "a": round(float(a[i]), 2)}
                while j < len(hazir) and hazir[j][0] <= i + 4:
                    k = hazir[j][1]; j += 1
                    w = ortak.pencere(x, k)
                    if w is None:
                        continue
                    olas = self.model["model"].predict_proba([ortak.ozellikler(w)])[0]
                    e = int(np.argmax(olas))
                    etiket = self.model["siniflar"][e]
                    if etiket == ortak.BOSTA:
                        continue
                    if olas[e] < GUVEN_ESIGI:
                        etiket = "belirsiz"
                    yield {"tip": "hareket", "hareket": etiket, "guven": round(float(olas[e]), 2),
                           "guc": round(float(a[k]), 1), "t": round(k / hz, 2)}
            # kayit sureden kisaysa kalan sure bos gecsin
            await asyncio.sleep(max(0, bas + sure - time.time()))
        else:
            t_sonraki = bas + random.uniform(1, 2.5)
            while time.time() < bas + sure:
                await asyncio.sleep(0.04)
                aa = 1 + abs(random.gauss(0, 0.05))
                yield {"tip": "ham", "ax": 0.1, "ay": -0.98, "az": 0.1, "gx": 0.0, "gy": 0.0, "gz": 0.0,
                       "a": round(aa, 2)}
                if time.time() >= t_sonraki:
                    t_sonraki = time.time() + random.uniform(1, 2.5)
                    guven = round(random.uniform(0.4, 0.99), 2)
                    yield {"tip": "hareket",
                           "hareket": random.choice(self.siniflar()) if guven >= GUVEN_ESIGI else "belirsiz",
                           "guven": guven, "guc": round(random.uniform(1.8, 6), 1),
                           "t": round(time.time() - bas, 2)}

    # ------------------------------------------------------------ baglanti
    async def baglanti(self, ws):
        self.istemciler.add(ws)
        print(f"Uygulama baglandi ({len(self.istemciler)} istemci)")
        await ws.send(json.dumps(self.durum_mesaji()))
        try:
            async for metin in ws:
                try:
                    m = json.loads(metin)
                    komut = m.get("komut")
                except Exception:
                    komut = None
                print("  <-", metin)
                if komut == "baslat":
                    if self.durum["calisiyor"]:
                        self.gorev.cancel()
                        await asyncio.sleep(0)
                    sure = int(m.get("sure", 60) or 60)
                    sure = max(5, min(3600, sure))
                    self.gorev = asyncio.create_task(self.antrenman(sure))
                elif komut == "durdur":
                    if self.durum["calisiyor"] and self.gorev:
                        self.gorev.cancel()
                elif komut == "durum":
                    await ws.send(json.dumps(self.durum_mesaji()))
                elif komut == "ham":
                    self.ham_acik = bool(m.get("acik"))
                elif komut == "kalibre":
                    await asyncio.sleep(2)
                    await self.yayinla(self.durum_mesaji())
                else:
                    await ws.send(json.dumps({"tip": "hata", "mesaj": "bilinmeyen komut"}))
        except websockets.ConnectionClosed:
            pass
        finally:
            self.istemciler.discard(ws)
            print(f"Uygulama ayrildi ({len(self.istemciler)} istemci)")


def yerel_ip():
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("10.255.255.255", 1))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return "127.0.0.1"


async def ana(port):
    sim = Simulator()
    async with websockets.serve(sim.baglanti, "0.0.0.0", port):
        print(f"Simulator hazir:  ws://{yerel_ip()}:{port}   (ayni bilgisayardan: ws://localhost:{port})")
        print("Durdurmak icin Ctrl+C")
        await asyncio.Future()


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--port", type=int, default=81)
    a = p.parse_args()
    try:
        asyncio.run(ana(a.port))
    except KeyboardInterrupt:
        pass
