"""Kayit, egitim ve analizin ortak kullandigi ayarlar ve fonksiyonlar.

Uygulamaya (telefon) tasirken bu dosyadaki ADIMLARIN AYNISI uygulanmali:
  1) |ivme| tepesini bul (tepeler)
  2) tepenin etrafindan pencere kes (pencere)
  3) ozellik cikar (ozellikler)  ->  modele ver
"""
import glob
import json
import os
import time
import threading

import numpy as np

HZ = 100                 # ornekleme hizi
ONCE = 50                # tepeden onceki ornek (0.5 sn)
SONRA = 50               # tepeden sonraki ornek (0.5 sn)
PENCERE = ONCE + SONRA   # 100 ornek = 1 sn
ESIK_G = 1.6             # bu ivmenin (g) ustu "olasi hareket" sayilir
MIN_ARA = int(0.30 * HZ) # iki hareket arasi en az 0.3 sn
KANALLAR = ["ax", "ay", "az", "gx", "gy", "gz"]
BOSTA = "bosta"          # "hareket yok / baska bir sey" sinifi

KLASOR = os.path.dirname(os.path.abspath(__file__))
HAM_KLASOR = os.path.join(KLASOR, "veri", "ham")
MODEL_KLASOR = os.path.join(KLASOR, "model")


# ---------------------------------------------------------------- sinyal islemleri
def ivme_buyuklugu(x):
    return np.linalg.norm(x[:, 0:3], axis=1)


def tepeler(a_mag, esik=ESIK_G, min_ara=MIN_ARA):
    """|ivme| esigi asan bolgelerin en yuksek noktalari (birbirine cok yakinsa en guclusu)."""
    idx = []
    n = len(a_mag)
    i = 0
    while i < n:
        if a_mag[i] > esik:
            j = i
            while j < n and a_mag[j] > esik:
                j += 1
            k = i + int(np.argmax(a_mag[i:j]))
            if not idx or k - idx[-1] >= min_ara:
                idx.append(k)
            elif a_mag[k] > a_mag[idx[-1]]:
                idx[-1] = k
            i = j
        else:
            i += 1
    return idx


def pencere(x, k):
    """k. ornegin etrafindaki [ONCE, SONRA] penceresi; kaydin disina tasiyorsa None."""
    bas, son = k - ONCE, k + SONRA
    if bas < 0 or son > len(x):
        return None
    return x[bas:son]


def ozellikler(w):
    """Bir pencereden (PENCERE x 6) sabit uzunlukta ozellik vektoru."""
    a = np.linalg.norm(w[:, 0:3], axis=1, keepdims=True)
    g = np.linalg.norm(w[:, 3:6], axis=1, keepdims=True)
    c = np.hstack([w, a, g])                      # 8 kanal
    n = len(c)
    f = [
        c.mean(0), c.std(0), c.min(0), c.max(0),
        np.argmin(c, 0) / n, np.argmax(c, 0) / n,
        np.percentile(c, 25, axis=0), np.percentile(c, 75, axis=0),
        (c ** 2).mean(0),
    ]
    # hareketin sekli: her kanal 10 parcaya bolunup ortalamasi
    f.append(c.reshape(10, n // 10, -1).mean(1).ravel())
    # guce bagli olmayan sekil: ivme ve jiroskop kendi tepesine bolunmus
    # (ayni hareket hafif ya da sert yapilsa da benzer gorunsun)
    an = w[:, 0:3] / max(float(a.max()), 1e-3)
    gn = w[:, 3:6] / max(float(g.max()), 1e-3)
    f.append(np.hstack([an, gn]).reshape(10, n // 10, -1).mean(1).ravel())
    f.append(np.array([float(g.max()) / max(float(a.max()), 1e-3)]))
    return np.concatenate([np.ravel(v) for v in f]).astype(np.float32)


# ---------------------------------------------------------------- dosyalar
def kayit_yukle(json_yolu):
    with open(json_yolu, encoding="utf-8") as f:
        meta = json.load(f)
    csv_yolu = json_yolu[:-5] + ".csv"
    d = np.loadtxt(csv_yolu, delimiter=",", skiprows=1, ndmin=2)
    x = d[:, 2:8].astype(np.float32)   # sira, ms, ax..gz
    return meta, x


def tum_kayitlar():
    return sorted(glob.glob(os.path.join(HAM_KLASOR, "*.json")))


# ---------------------------------------------------------------- kart baglantisi
def port_bul():
    from serial.tools import list_ports
    portlar = list(list_ports.comports())
    for p in portlar:
        if p.vid == 0x303A:          # Espressif
            return p.device
    if len(portlar) == 1:
        return portlar[0].device
    raise SystemExit("Kart bulunamadi. Veri kablosuyla takili mi? Bulunan portlar: "
                     + ", ".join(p.device for p in portlar))


class Kart:
    """Karttan D,... satirlarini okuyan arka plan okuyucu."""

    def __init__(self, port=None):
        import serial
        self.ser = serial.Serial()
        self.ser.port = port or port_bul()
        self.ser.baudrate = 115200
        self.ser.timeout = 0.1
        self.ser.rts = False          # RTS/DTR yanlis olursa kart resetlenebilir
        self.ser.dtr = True
        self.ser.open()
        self.ornekler = []
        self.kaydet = False
        self.basladi = threading.Event()
        self.calis = True
        self.son_bilgi = ""
        self.t = threading.Thread(target=self._oku, daemon=True)
        self.t.start()

    def _oku(self):
        while self.calis:
            try:
                satir = self.ser.readline().decode("ascii", "ignore").strip()
            except Exception:
                continue
            if not satir:
                continue
            if satir.startswith("D,"):
                if self.kaydet:
                    p = satir.split(",")
                    if len(p) == 9:
                        try:
                            self.ornekler.append([float(v) for v in p[1:]])
                        except ValueError:
                            pass
            elif satir.startswith("#"):
                self.son_bilgi = satir
                print("   [kart]", satir[1:].strip())
                if "BASLADI" in satir:
                    self.basladi.set()
                if "HATA" in satir:
                    print("   !!! Sensor sorunu: kabloyu kontrol et.")

    def baslat(self):
        self.ornekler = []
        self.kaydet = True
        self.basladi.clear()
        bitis = time.time() + 15
        while not self.basladi.is_set():
            if time.time() > bitis:
                raise SystemExit("Kart cevap vermiyor. Kabloyu cikarip takip tekrar dene.")
            self.ser.write(b"b")
            self.basladi.wait(0.7)

    def durdur(self):
        self.ser.write(b"s")
        time.sleep(0.2)
        self.kaydet = False
        return np.array(self.ornekler, dtype=np.float32).reshape(-1, 8)

    def kapat(self):
        self.calis = False
        try:
            self.ser.write(b"s")
            self.ser.close()
        except Exception:
            pass


# Bilgisayarda Turkce ses olmayabilir; Ingilizce sesin dogru okuyacagi yazilis
SOYLENIS = {"jab": "jab", "duz": "dooz", "krose": "crow shay", "aparkat": "upper cut"}


class Konusmaci:
    """Windows'un yerlesik sesiyle hareket adini soyler (kalici bir PowerShell sureci)."""

    def __init__(self):
        import subprocess
        betik = ("Add-Type -AssemblyName System.Speech;"
                 "$s=New-Object System.Speech.Synthesis.SpeechSynthesizer;$s.Rate=2;"
                 "while(($l=[Console]::In.ReadLine()) -ne $null){$s.SpeakAsyncCancelAll();$s.SpeakAsync($l)|Out-Null}")
        try:
            self.p = subprocess.Popen(["powershell", "-NoProfile", "-Command", betik],
                                      stdin=subprocess.PIPE, text=True)
            self.soyle("ready")
        except Exception:
            self.p = None
            print("  (Sesli komut acilamadi; hareket adlari sadece ekranda yazacak.)")

    def soyle(self, metin):
        if self.p:
            try:
                self.p.stdin.write(SOYLENIS.get(metin, metin) + "\n")
                self.p.stdin.flush()
            except Exception:
                pass

    def kapat(self):
        if self.p:
            try:
                self.p.stdin.close()
                self.p.wait(3)
            except Exception:
                self.p.kill()


def bip(frekans=1000, sure_ms=120):
    try:
        import winsound
        winsound.Beep(frekans, sure_ms)
    except Exception:
        print("\a", end="", flush=True)
