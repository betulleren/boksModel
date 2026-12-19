// VeriToplama - MPU6050 ham verisini USB uzerinden 100 Hz gonderir.
// Sadece veri seti toplamak icin: Wi-Fi ve Bluetooth KAPALI, islemci 80 MHz (kart az isinir).
//
// Baglanti: 3V3->VCC, GND->GND, 8->SDA, 9->SCL (ters takildiysa kendisi bulur)
// Kart: Waveshare ESP32-S3-Zero, USB CDC On Boot: Enabled
//
// Seri komutlar (bilgisayardaki kaydet.py gonderir):
//   b = akisi baslat   s = durdur   k = jiroskop kalibrasyonu (sensoru masaya koy)   i = bilgi
// Veri satiri: D,sira,ms,ax,ay,az,gx,gy,gz   (ivme: g, jiroskop: derece/sn)
// Bilgi satirlari '#' ile baslar.

#include <Wire.h>

// 'USB CDC On Boot' kapali unutulsa bile USB'den konus (aksi halde bilgisayar cevap alamaz)
#if ARDUINO_USB_MODE && !ARDUINO_USB_CDC_ON_BOOT
  #include <HWCDC.h>
  HWCDC UsbSeri;
  #undef Serial
  #define Serial UsbSeri
#endif

const int PINLER[2] = {8, 9};
int sdaPin = -1, sclPin = -1;
int mpu = 0x68;
bool sensorVar = false;
bool akis = false;
float gyroOfset[3] = {0, 0, 0};
uint32_t sira = 0, baslangicMs = 0, sonUs = 0, hataSay = 0;

void hatKurtar(int sda, int scl) {
  // Takili kalmis I2C hattini serbest birak: SCL'yi 16 kez cek, sonra STOP gonder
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
          sdaPin = sda; sclPin = scl;
          Wire.setClock(400000);
          Serial.printf("# MPU bulundu SDA=%d SCL=%d adres=0x%02X WHO_AM_I=0x%02X\n", sda, scl, adr, w);
          return true;
        }
      }
    }
    delay(200);
  }
  return false;
}

void sensorAyarla() {
  yaz(0x6B, 0x80); delay(100);   // sifirla
  yaz(0x6B, 0x01);               // uyandir, saat: jiroskop PLL
  yaz(0x1A, 0x03);               // dijital alcak geciren filtre ~44 Hz
  yaz(0x19, 0x09);               // ornekleme 1 kHz / 10 = 100 Hz
  yaz(0x1B, 0x18);               // jiroskop +-2000 derece/sn
  yaz(0x1C, 0x18);               // ivme +-16 g (yumruk darbesi kesilmesin)
  delay(50);
}

bool olcum(float* v, bool ofsetUygula = true) {
  uint8_t b[14];
  if (!oku(0x3B, b, 14)) return false;
  for (int i = 0; i < 3; i++) v[i] = (int16_t)(b[2 * i] << 8 | b[2 * i + 1]) / 2048.0f;
  for (int i = 0; i < 3; i++) {
    v[3 + i] = (int16_t)(b[8 + 2 * i] << 8 | b[9 + 2 * i]) / 16.4f;
    if (ofsetUygula) v[3 + i] -= gyroOfset[i];
  }
  return true;
}

void kalibre() {
  Serial.println("# Kalibrasyon: sensoru 2 sn kipirdatma...");
  float top[3] = {0, 0, 0}; int n = 0;
  for (int i = 0; i < 200; i++) {
    float v[6];
    if (olcum(v, false)) { for (int k = 0; k < 3; k++) top[k] += v[3 + k]; n++; }
    delay(10);
  }
  if (n) for (int k = 0; k < 3; k++) gyroOfset[k] = top[k] / n;
  Serial.printf("# Kalibrasyon bitti. Jiroskop ofseti: %.2f %.2f %.2f\n", gyroOfset[0], gyroOfset[1], gyroOfset[2]);
}

void bilgi() {
  Serial.printf("# VeriToplama v1 | sensor=%s | hz=100 | akis=%d | hata=%lu\n",
                sensorVar ? "MPU6050" : "YOK", akis, hataSay);
}

void setup() {
  setCpuFrequencyMhz(80);        // daha az isinma; 100 Hz okuma icin fazlasiyla yeterli
  Serial.begin(115200);
  delay(1500);
  sensorVar = sensorBul();
  if (!sensorVar) {
    Serial.println("# HATA: MPU bulunamadi. Baglantiyi kontrol et.");
    return;
  }
  sensorAyarla();
  kalibre();
  bilgi();
  Serial.println("# HAZIR");
}

void loop() {
  while (Serial.available()) {
    char c = Serial.read();
    if (c == 'b' && sensorVar) {
      akis = true; sira = 0; baslangicMs = millis(); sonUs = micros();
      Serial.println("# BASLADI");
    } else if (c == 'b') {
      // Sessiz kalma: bilgisayar neden baslamadigini gorsun
      Serial.println("# HATA: MPU bulunamadi. Kablolari kontrol et, sonra karti USB'den cikarip tak.");
    } else if (c == 's') {
      akis = false; Serial.println("# DURDU");
    } else if (c == 'k' && sensorVar) {
      bool eski = akis; akis = false; kalibre(); akis = eski;
    } else if (c == 'i') {
      bilgi();
    }
  }

  if (!akis) { delay(2); return; }

  uint32_t simdi = micros();
  if (simdi - sonUs < 10000) return;             // 100 Hz
  sonUs += 10000;
  if (simdi - sonUs > 100000) sonUs = simdi;      // cok geride kaldiysa yetis

  float v[6];
  if (!olcum(v)) { hataSay++; return; }

  // Besleme kablosu bir an koparsa sensor uyku halinde acilir ve ivme hep tam 0 gelir.
  // O olcumleri gonderme, sensoru yeniden ayarla ve bilgisayara haber ver.
  static int sifirSay = 0;
  static uint32_t sonUyari = 0;
  if (v[0] == 0 && v[1] == 0 && v[2] == 0) {
    sira++; hataSay++;
    if (++sifirSay >= 3) {
      sifirSay = 0;
      sensorAyarla();
      if (sonUyari == 0 || millis() - sonUyari > 1000) {
        sonUyari = millis();
        Serial.println("# HATA: Sensorun elektrigi kesildi (VCC/GND kablosu temassiz). Yeniden uyandirildi.");
      }
    }
    return;
  }
  sifirSay = 0;

  Serial.printf("D,%lu,%lu,%.3f,%.3f,%.3f,%.1f,%.1f,%.1f\n",
                sira++, millis() - baslangicMs, v[0], v[1], v[2], v[3], v[4], v[5]);
}
