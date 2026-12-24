// BoksCihaz - hareketleri kartin icinde tanir, Wi-Fi + WebSocket ile uygulamaya gonderir.
//
// Telefon "BoksTakip" agina baglanir (sifre boks1234).
//   WebSocket:   ws://192.168.4.1:81     (mesajlar: PROTOKOL.md)
//   Test sayfasi: http://192.168.4.1
//
// Kart: Waveshare ESP32-S3-Zero | USB CDC On Boot: Enabled
// Kutuphane: WebSockets (Markus Sattler)
// Baglanti: 3V3->VCC, GND->GND, 8->SDA, 9->SCL (ters takildiysa kendisi bulur)
// Model: model_veri.h (python karta_aktar.py ile uretilir)
//
// ESP32 HABERLESME AKISI:
//   1) ESP32 "BoksTakip" adiyla Wi-Fi erisim noktasi (AP) olusturur.
//   2) Telefon/bilgisayar bu aga baglanir ve 192.168.4.1 adresini kullanir.
//   3) 80 portundaki HTTP sunucusu test sayfasini, 81 portundaki WebSocket sunucusu
//      uygulama mesajlarini tasir. HTTP sayfasindaki JavaScript ws://192.168.4.1:81 adresine baglanir.
//   4) Istemci {"komut":"..."} JSON'i gonderir; wsOlay() bunlari yorumlar.
//   5) ESP32 gonder() fonksiyonuyla JSON mesajlarini tum bagli istemcilere broadcast eder.
//   Wi-Fi, USB seri port yerine uygulama haberlesmesi icin kullanilir; '#' satirlari USB log/icindir.

#include <Wire.h>
#include <WiFi.h>
#include <WebServer.h>
#include <WebSocketsServer.h>
#include "model_veri.h"

struct Tepe { uint32_t i; float a; };   // algilanan ivme tepesi: ornek sirasi ve gucu (g)

// AP ve haberlesme ayarlari; telefon bu ayarlarla karta baglanir.
const char* AP_ADI = "BoksTakip";
const char* AP_SIFRE = "boks1234";
const int PROTOKOL_SURUM = 1;
const float GUVEN_ESIGI = 0.5f;     // model bundan az eminse "belirsiz"

WebServer web(80);
WebSocketsServer ws(81);

// ============================================================ sensor
// PINLER[sda/scl] denenir; kartin farkli baglantilarinda adres ve pin yonu otomatik bulunur.
const int PINLER[2] = {8, 9};
int mpu = 0x68;
bool sensorVar = false;
float gyroOfset[3] = {0, 0, 0};

void hatKurtar(int sda, int scl) {
  // I2C hattinda takili kalmis saat/veri durumunu temizlemek icin saat sinyali uretir.
  pinMode(sda, INPUT_PULLUP);
  pinMode(scl, OUTPUT_OPEN_DRAIN);
  digitalWrite(scl, HIGH); delayMicroseconds(5);
  for (int i = 0; i < 16; i++) {
    digitalWrite(scl, LOW);  delayMicroseconds(5);
    digitalWrite(scl, HIGH); delayMicroseconds(5);
  }
  pinMode(sda, OUTPUT_OPEN_DRAIN);
  digitalWrite(sda, LOW);  delayMicroseconds(5);
  digitalWrite(sda, HIGH); delayMicroseconds(5);
}

bool yaz(uint8_t reg, uint8_t val) {
  Wire.beginTransmission(mpu); Wire.write(reg); Wire.write(val);
  return Wire.endTransmission() == 0;
}

bool oku(uint8_t reg, uint8_t* buf, int n) {
  Wire.beginTransmission(mpu); Wire.write(reg);
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom(mpu, n) != n) return false;
  for (int i = 0; i < n; i++) buf[i] = Wire.read();
  return true;
}

bool sensorBul() {
  // Her iki SDA/SCL yonunu ve olasi I2C adreslerini sirayla dener.
  for (int deneme = 0; deneme < 5; deneme++) {
    for (int s = 0; s < 2; s++) {
      int sda = PINLER[s], scl = PINLER[1 - s];
      Wire.end();
      hatKurtar(sda, scl);
      Wire.begin(sda, scl, 100000);
      for (int adr : {0x68, 0x69}) {
        mpu = adr;
        uint8_t w;
        if (oku(0x75, &w, 1)) {
          Wire.setClock(400000);
          Serial.printf("# MPU bulundu SDA=%d SCL=%d adres=0x%02X\n", sda, scl, adr);
          return true;
        }
      }
    }
    delay(200);
  }
  return false;
}

void sensorAyarla() {   // VeriToplama ile AYNI ayarlar (model bu verilerle egitildi)
  // Cihazi sifirlayip egitim verisiyle ayni olcum araligi ve filtre ayarlarina getirir.
  yaz(0x6B, 0x80); delay(100);
  yaz(0x6B, 0x01);
  yaz(0x1A, 0x03);   // ~44 Hz filtre
  yaz(0x19, 0x09);   // 100 Hz
  yaz(0x1B, 0x18);   // +-2000 dps
  yaz(0x1C, 0x18);   // +-16 g
  delay(50);
}

bool olcum(float* v, bool ofsetUygula = true) {
  uint8_t b[14];
  if (!oku(0x3B, b, 14)) return false;
  // Ilk alt register ivmeyi, sonraki alt register jiroskopu tasir.
  for (int i = 0; i < 3; i++) v[i] = (int16_t)(b[2 * i] << 8 | b[2 * i + 1]) / 2048.0f;
  for (int i = 0; i < 3; i++) {
    v[3 + i] = (int16_t)(b[8 + 2 * i] << 8 | b[9 + 2 * i]) / 16.4f;
    if (ofsetUygula) v[3 + i] -= gyroOfset[i];
  }
  return true;
}

void kalibre() {
  // Hareket yokken jiroskop ortalamasini ofset olarak alir.
  float top[3] = {0, 0, 0}; int n = 0;
  for (int i = 0; i < 200; i++) {
    float v[6];
    if (olcum(v, false)) { for (int k = 0; k < 3; k++) top[k] += v[3 + k]; n++; }
    delay(10);
  }
  if (n) for (int k = 0; k < 3; k++) gyroOfset[k] = top[k] / n;
  Serial.printf("# Kalibrasyon: %.2f %.2f %.2f\n", gyroOfset[0], gyroOfset[1], gyroOfset[2]);
}

// ============================================================ ozellikler + model (ortak.py ile AYNI)
// Ozellik penceresi M_ONCE oncesi ve M_SONRA sonrasi ornekleri kapsar.
const int PEN = M_ONCE + M_SONRA;   // 100

static float sirala_tmp[PEN];
static int karsilastir(const void* a, const void* b) {
  float x = *(const float*)a, y = *(const float*)b;
  return (x > y) - (x < y);
}

// w: PEN x 6 (ax,ay,az,gx,gy,gz)  ->  f: M_NF ozellik
void ozellikCikar(const float w[][6], float* f) {
  static float c[8][PEN];
  for (int i = 0; i < PEN; i++) {
    for (int j = 0; j < 6; j++) c[j][i] = w[i][j];
    c[6][i] = sqrtf(w[i][0] * w[i][0] + w[i][1] * w[i][1] + w[i][2] * w[i][2]);
    c[7][i] = sqrtf(w[i][3] * w[i][3] + w[i][4] * w[i][4] + w[i][5] * w[i][5]);
  }
  float ort[8], sap[8], mn[8], mx[8], amin[8], amax[8], p25[8], p75[8], enr[8];
  for (int k = 0; k < 8; k++) {
    double s = 0, s2 = 0;
    int imin = 0, imax = 0;
    for (int i = 0; i < PEN; i++) {
      s += c[k][i]; s2 += (double)c[k][i] * c[k][i];
      if (c[k][i] < c[k][imin]) imin = i;
      if (c[k][i] > c[k][imax]) imax = i;
    }
    double m = s / PEN, v = 0;
    for (int i = 0; i < PEN; i++) { double d = c[k][i] - m; v += d * d; }
    ort[k] = m; sap[k] = sqrt(v / PEN); enr[k] = s2 / PEN;
    mn[k] = c[k][imin]; mx[k] = c[k][imax];
    amin[k] = (float)imin / PEN; amax[k] = (float)imax / PEN;
    memcpy(sirala_tmp, c[k], sizeof(sirala_tmp));
    qsort(sirala_tmp, PEN, sizeof(float), karsilastir);
    // numpy percentile (linear): konum = q * (n-1)
    double q1 = 0.25 * (PEN - 1), q3 = 0.75 * (PEN - 1);
    int i1 = (int)q1, i3 = (int)q3;
    p25[k] = sirala_tmp[i1] + (q1 - i1) * (sirala_tmp[i1 + 1] - sirala_tmp[i1]);
    p75[k] = sirala_tmp[i3] + (q3 - i3) * (sirala_tmp[i3 + 1] - sirala_tmp[i3]);
  }
  int p = 0;
  float* gruplar[9] = {ort, sap, mn, mx, amin, amax, p25, p75, enr};
  for (int g = 0; g < 9; g++) for (int k = 0; k < 8; k++) f[p++] = gruplar[g][k];
  const int B = 10, BL = PEN / B;
  for (int b = 0; b < B; b++)
    for (int k = 0; k < 8; k++) {
      double s = 0;
      for (int i = b * BL; i < (b + 1) * BL; i++) s += c[k][i];
      f[p++] = s / BL;
    }
  float aT = fmaxf(mx[6], 1e-3f), gT = fmaxf(mx[7], 1e-3f);
  for (int b = 0; b < B; b++)
    for (int k = 0; k < 6; k++) {
      double s = 0;
      for (int i = b * BL; i < (b + 1) * BL; i++) s += c[k][i] / (k < 3 ? aT : gT);
      f[p++] = s / BL;
    }
  f[p++] = mx[7] / aT;
}

void tahmin(const float* f, float* olas) {
  // Orman modelindeki her agacin olasiliklarini toplar ve agac sayisina boler.
  for (int c = 0; c < M_NC; c++) olas[c] = 0;
  for (int t = 0; t < M_NT; t++) {
    int32_t n = M_AGAC_BAS[t];
    while (M_OZ[n] >= 0) n = (f[M_OZ[n]] <= M_ESIK[n]) ? M_SOL[n] : M_SAG[n];
    const float* y = M_YAP[M_SOL[n]];
    for (int c = 0; c < M_NC; c++) olas[c] += y[c];
  }
  for (int c = 0; c < M_NC; c++) olas[c] /= M_NT;
}

// ============================================================ antrenman durumu
// calisiyor: zamanli oturum aktif mi; testModu: sensor yerine seri port verisi mi kullaniliyor.
bool calisiyor = false;
bool testModu = false;
bool hamAcik = false;
uint32_t sureMs = 60000, baslangicMs = 0;
uint32_t ornekNo = 0;           // antrenman icindeki ornek sirasi (100 Hz)
int hareketNo = 0;
int sayilar[M_NC + 1];          // son eleman: belirsiz
float gucTop[M_NC + 1];

// Halka tampon belirli bir ornek sayisindan sonra eskilerin uzerine yazilir; tepeleri siniflandirmak icin pencere saglar.
const int HALKA = 512;
float halka[HALKA][6];
float halkaA[HALKA];

// akan tepe algilayici (ortak.tepeler ile ayni kurallar)
// Aktif segmentteki en yuksek ivme, bekleyen tepe havuzu ve son tepin kesinlesme durumu.
bool segIcinde = false;
uint32_t segBas = 0, segMaxI = 0;
float segMaxA = 0;
Tepe bekleyen[8]; int bekN = 0;
bool sonVar = false; Tepe son;   // python'daki idx[-1]
bool sonKesin = false;           // son tepe artik degistirilemez mi

void gonder(const String& s) {
  // ESP32 -> bagli istemciler: hareket, durum, basladi/bitti ve hata mesajlari bu kanaldan gider.
  ws.broadcastTXT(s.c_str(), s.length());
}

const char* etiketAdi(int c) { return c < M_NC ? M_SINIFLAR[c] : "belirsiz"; }

void sifirla() {
  // Yeni oturum ve tepe algilama verilerini ilk durumuna dondurur.
  ornekNo = 0; hareketNo = 0;
  segIcinde = false; bekN = 0; sonVar = false; sonKesin = false;
  for (int c = 0; c <= M_NC; c++) { sayilar[c] = 0; gucTop[c] = 0; }
}

String durumJson() {
  // Yeni baglanan istemcinin anlik sensor, model ve oturum bilgisini almasini saglar.
  String s = "{\"tip\":\"durum\",\"surum\":" + String(PROTOKOL_SURUM) + ",\"model\":\"" MODEL_SURUM "\",\"sensor\":";
  s += sensorVar ? "true" : "false";
  s += ",\"calisiyor\":"; s += calisiyor ? "true" : "false";
  float gecen = calisiyor ? (millis() - baslangicMs) / 1000.0f : 0;
  s += ",\"gecen\":" + String(gecen, 1) + ",\"sure\":" + String(sureMs / 1000);
  s += ",\"siniflar\":[";
  bool ilk = true;
  for (int c = 0; c < M_NC; c++) {
    if (c == M_BOSTA) continue;
    if (!ilk) s += ",";
    s += "\""; s += M_SINIFLAR[c]; s += "\""; ilk = false;
  }
  s += "],\"istemci\":" + String(ws.connectedClients()) + "}";
  return s;
}

void tepeyiSiniflandir(const Tepe& t) {
  // pencere: t.i - ONCE ... t.i + SONRA - 1 ; kaydin basina tasiyorsa atla (python ile ayni)
  if (t.i < (uint32_t)M_ONCE) return;
  // Tepe etrafindaki sabit pencereden model ozelliklerini cikartir.
  static float w[PEN][6];
  for (int j = 0; j < PEN; j++) {
    uint32_t idx = t.i - M_ONCE + j;
    memcpy(w[j], halka[idx % HALKA], sizeof(w[j]));
  }
  static float f[M_NF];
  float olas[M_NC];
  ozellikCikar(w, f);
  tahmin(f, olas);
  int en = 0;
  for (int c = 1; c < M_NC; c++) if (olas[c] > olas[en]) en = c;
  float guven = olas[en];
  float sn = t.i / (float)M_HZ;

  if (testModu) {   // dogrulama icin bosta dahil her seyi yaz
    Serial.printf("H,%lu,%s,%.4f,%.2f\n", t.i, M_SINIFLAR[en], guven, t.a);
  }
  if (en == M_BOSTA) return;
  // Dusuk guvenli tahmin "belirsiz" sinifina aktarilir.
  int etiket = (guven < GUVEN_ESIGI) ? M_NC : en;
  hareketNo++;
  sayilar[etiket]++; gucTop[etiket] += t.a;
  if (!testModu) {
    char buf[160];
    snprintf(buf, sizeof(buf), "{\"tip\":\"hareket\",\"no\":%d,\"hareket\":\"%s\",\"guven\":%.2f,\"guc\":%.1f,\"t\":%.2f}",
             hareketNo, etiketAdi(etiket), guven, t.a, sn);
    gonder(buf);
    Serial.printf("# hareket %d: %s %.0f%% %.1fg t=%.2f\n", hareketNo, etiketAdi(etiket), guven * 100, t.a, sn);
  }
}

void segmentBitti() {
  // Bir esik segmenti bitti; maksimumu bekleyen teplere ekler ve minimum ara kontrolunu uygular.
  Tepe k = {segMaxI, segMaxA};
  if (!sonVar || k.i - son.i >= (uint32_t)M_MIN_ARA) {
    if (bekN < 8) bekleyen[bekN++] = k;
    son = k; sonVar = true; sonKesin = false;
  } else if (k.a > son.a && !sonKesin) {
    // son tepe hala bekliyor: daha guclusuyle degistir
    for (int j = bekN - 1; j >= 0; j--) if (bekleyen[j].i == son.i) { bekleyen[j] = k; break; }
    son = k;
  }
  segIcinde = false;
}

// her yeni ornekte cagrilir (sensorden ya da test modunda seri porttan)
void ornekIsle(const float* v) {
  uint32_t i = ornekNo++;
  // Yeni olcumu hem halka tamponuna hem ivme buyuklugune kaydeder.
  memcpy(halka[i % HALKA], v, 6 * sizeof(float));
  float a = sqrtf(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
  halkaA[i % HALKA] = a;

  // Esigi gecen ardisik ornekler bir segment; segment sonundaki maksimum tepe adayi olur.
  if (a > M_ESIK_G) {
    if (!segIcinde) { segIcinde = true; segBas = i; segMaxI = i; segMaxA = a; }
    else if (a > segMaxA) { segMaxI = i; segMaxA = a; }
  } else if (segIcinde) {
    segmentBitti();
  }

  // bekleyen tepeyi, sonrasindaki pencere dolunca ve artik degisemeyecekse siniflandir
  while (bekN > 0) {
    Tepe t = bekleyen[0];
    if (i + 1 < t.i + M_SONRA) break;                               // pencere henuz dolmadi
    if (segIcinde && segBas < t.i + M_MIN_ARA) {                     // daha guclu tepe gelebilir
      if (i - t.i < HALKA - PEN) break;
    }
    if (son.i == t.i) sonKesin = true;
    for (int j = 1; j < bekN; j++) bekleyen[j - 1] = bekleyen[j];
    bekN--;
    tepeyiSiniflandir(t);
  }
}

void baslat(uint32_t sureSn) {
  // Sayaclari temizler, oturum zamanini baslatir ve tum istemcilere bildirir.
  sifirla();
  sureMs = sureSn * 1000;
  baslangicMs = millis();
  calisiyor = true;
  String s = "{\"tip\":\"basladi\",\"sure\":" + String(sureSn) + "}";
  gonder(s);
  Serial.printf("# Antrenman basladi: %lu sn\n", sureSn);
}

void bitir() {
  // Oturumu kapatir, hareket/toplam/guc ozeti olusturur ve WebSocket uzerinden gonderir.
  if (!calisiyor) return;
  calisiyor = false;
  float sure = (millis() - baslangicMs) / 1000.0f;
  int toplam = 0;
  for (int c = 0; c <= M_NC; c++) toplam += sayilar[c];
  String s = "{\"tip\":\"bitti\",\"sure\":" + String(sure, 1) + ",\"toplam\":" + String(toplam) +
             ",\"dakikada\":" + String(sure > 0 ? toplam / sure * 60 : 0, 1) + ",\"sayilar\":{";
  String g = ",\"ort_guc\":{";
  bool ilk = true;
  for (int c = 0; c <= M_NC; c++) {
    if (!sayilar[c]) continue;
    if (!ilk) { s += ","; g += ","; }
    s += "\"" + String(etiketAdi(c)) + "\":" + String(sayilar[c]);
    g += "\"" + String(etiketAdi(c)) + "\":" + String(gucTop[c] / sayilar[c], 1);
    ilk = false;
  }
  s += "}" + g + "}}";
  gonder(s);
  Serial.printf("# Antrenman bitti: %d hareket, %.1f sn\n", toplam, sure);
}

// ============================================================ WebSocket
String alanAl(const String& js, const char* ad) {   // basit JSON alan okuyucu
  // ArduinoJSON kullanmamak icin metinsel komutlarda verilen alan adini arar.
  String anahtar = String("\"") + ad + "\"";
  int p = js.indexOf(anahtar);
  if (p < 0) return "";
  p = js.indexOf(':', p);
  if (p < 0) return "";
  p++;
  while (p < (int)js.length() && js[p] == ' ') p++;
  int son;
  if (js[p] == '"') { son = js.indexOf('"', p + 1); return js.substring(p + 1, son); }
  son = p;
  while (son < (int)js.length() && js[son] != ',' && js[son] != '}') son++;
  String v = js.substring(p, son); v.trim();
  return v;
}

void wsOlay(uint8_t no, WStype_t tip, uint8_t* veri, size_t uzunluk) {
  if (tip == WStype_CONNECTED) {
    Serial.printf("# Uygulama baglandi (%u)\n", no);
    // Yeni istemcinin dogru aninda model/sensor/antrenman durumunu almasi icin durum JSON'i gonderilir.
    String s = durumJson();
    ws.sendTXT(no, s.c_str(), s.length());
  } else if (tip == WStype_DISCONNECTED) {
    Serial.printf("# Uygulama ayrildi (%u)\n", no);
  } else if (tip == WStype_TEXT) {
    // Taninan komutlari antrenman, durum, ham veri ve kalibrasyon islemlerine yonlendirir.
    // Istemci -> ESP32: metin WebSocket mesajini String'e cevir, JSON alanlarini alanAl() ile oku.
    String m((const char*)veri, uzunluk);
    String komut = alanAl(m, "komut");
    if (komut == "baslat") {
      long sn = alanAl(m, "sure").toInt();
      if (sn <= 0) sn = 60;
      sn = constrain(sn, 5, 3600);
      if (!sensorVar) { gonder("{\"tip\":\"hata\",\"mesaj\":\"sensor yok\"}"); return; }
      baslat(sn);
    } else if (komut == "durdur") {
      bitir();
    } else if (komut == "durum") {
      String s = durumJson(); ws.sendTXT(no, s.c_str(), s.length());
    } else if (komut == "ham") {
      hamAcik = alanAl(m, "acik") == "true";
    } else if (komut == "kalibre") {
      if (calisiyor) { gonder("{\"tip\":\"hata\",\"mesaj\":\"antrenman surerken kalibre edilemez\"}"); return; }
      kalibre();
      String s = durumJson(); gonder(s);
    } else {
      String s = "{\"tip\":\"hata\",\"mesaj\":\"bilinmeyen komut\"}";
      ws.sendTXT(no, s.c_str(), s.length());
    }
  }
}

// ============================================================ test sayfasi
// Bu HTML/JavaScript icerigi karta gomulur; tarayici WebSocket'e baglanarak komut gonderir ve mesajlari goruntuler.
const char SAYFA[] PROGMEM = R"HTML(<!DOCTYPE html><html lang="tr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>BoksCihaz test</title>
<style>body{font-family:system-ui,sans-serif;background:#111;color:#eee;margin:0;padding:14px}
button,input{font-size:16px;padding:9px 12px;border-radius:8px;border:0;margin:3px}button{background:#c63;color:#fff}
input{width:70px}#d{color:#9c9;margin:8px 0}#log{font-family:monospace;font-size:13px;white-space:pre-wrap;background:#1b1b1b;padding:8px;border-radius:8px;max-height:65vh;overflow:auto}
.h{color:#fc6}.b{color:#6cf}</style></head><body>
<h3>BoksCihaz test sayfasi</h3>
<div id="d">baglaniyor...</div>
Sure (sn) <input id="s" type="number" value="30"> <button onclick="k({komut:'baslat',sure:+s.value})">Baslat</button>
<button onclick="k({komut:'durdur'})">Durdur</button>
<button onclick="h=!h;k({komut:'ham',acik:h})">Ham veri ac/kapa</button>
<button onclick="log.textContent=''">Temizle</button>
<div id="log"></div>
<script>
let w,h=false;const log=document.getElementById('log'),d=document.getElementById('d'),s=document.getElementById('s');
function yaz(t,c){const e=document.createElement('div');if(c)e.className=c;e.textContent=t;log.prepend(e);while(log.childNodes.length>300)log.lastChild.remove()}
function k(o){if(w&&w.readyState==1)w.send(JSON.stringify(o))}
function bag(){w=new WebSocket('ws://'+location.hostname+':81');
w.onopen=()=>d.textContent='bagli';w.onclose=()=>{d.textContent='baglanti koptu, yeniden deneniyor...';setTimeout(bag,1500)};
w.onmessage=e=>{const m=JSON.parse(e.data);
if(m.tip=='ham'){d.textContent='bagli | a='+m.a.toFixed(2)+' g';return}
if(m.tip=='hareket')yaz(m.t.toFixed(1)+' sn  '+m.hareket.toUpperCase()+'  %'+Math.round(m.guven*100)+'  '+m.guc+' g','h');
else yaz(e.data,m.tip=='bitti'?'b':'')}}
bag();
</script></body></html>)HTML";

// ============================================================ seri test modu
// "TEST" -> test modu (sensor yerine seri porttan ornek), "S,ax,ay,az,gx,gy,gz" ornek, "END" bitir
String seriSatir;
void seriIsle() {
  // Yeni satirlari biriktirir ve TEST/S/END/i komutlarini yorumlar.
  while (Serial.available()) {
    char ch = Serial.read();
    if (ch == '\n') {
      String l = seriSatir; seriSatir = "";
      l.trim();
      if (l == "TEST") {
        testModu = true; calisiyor = false; sifirla();
        Serial.println("TEST_HAZIR");
      } else if (l == "END") {
        testModu = false;
        Serial.printf("TEST_BITTI,%lu\n", ornekNo);
      } else if (testModu && l.startsWith("S,")) {
        float v[6]; const char* p = l.c_str() + 2; char* son;
        for (int j = 0; j < 6; j++) { v[j] = strtof(p, &son); p = son + 1; }
        ornekIsle(v);
        if (ornekNo % 50 == 0) Serial.printf("K,%lu\n", ornekNo);
      } else if (l == "i") {
        Serial.println(durumJson());
      }
    } else if (ch != '\r') {
      seriSatir += ch;
    }
  }
}

// ============================================================ kurulum ve dongu
void setup() {
  // Startup sirasi: seri port -> sensor -> Wi-Fi/AP -> HTTP/WebSocket servisleri.
  setCpuFrequencyMhz(80);          // az isinma; Wi-Fi icin yeterli
  Serial.setRxBufferSize(8192);
  Serial.begin(115200);
  delay(1500);
  Serial.printf("# BoksCihaz | protokol %d | model %s | %d ozellik, %d agac\n",
                PROTOKOL_SURUM, MODEL_SURUM, M_NF, M_NT);

  sensorVar = sensorBul();
  if (sensorVar) { sensorAyarla(); kalibre(); }
  else Serial.println("# HATA: MPU bulunamadi");

  // Erisim noktasi modu: ESP32'nin IP adresi varsayilan olarak 192.168.4.1 olur.
  WiFi.mode(WIFI_AP);
  WiFi.softAP(AP_ADI, AP_SIFRE);
  WiFi.setTxPower(WIFI_POWER_8_5dBm);   // yakin mesafe icin yeterli, daha az isinir
  Serial.printf("# Wi-Fi: %s -> ws://%s:81  http://%s\n", AP_ADI,
                WiFi.softAPIP().toString().c_str(), WiFi.softAPIP().toString().c_str());

  // Ayri portlarda iki servis acilir:
  // 80: tarayicinin test arayuzunu HTTP ile yukledigi port;
  // 81: WebSocketServer; JSON komut ve bildirimlerinin aktigi port.
  web.on("/", [] { web.send_P(200, "text/html", SAYFA); });
  web.begin();
  ws.begin();
  ws.onEvent(wsOlay);
  ws.enableHeartbeat(15000, 3000, 2);
}

void loop() {
  // WebSocket baglantilarini ve HTTP istegini devam ettirmeye yarayan servis donguleridir.
  ws.loop();
  web.handleClient();
  seriIsle();

  static uint32_t sonUs = 0, hamSay = 0;
  if (testModu || !sensorVar) { delay(1); return; }
  uint32_t simdi = micros();
  if (simdi - sonUs < 10000) return;          // 100 Hz hedef ornekleme araligi
  sonUs += 10000;
  if (simdi - sonUs > 100000) sonUs = simdi;

  float v[6];
  if (!olcum(v)) return;
  if (calisiyor) {
    // Aktif oturumda olcum tepe algilamaya ve pencere siniflandirmasina aktarilir.
    ornekIsle(v);
    if (millis() - baslangicMs >= sureMs) bitir();
  }
  if (hamAcik && ws.connectedClients() > 0 && ++hamSay % 4 == 0) {
    // Ham veri istegi acikken her dort 100 Hz olcumde bir paket gonderir (yaklasik 25 Hz).
    char buf[150];
    snprintf(buf, sizeof(buf), "{\"tip\":\"ham\",\"ax\":%.2f,\"ay\":%.2f,\"az\":%.2f,\"gx\":%.1f,\"gy\":%.1f,\"gz\":%.1f,\"a\":%.2f}",
             v[0], v[1], v[2], v[3], v[4], v[5], sqrtf(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]));
    gonder(buf);
  }
}
