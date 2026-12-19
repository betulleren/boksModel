# MPU6050 Sensörü ve Makine Öğrenmesi ile Boks Hareketlerinin Tanınması

*MPU6050 Sensor and Machine Learning Based Boxing Movement Recognition*

## 1. Ad Soyad

*Bölüm*

*Üniversite*

*Şehir, Ülke*

e-posta adresi

## 2. Ad Soyad

*Bölüm*

*Üniversite*

*Şehir, Ülke*

e-posta adresi

## 3. Ad Soyad

*Bölüm*

*Üniversite*

*Şehir, Ülke*

e-posta adresi

**Özetçe**—Bu çalışma, MPU6050 ivmeölçer ve jiroskop sensörü ile toplanan hareket verilerini kullanarak boks hareketlerini tanıyan uçtan uca bir sistemi sunmaktadır. Sistem; ESP32 tabanlı sensör verisi toplama, ivme eşiklerine dayalı hareket algılama, bir saniyelik pencere oluşturma, istatistiksel özellik çıkarma, makine öğrenmesi tabanlı sınıflandırma, gömülü karta model aktarımı ve Flutter arayüzü ile antrenman takibini kapsamaktadır. Çalışmada veri setinde 301 pencere üzerinden bırakılan kayıt değerlendirmesi yapılmış ve elde edilen sınıflandırma doğruluğu yüzde 99 olarak hesaplanmıştır. Sonuçlar, sensör takılışı ve kayıt oturumu değişikliklerinde sistem davranışının ölçülmesi için daha geniş veri setleri ve bağımsız kullanıcı testleriyle desteklenmesi gerektiğini göstermektedir.

**Anahtar Kelimeler**—boks hareket tanıma, MPU6050, ESP32, makine öğrenmesi, ivmeölçer, gömülü sistem.

**Abstract**—This study presents an end to end system that recognizes boxing movements using acceleration and gyroscope data collected by an MPU6050 sensor. The system includes ESP32 based sensor data acquisition, acceleration threshold based movement detection, one second window extraction, statistical feature extraction, machine learning based classification, embedded model deployment, and training monitoring through a Flutter interface. A leave record out evaluation was performed on 301 windows in the available dataset, and the resulting classification accuracy was 99 percent. The findings indicate that larger datasets and independent user tests are needed to assess robustness across sensor placement and recording sessions.

**Keywords**—boxing movement recognition, MPU6050, ESP32, machine learning, accelerometer, embedded system.

# I. Giriş

Antrenman sırasında yapılan hareketlerin otomatik olarak sayılması ve sınıflandırılması, spor performansının dijital olarak izlenmesine olanak sağlamaktadır. Boks antrenmanlarında hareket çeşitliliği ve hızlı geçişler manuel sayımı zorlaştırmaktadır. Bu çalışmada, bileğe takılan atalet ölçüm birimi ile alınan ivme ve jiroskop verilerinden jab, kroşe ve aparkat gibi hareketleri tanıyan; hareket sayısını ve antrenman özetini WebSocket üzerinden mobil uygulamaya aktaran bir sistem geliştirilmiştir.

Projenin temel amaçları; taşınabilir ve düşük maliyetli sensör donanımı kullanılması, hareketlerin çevrim içi olmayarak karta gömülü olarak tanınabilmesi, kart ile mobil uygulama arasında tanımlı bir iletişim protokolünün bulunması ve veri toplama ile model değerlendirme süreçlerinin tekrarlanabilir olmasıdır.

Çalışmanın temel katkıları aşağıda özetlenmiştir:

1. MPU6050 sensöründen 100 Hz örneklenen ivme ve jiroskop verisinin ortak bir veri toplama ve özellik çıkarma hattına bağlanması.
2. İvmeye dayalı hareket algılama ve bir saniyelik pencere çıkarımıyla boks hareketlerinin sınıflandırılması.
3. Eğitilmiş Extra Trees modelinin ESP32 üzerinde çalıştırılmak üzere C temsiline dönüştürülmesi.
4. ESP32 ve Flutter uygulaması arasında sürüm numarası tanımlı bir WebSocket protokolü oluşturulması.

# II. İlgili Çalışmalar

Giyilebilir sensörlerle spor hareketlerinin tanınması, zaman serisi pencerelerinden özellik çıkarımı ve denetimli öğrenme yöntemlerinin birlikte kullanılmasına dayanır. İvmeölçer tabanlı sistemlerde genellikle zaman ve frekans alanı özellikleri; destek vektör makineleri, karar ağacı tabanlı yöntemler veya derin öğrenme modelleri ile sınıflandırılır. Bu çalışmada, gömülü kartta hesaplama maliyetini ve model aktarımını sınırlamak amacıyla sabit uzunlukta istatistiksel özellikler ve Extra Trees tabanlı bir sınıflandırıcı tercih edilmiştir.

Bu yaklaşımın avantajı, özellik çıkarma ve model çıkarımının açıklanabilir ve taşınabilir olmasıdır. Dezavantajı ise pencereleme, eşik ve sensör takılışına duyarlı olmasıdır. Bu nedenle çalışmada çeşitli kaydırılmış takılışları simüle etmek için veri artırımı uygulanmış ve kayıt oturumu etkisini ölçmek için leave record out değerlendirme kullanılmıştır.

# III. Materyal ve Yöntem

## A. Sistem Mimarisi

Önerilen sistem; sensör ve veri toplama kartı, model eğitimi aracılığıyla oluşturulan gömülü model, ESP32 uygulaması ve Flutter istemcisinden oluşmaktadır.

Sensör akışı, Şekil 1’de özetlenmiştir.

```text
MPU6050 -> VeriToplama.ino -> Seri Port -> Python Veri Toplama
       -> Pencere ve Özellik Çıkarma -> Extra Trees Eğitimi
       -> model/boks_model.joblib -> C Modeli -> BoksCihaz.ino
       -> WebSocket -> Flutter Uygulaması
```

**Şekil 1. Önerilen sistemin veri akışı.**

Donanım bileşenleri; Waveshare ESP32-S3-Zero kartı ve MPU6050 ivmeölçer jiroskop modülüdür [1], [2]. MPU6050’ın SDA ve SCL hatları sırasıyla ESP32-S3-Zero kartındaki GPIO 8 ve GPIO 9 pinlerine bağlanmıştır. Sistem 100 Hz örnekleme hızıyla çalışmak üzere yapılandırılmıştır.

## B. Veri Toplama

Veri toplama sürecinde sensör bileğe sabitlenmiş ve her kayıtta sensörün yönü, kolu ve gard konumu kontrol altında tutulmuştur. Her hareketin gerçekleştirilmesinden sonra kayıt kullanıcıya işaret ile bildirilmiştir. Hareket dışı durumları temsil etmek için bosta sınıfı kullanılmaktadır.

Veri kayıtları CSV ve JSON dosyalarıyla saklanmaktadır. CSV dosyası örnek numarası, milisaniye ve altı sensör kanalını içermektedir. JSON dosyası hareket, kişi, işaretler ve kayıtla ilgili bilgileri tutmaktadır.

## C. Hareket Algılama ve Pencereleme

Altı eksendeki ivme bileşenlerinden üç eksenli büyüklük hesaplanmıştır:

ivme büyüklüğü = sqrt(ax² + ay² + az²)

1.6 g eşiğini geçen bölgelerin maksimum ivme örneği hareket tepe noktası olarak alınır. Ardından tepeden 0.5 saniye önce ve 0.5 saniye sonra olmak üzere toplam 100 örneklik bir pencere oluşturulur. Ardışık algılanan hareketler arasındaki en düşük mesafe 0.3 saniye olarak belirlenmiştir.

## D. Özellik Çıkarma

Her pencere altı sensör kanalına ek olarak ivme ve jiroskop büyüklüğü kanallarından oluşan sekiz kanallı bir gösterime dönüştürülür. Her kanal için ortalama, standart sapma, minimum, maksimum, konum bazlı minimum ve maksimum değerleri, yüzde 25 ve yüzde 75 yüzdelikleri ile kare ortalaması çıkarılır.

Ek olarak pencere on eşit parçaya bölünerek her parçanın kanal ortalamaları elde edilmiştir. Ivme ve jiroskop kanalları kendi tepe değerlerine göre normalize edilerek on parçalı şekil temsilleri oluşturulmuştur. Nihai özellik vektörünün boyutu, cihaz yazılımında modelin beklediği özellik sayısı olarak eşleştirilmiştir.

## E. Sınıflandırma ve Veri Artırımı

Sınıflandırıcı olarak Extra Trees yöntemi kullanılmıştır [3]. Modelde 40 karar ağacı, dengeli sınıf ağırlıkları ve rastgele durum değeri sıfır olarak tanımlanmıştır. Tensor tabanlı derin öğrenme yerine ağaç temelli model seçilmesinin temel nedeni; ESP32 belleğine ve işlem gücüne uygun C model temsilinin üretilmesidir.

Hassas sensör takılış açılarına karşı dayanıklılığı artırmak için her pencerenin x, y ve z eksenlerinde belirtilen aralıklarda döndürülmüş kopyaları üretilmiştir. Eğitimde her örnek için kendisi ve on döndürülmüş kopya kullanılmaktadır.

## F. Gömülü Tanıma ve Mobil İletişim

Eğitilmiş model joblib dosyasından C başlık dosyasına aktarılır ve ESP32 üzerinde yürütülür. Kart, sensör örneklerini 100 Hz’de okur, ortak algılama kurallarıyla hareketleri bulur ve Python özelliği çıkarma sürecine eşdeğer özellik hesapları yapar. Modelin olasılık çıktılarında en yüksek olasılık yüzde 50’nin altındaysa hareket belirsiz olarak işaretlenir.

Kart; BoksTakip Wi-Fi erişim noktası, 80 numaralı HTTP sunucusu ve 81 numaralı WebSocket sunucusu üzerinden mobil uygulamayla haberleşir [4]. Uygulama; eğitimi başlatma, durdurma, durum sorgulama ve isteğe bağlı ham sensör akışı için JSON komutları gönderir. Kart ise başlangıç, hareket, bitiş, durum ve hata mesajlarını yayınlar.

## G. Değerlendirme Yöntemi

Model performansı, her kaydın sırayla dışarıda bırakıldığı kayıt bazlı çapraz doğrulama yaklaşımıyla değerlendirilmiştir. Kopyalar teste dahil edilmemiştir. Ayrıca birden fazla kullanıcı verisi bulunduğunda kullanıcı bazlı test uygulanabilmektedir.

Bu çalışmada eldeki kayıtlar incelenerek egit.py çalıştırılmıştır. Çıktıda dört sınıf için toplam 301 örnek elde edilmiş, sınıflandırma raporu ve karışıklık matrisi üretilmiştir. Proje koddaki Duz sınıfı HARIC listesinde olduğundan bu değerlendirme aparkat, bosta, jab ve kroşe sınıflarını kapsamıştır.

# IV. Deneysel Sonuçlar

## A. Veri Seti

Eğitim sırasında kullanılan örnek sayıları Tablo 1’de verilmiştir.

**TABLO I. Değerlendirmede Kullanılan Örnek Dağılımı**

| Sınıf | Örnek sayısı |
|---|---:|
| Aparkat | 37 |
| Bosta | 136 |
| Jab | 66 |
| Kroşe | 62 |
| Toplam | 301 |

Değerlendirme sırasında 12 kayıt okunmuş ve iki kayıtın yeterli eşik üstü örnek üretemediği görülmüştür. Bu durum veri setindeki sınıf dağılımı ve hareket işaretleme kalitesinin daha fazla çeşitlendirilmesi gerektiğini göstermektedir.

## B. Sınıflandırma Performansı

Leave record out yaklaşımında elde edilen genel doğruluk yüzde 99 olarak bulunmuştur. Yumruk sınıfları için doğruluk yüzde 99.4, bosta sınıfı için doğruluk yüzde 99.3 olarak raporlanmıştır. Modelin olasılık çıktısına göre belirsiz olarak işaretlenen yumruk örneklerinin oranı yüzde 7.3 olarak hesaplanmıştır.

**TABLO II. Sınıf Bazlı Sınıflandırma Sonuçları**

| Sınıf | Kesinlik | Duyarlılık | F1 değeri | Destek |
|---|---:|---:|---:|---:|
| Aparkat | 1.00 | 0.97 | 0.99 | 37 |
| Bosta | 1.00 | 0.99 | 1.00 | 136 |
| Jab | 0.99 | 1.00 | 0.99 | 66 |
| Kroşe | 0.98 | 1.00 | 0.99 | 62 |

Karışıklık matrisi incelendiğinde aparkat örneklerinden birinin jab olarak, bosta örneklerinden birinin jab olarak sınıflandırıldığı görülmektedir. Diğer sınıflar için hatalı sınıflandırma oluşmamıştır.

**TABLO III. Karışıklık Matrisi**

| Gerçek \ Tahmin | Aparkat | Bosta | Jab | Kroşe |
|---|---:|---:|---:|---:|
| Aparkat | 36 | 0 | 0 | 1 |
| Bosta | 0 | 135 | 1 | 0 |
| Jab | 0 | 0 | 66 | 0 |
| Kroşe | 0 | 0 | 0 | 62 |

Bu sonuçlar sınıf ayrımına yönelik umut verici performans göstermektedir. Ancak tek kullanıcıya ait veri ve tek sensör takılışı değerlendirmesi olduğu için sonuçlar bağımsız kullanıcılar için genellenebilir olarak kabul edilmemelidir. Özellikle tek ve daha az hareketli bosta kayıtlarının bulunduğu veri setinde bosta doğruluk değeri iyimser olabilir.

## C. Sistem Entegrasyonu

Geliştirilen Flutter istemcisi kartla veya simülatörle WebSocket üzerinden bağlanabilir. Gerçek kart kullanımında telefonun BoksTakip ağına bağlanması ve mobil veri kullanımıyla oluşabilecek yönlendirme sorunlarının önlenmesi gerekmektedir. Kart üzerinde tanıma, iletişim protokolü ve Wi-Fi sunucusu birlikte çalışacak şekilde tasarlanmıştır.

# V. Tartışma

Önerilen sistemin kayıt bazlı değerlendirmede yüksek doğruluk göstermesi, ivme ve jiroskop tabanlı sabit özelliklerin boks hareketlerinin ayrımında etkili olabileceğini göstermektedir. Ancak veri setindeki hareket çeşitliği sınırlı olduğundan elde edilen performans gerçek kullanım oranını aşırı tahmin edebilir.

Sistemdeki ana sınırlamalar şunlardır:

1. Tek sensör yalnızca takılı olduğu kolun hareketini gözlemleyebilir.
2. Sensör takılış açısı, bilek sıkılığı ve hareket gücü modelin sonuçlarını etkileyebilir.
3. Mevcut veri setinde duz sınıfı HARIC listesinde olduğu için değerlendirmeye dahil edilmemiştir.
4. Bosta sınıfı için yeterli çeşit ve kişi sayısı bulunmadığında hata oranları iyimser olabilir.
5. Kartta Python ve C özellik çıkarma uygulamalarının eşdeğerliği doğrulama kodlarıyla test edilmelidir.

Gelecek çalışmalarda daha fazla kullanıcıdan, farklı zamanlarda ve farklı gard pozisyonlarından veri toplanmalıdır. Kişi bazlı ayrım, oturum bazlı ayrım ve dış veri kümesi testleri raporlanmalıdır. Modelin C ve Python sürümleri için bire bir tahmin karşılaştırmaları yapılmalı; belirsiz sonuçların kullanıcı deneyimine etkisi ölçülmelidir.

# VI. Sonuç

Bu çalışmada MPU6050 sensörü, ESP32-S3-Zero kartı, Extra Trees sınıflandırıcısı, gömülü model aktarımı ve Flutter istemcisi kullanılarak bir boks hareket tanıma sistemi tasarlanmış ve uygulanmıştır. Sistem veri toplama, pencereleme, özellik çıkarma, model eğitimi, kartta çıkarım ve antrenman sonuçlarının mobil uygulamada sunulmasını kapsamaktadır.

Elde bulunan kayıtlar üzerinde yapılan kayıt bazlı değerlendirmede dört sınıf için yüzde 99 doğruluk elde edilmiştir. Sonuçlar sistemin sınıflandırma açısından kullanılabilir olduğunu göstermekte; yüksek doğruluk tek kullanıcıya ve mevcut kayıt koşullarına bağlı kalmaksızın bağımsız doğrulama yapılmadan genellenmemelidir. Gelecek sürümlerde veri setinin genişletilmesi, kartta ve Python’da tahmin eşdeğerliğinin doğrulanması ve bağımsız kullanıcı testleri ile sistemin güvenilirliği artırılmalıdır.

# Kaynaklar

[1] TDK InvenSense, “MPU-6000 and MPU-6050 Product Specification,” Technical Datasheet.

[2] Espressif Systems, “ESP32-S3 Series Datasheet,” Technical Documentation.

[3] F. Pedregosa and others, “Scikit-learn: Machine Learning in Python,” Journal of Machine Learning Research, 2011.

[4] M. Sattler, “Arduino WebSockets,” Software Library for Arduino.

[5] BoksModel, “README.md: MPU6050 and ESP32 based boxing movement recognition system,” Project Documentation.

[6] BoksModel, “egit.py,” Dataset creation, model training and evaluation application.

[7] BoksModel, “ortak.py,” Shared sampling, windowing and feature extraction application.

[8] BoksModel, “PROTOKOL.md,” Board and application WebSocket communication protocol.
