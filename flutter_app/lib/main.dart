// BoksTakip - Profesyonel Boks & Antrenman Takip Uygulaması
// WebSocket üzerinden ESP32 kartı / Simülatör ile haberleşir (PROTOKOL.md).

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BoksApp());
}

class BoksApp extends StatelessWidget {
  const BoksApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Profesyonel Spor Salonu Renk Paleti: Lacivert, Mavi, Krem, Gri
    const lacivertPrimary = Color(0xFF0F172A); // Slate 900
    const elektrikMavi = Color(0xFF2563EB); // Blue 600
    const kremZemin = Color(0xFFF8FAFC); // Off-White / Cream background

    return MaterialApp(
      title: 'BoksTakip PRO',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: kremZemin,
        colorScheme: ColorScheme.fromSeed(
          seedColor: lacivertPrimary,
          primary: lacivertPrimary,
          secondary: elektrikMavi,
          surface: Colors.white,
          brightness: Brightness.light,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: lacivertPrimary,
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: false,
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 2,
          shadowColor: Colors.black.withValues(alpha: 0.06),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        chipTheme: ChipThemeData(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      home: const AnaEkran(),
    );
  }
}

// ============================================================ VERİ MODELLERİ

class Hareket {
  final int no;
  final String ad;
  final double guven;
  final double guc;
  final double t;

  Hareket.json(Map<String, dynamic> m)
      : no = (m['no'] as num?)?.toInt() ?? 0,
        ad = (m['hareket'] ?? m['ad'] ?? 'belirsiz').toString(),
        guven = (m['guven'] as num?)?.toDouble() ?? 0.0,
        guc = (m['guc'] as num?)?.toDouble() ?? 0.0,
        t = (m['t'] as num?)?.toDouble() ?? 0.0;

  int get guvenYuzde => (guven > 1 ? guven : guven * 100).round();
}

class AntrenmanKaydi {
  final int no;
  final DateTime baslangic;
  final int hedefSure;
  final List<Hareket> hareketler = [];
  Map<String, dynamic>? ozet;

  AntrenmanKaydi({
    required this.no,
    required this.baslangic,
    required this.hedefSure,
  });

  bool get tamamlandi => ozet != null;

  double get sureSn {
    final s = ozet?['sure'];
    if (s is num) return s.toDouble();
    if (hareketler.isNotEmpty) return hareketler.first.t;
    return 0;
  }

  int get toplamVurus {
    final t = ozet?['toplam'];
    if (t is num) return t.toInt();
    return hareketler.length;
  }

  double get dakikada {
    final d = ozet?['dakikada'];
    if (d is num) return d.toDouble();
    final s = sureSn;
    return s > 0 ? toplamVurus / s * 60 : 0;
  }

  Map<String, int> get sayilar {
    final ham = ozet?['sayilar'];
    if (ham is Map) {
      return ham.map((k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0));
    }
    final m = <String, int>{};
    for (final h in hareketler) {
      m[h.ad] = (m[h.ad] ?? 0) + 1;
    }
    return m;
  }

  Map<String, double> get ortGucDagilimi {
    final ham = ozet?['ort_guc'];
    if (ham is Map) {
      return ham.map((k, v) => MapEntry(k.toString(), (v as num?)?.toDouble() ?? 0.0));
    }
    final toplam = <String, double>{};
    final adet = <String, int>{};
    for (final h in hareketler) {
      toplam[h.ad] = (toplam[h.ad] ?? 0) + h.guc;
      adet[h.ad] = (adet[h.ad] ?? 0) + 1;
    }
    return toplam.map((k, v) => MapEntry(k, v / (adet[k] ?? 1)));
  }

  double get genelOrtGuc {
    if (hareketler.isNotEmpty) {
      double top = 0;
      for (final h in hareketler) {
        top += h.guc;
      }
      return top / hareketler.length;
    }
    final s = sayilar;
    final g = ortGucDagilimi;
    double agirlikli = 0;
    int adet = 0;
    for (final e in s.entries) {
      final ort = g[e.key];
      if (ort != null && e.value > 0) {
        agirlikli += ort * e.value;
        adet += e.value;
      }
    }
    return adet > 0 ? agirlikli / adet : 0;
  }

  double get enYuksekGuc {
    double mx = 0;
    for (final h in hareketler) {
      if (h.guc > mx) mx = h.guc;
    }
    return mx;
  }
}

/// Kartla bağlantı ve antrenman yönetimi.
class Cihaz extends ChangeNotifier {
  String adres = 'ws://192.168.4.1:81';

  WebSocketChannel? _kanal;
  StreamSubscription? _abone;
  Timer? _yenidenBaglan;
  bool _kapatildi = false;

  bool bagli = false;
  bool baglaniyor = false;
  bool durumGeldi = false;
  String? hata;

  bool sensor = false;
  bool calisiyor = false;
  List<String> siniflar = [];
  int sure = 60;
  DateTime? baslangic;
  final List<Hareket> hareketler = [];
  Map<String, dynamic>? ozet;
  final List<AntrenmanKaydi> antrenmanlar = [];
  AntrenmanKaydi? _aktif;

  bool hamAcik = false;
  double? hamA;

  bool get yenilenebilirVeriVar =>
      hareketler.isNotEmpty || ozet != null || antrenmanlar.isNotEmpty;

  Map<String, int> get sayilar {
    final s = <String, int>{for (final c in siniflar) c: 0};
    for (final h in hareketler) {
      s[h.ad] = (s[h.ad] ?? 0) + 1;
    }
    return s;
  }

  double get gecen {
    if (!calisiyor || baslangic == null) return 0;
    return DateTime.now().difference(baslangic!).inMilliseconds / 1000.0;
  }

  static String formatAdres(String input) {
    var s = input.trim();
    if (s.isEmpty) return s;
    if (!s.startsWith('ws://') && !s.startsWith('wss://')) {
      s = 'ws://$s';
    }
    try {
      final uri = Uri.parse(s);
      if (!uri.hasPort && uri.host.isNotEmpty) {
        final scheme = uri.scheme;
        final host = uri.host;
        final path = uri.path;
        s = '$scheme://$host:81$path';
      }
    } catch (_) {}
    return s;
  }

  void baglan([String? yeniAdres]) {
    if (yeniAdres != null) {
      adres = formatAdres(yeniAdres);
    } else {
      adres = formatAdres(adres);
    }
    _kapatildi = false;
    _yenidenBaglan?.cancel();
    _kanaliKapat();
    bagli = false;
    baglaniyor = true;
    durumGeldi = false;
    hata = null;
    notifyListeners();

    try {
      final uri = Uri.parse(adres);
      final kanal = WebSocketChannel.connect(uri);
      _kanal = kanal;
      kanal.ready.then((_) {
        if (_kanal != kanal) return;
        bagli = true;
        baglaniyor = false;
        hata = null;
        gonder({'komut': 'durum'});
        if (hamAcik) gonder({'komut': 'ham', 'acik': true});
        notifyListeners();
      }).catchError((e) {
        if (_kanal == kanal) _koptu('Bağlanılamadı');
      });
      _abone = kanal.stream.listen(
        _mesajGeldi,
        onError: (e) {
          if (_kanal == kanal) _koptu('Bağlantı hatası');
        },
        onDone: () {
          if (_kanal == kanal) _koptu('Bağlantı koptu');
        },
      );
    } catch (e) {
      _koptu('Geçersiz adres: $adres');
    }
  }

  void _koptu(String neden) {
    if (!bagli && !baglaniyor && _yenidenBaglan != null && _yenidenBaglan!.isActive) return;
    _kanaliKapat();
    bagli = false;
    baglaniyor = false;
    durumGeldi = false;
    hata = neden;
    notifyListeners();
    if (!_kapatildi) {
      _yenidenBaglan?.cancel();
      _yenidenBaglan = Timer(const Duration(seconds: 2), () => baglan());
    }
  }

  void _kanaliKapat() {
    _abone?.cancel();
    _abone = null;
    try {
      _kanal?.sink.close();
    } catch (_) {}
    _kanal = null;
  }

  void _mesajGeldi(dynamic metin) {
    final Map<String, dynamic> m;
    try {
      m = jsonDecode(metin as String) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (m['tip']) {
      case 'durum':
        durumGeldi = true;
        sensor = m['sensor'] == true;
        siniflar = List<String>.from(m['siniflar'] ?? const []);
        sure = (m['sure'] as num?)?.toInt() ?? sure;
        final kartCalisiyor = m['calisiyor'] == true;
        if (kartCalisiyor && !calisiyor) {
          final g = (m['gecen'] as num?)?.toDouble() ?? 0;
          final bas = DateTime.now().subtract(Duration(milliseconds: (g * 1000).round()));
          baslangic = bas;
          if (_aktif == null) {
            final yeni = AntrenmanKaydi(
              no: antrenmanlar.length + 1,
              baslangic: bas,
              hedefSure: sure,
            );
            antrenmanlar.add(yeni);
            _aktif = yeni;
          }
        }
        calisiyor = kartCalisiyor;
        break;
      case 'basladi':
        calisiyor = true;
        sure = (m['sure'] as num?)?.toInt() ?? sure;
        final bas = DateTime.now();
        baslangic = bas;
        hareketler.clear();
        ozet = null;
        final yeni = AntrenmanKaydi(
          no: antrenmanlar.length + 1,
          baslangic: bas,
          hedefSure: sure,
        );
        antrenmanlar.add(yeni);
        _aktif = yeni;
        break;
      case 'hareket':
        final h = Hareket.json(m);
        hareketler.insert(0, h);
        _aktif ??= _yeniAntrenmanBaslat();
        _aktif!.hareketler.insert(0, h);
        break;
      case 'bitti':
        calisiyor = false;
        ozet = m;
        _aktif?.ozet = m;
        _aktif = null;
        break;
      case 'ham':
        hamA = (m['a'] as num?)?.toDouble();
        break;
      case 'hata':
        hata = 'Kart: ${m['mesaj']}';
        break;
    }
    notifyListeners();
  }

  void gonder(Map<String, dynamic> komut) {
    try {
      _kanal?.sink.add(jsonEncode(komut));
    } catch (_) {}
  }

  void baslat(int sn) => gonder({'komut': 'baslat', 'sure': sn});
  void durdur() => gonder({'komut': 'durdur'});
  void kalibre() => gonder({'komut': 'kalibre'});

  void hamAyarla(bool acik) {
    hamAcik = acik;
    if (!acik) hamA = null;
    gonder({'komut': 'ham', 'acik': acik});
    notifyListeners();
  }

  AntrenmanKaydi _yeniAntrenmanBaslat() {
    final yeni = AntrenmanKaydi(
      no: antrenmanlar.length + 1,
      baslangic: baslangic ?? DateTime.now(),
      hedefSure: sure,
    );
    antrenmanlar.add(yeni);
    return yeni;
  }

  /// Listelenen antrenmanları, hareketleri ve antrenman özetini temizler.
  void temizle() {
    if (!yenilenebilirVeriVar) return;
    hareketler.clear();
    ozet = null;
    antrenmanlar.clear();
    _aktif = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _kapatildi = true;
    _yenidenBaglan?.cancel();
    _kanaliKapat();
    super.dispose();
  }
}

// ============================================================ ARAYÜZ (UI)

class AnaEkran extends StatefulWidget {
  const AnaEkran({super.key});

  @override
  State<AnaEkran> createState() => _AnaEkranState();
}

class _AnaEkranState extends State<AnaEkran> {
  final cihaz = Cihaz();
  int secilenSure = 60;
  Timer? _saat;
  final Set<int> _acikAntrenmanlar = {};
  int _sonAcilanNo = 0;

  @override
  void initState() {
    super.initState();
    cihaz.addListener(_cihazDegisti);
    cihaz.baglan();
    _saat = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted && cihaz.calisiyor) setState(() {});
    });
  }

  void _cihazDegisti() {
    if (cihaz.antrenmanlar.isNotEmpty) {
      final sonNo = cihaz.antrenmanlar.last.no;
      if (sonNo > _sonAcilanNo) {
        _sonAcilanNo = sonNo;
        _acikAntrenmanlar.add(sonNo);
      }
    }
  }

  void _verileriTemizle() {
    _acikAntrenmanlar.clear();
    _sonAcilanNo = 0;
    cihaz.temizle();
  }

  @override
  void dispose() {
    cihaz.removeListener(_cihazDegisti);
    _saat?.cancel();
    cihaz.dispose();
    super.dispose();
  }

  Future<void> _adresDegistir() async {
    final yeni = await showDialog<String>(
      context: context,
      builder: (ctx) => _AdresDialog(mevcutAdres: cihaz.adres),
    );
    if (yeni != null && yeni.trim().isNotEmpty) {
      cihaz.baglan(yeni);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: cihaz,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2563EB).withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.sports_mma_rounded, color: Color(0xFF3B82F6), size: 22),
                ),
                const SizedBox(width: 12),
                const Text(
                  'BOKS TAKİP',
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.2,
                    fontSize: 20,
                  ),
                ),
              ],
            ),
            actions: [
              _baglantiRozeti(),
              IconButton(
                icon: const Icon(Icons.settings_rounded, color: Colors.white70),
                onPressed: _adresDegistir,
                tooltip: 'Adres Ayarları',
              ),
              const SizedBox(width: 4),
            ],
          ),
          body: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _baglantiBandi(),
                const SizedBox(height: 16),
                _antrenmanPaneli(),
                const SizedBox(height: 16),
                _sayilarGrid(),
                if (cihaz.ozet != null) ...[
                  const SizedBox(height: 16),
                  _ozetKarti(cihaz.ozet!),
                ],
                const SizedBox(height: 20),
                _antrenmanlarBasligi(),
                const SizedBox(height: 8),
                _antrenmanListesi(),
              ],
            ),
          ),
        );
      },
    );
  }

  /// App Bar içinde sağ üstte mini bağlantı durumu göstergesi
  Widget _baglantiRozeti() {
    final bool bagli = cihaz.bagli;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bagli ? const Color(0xFF10B981).withValues(alpha: 0.2) : const Color(0xFFEF4444).withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: bagli ? const Color(0xFF10B981) : const Color(0xFFEF4444),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: bagli ? const Color(0xFF10B981) : const Color(0xFFEF4444),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            bagli ? 'ÇEVRİMİÇİ' : 'ÇEVRİMDIŞI',
            style: TextStyle(
              color: bagli ? const Color(0xFF34D399) : const Color(0xFFF87171),
              fontSize: 11,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.8,
            ),
          ),
        ],
      ),
    );
  }

  /// Ekranın üst kısmındaki bilgi bandı (Sensör durumu + Canlı İvme Akışı)
  Widget _baglantiBandi() {
    final String durumMetni;
    final IconData iconData;
    final Color durumRengi;

    if (cihaz.bagli) {
      if (!cihaz.durumGeldi) {
        durumMetni = 'Bağlı - Durum alınıyor...';
        iconData = Icons.sync_rounded;
        durumRengi = const Color(0xFF2563EB);
      } else if (cihaz.sensor) {
        durumMetni = 'Sensör Hazır';
        iconData = Icons.sensors_rounded;
        durumRengi = const Color(0xFF059669);
      } else {
        durumMetni = 'SENSOR YOK (Kabloyu kontrol et)';
        iconData = Icons.warning_amber_rounded;
        durumRengi = const Color(0xFFD97706);
      }
    } else if (cihaz.baglaniyor) {
      durumMetni = 'Bağlanıyor: ${cihaz.adres}';
      iconData = Icons.wifi_find_rounded;
      durumRengi = const Color(0xFF2563EB);
    } else {
      durumMetni = '${cihaz.hata ?? 'Bağlı Değil'} - Yeniden deneniyor...';
      iconData = Icons.wifi_off_rounded;
      durumRengi = const Color(0xFFDC2626);
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(iconData, size: 20, color: durumRengi),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                durumMetni,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF1E293B),
                ),
              ),
            ),
            if (cihaz.bagli) ...[
              Container(
                height: 24,
                width: 1,
                color: const Color(0xFFE2E8F0),
                margin: const EdgeInsets.symmetric(horizontal: 8),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    cihaz.hamA != null ? '${cihaz.hamA!.toStringAsFixed(2)} g' : 'Canlı İvme',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF475569)),
                  ),
                  const SizedBox(width: 4),
                  Transform.scale(
                    scale: 0.8,
                    child: Switch(
                      value: cihaz.hamAcik,
                      activeThumbColor: const Color(0xFF2563EB),
                      onChanged: cihaz.hamAyarla,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Antrenman Kontrol Kartı (Sayaç / Başlat / Durdur)
  Widget _antrenmanPaneli() {
    if (cihaz.calisiyor) {
      final kalan = (cihaz.sure - cihaz.gecen).clamp(0, cihaz.sure.toDouble());
      final progress = cihaz.sure > 0 ? (cihaz.gecen / cihaz.sure).clamp(0.0, 1.0) : 0.0;
      final kalanDakika = (kalan / 60).floor();
      final kalanSaniye = (kalan % 60).ceil();
      final sureFormat = '${kalanDakika.toString().padLeft(2, '0')}:${kalanSaniye.toString().padLeft(2, '0')}';

      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF0F172A).withValues(alpha: 0.25),
              blurRadius: 16,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: const BoxDecoration(
                    color: Color(0xFFEF4444),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                const Text(
                  'ANTRENMAN SÜRÜYOR',
                  style: TextStyle(
                    color: Color(0xFF94A3B8),
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              sureFormat,
              style: const TextStyle(
                fontSize: 56,
                fontWeight: FontWeight.w900,
                color: Colors.white,
                letterSpacing: 2,
              ),
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 10,
                backgroundColor: Colors.white12,
                valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF2563EB)),
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: FilledButton.icon(
                onPressed: cihaz.durdur,
                icon: const Icon(Icons.stop_rounded, size: 22),
                label: const Text(
                  'ANTRENMANI DURDUR',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, letterSpacing: 1),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFEF4444),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.timer_outlined, color: Color(0xFF2563EB), size: 20),
                SizedBox(width: 8),
                Text(
                  'ANTRENMAN SÜRESİ SEÇİN',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF64748B),
                    letterSpacing: 1,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [15, 30, 60, 120, 180].map((s) {
                final secili = secilenSure == s;
                final metin = s < 60 ? '$s sn' : '${s ~/ 60} dk';
                return ChoiceChip(
                  label: Text(metin),
                  selected: secili,
                  selectedColor: const Color(0xFF0F172A),
                  backgroundColor: const Color(0xFFF1F5F9),
                  labelStyle: TextStyle(
                    color: secili ? Colors.white : const Color(0xFF334155),
                    fontWeight: FontWeight.bold,
                  ),
                  onSelected: (_) => setState(() => secilenSure = s),
                );
              }).toList(),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: FilledButton.icon(
                      onPressed: cihaz.bagli && cihaz.sensor ? () => cihaz.baslat(secilenSure) : null,
                      icon: const Icon(Icons.play_arrow_rounded, size: 24),
                      label: const Text('BAŞLAT', style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1)),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        disabledBackgroundColor: const Color(0xFFCBD5E1),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: cihaz.bagli ? cihaz.kalibre : null,
                    icon: const Icon(Icons.tune_rounded, size: 20),
                    label: const Text('Kalibre', style: TextStyle(fontWeight: FontWeight.bold)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF0F172A),
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Vuruş tipleri ve sayıları (JAB, KROSE vb. kartlar)
  Widget _sayilarGrid() {
    final s = cihaz.sayilar;
    if (s.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'VURUŞ SAYILARI',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: Color(0xFF64748B),
            letterSpacing: 1,
          ),
        ),
        const SizedBox(height: 8),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            childAspectRatio: 2.5,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
          ),
          itemCount: s.length,
          itemBuilder: (context, i) {
            final entry = s.entries.elementAt(i);
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.02),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        entry.key.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const Text(
                        'Hareket',
                        style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF2563EB).withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${entry.value}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF2563EB),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }

  /// Antrenman bittiğinde çıkan özet kartı
  Widget _ozetKarti(Map<String, dynamic> o) {
    final sayilar = Map<String, dynamic>.from(o['sayilar'] ?? {});
    final guc = Map<String, dynamic>.from(o['ort_guc'] ?? {});
    final toplam = o['toplam'] ?? 0;
    final sure = o['sure'] ?? 0;
    final dakikada = o['dakikada'] ?? 0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF334155)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.emoji_events_rounded, color: Color(0xFFF59E0B), size: 24),
              SizedBox(width: 8),
              Text(
                'ANTRENMAN TAMAMLANDI',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: 15,
                  letterSpacing: 1,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _ozetMetrik('TOPLAM', '$toplam', 'Vuruş'),
                Container(width: 1, height: 28, color: const Color(0xFF334155)),
                _ozetMetrik('SÜRE', '$sure', 'Saniye'),
                Container(width: 1, height: 28, color: const Color(0xFF334155)),
                _ozetMetrik('HIZ', '$dakikada', 'Vuruş/dk'),
              ],
            ),
          ),
          if (sayilar.isNotEmpty) ...[
            const SizedBox(height: 14),
            const Text(
              'Detaylı Güç Dağılımı:',
              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            ...sayilar.entries.map((e) {
              final avgGuc = guc[e.key];
              final gucText = avgGuc is num ? '${avgGuc.toStringAsFixed(1)} g' : '-';
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      e.key.toUpperCase(),
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    Text(
                      '${e.value} adet  •  Ort. Güç: $gucText',
                      style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 12),
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _ozetMetrik(String etiket, String deger, String birim) {
    return Column(
      children: [
        Text(etiket, style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8), fontWeight: FontWeight.bold)),
        const SizedBox(height: 2),
        Text(deger, style: const TextStyle(fontSize: 18, color: Colors.white, fontWeight: FontWeight.w900)),
        Text(birim, style: const TextStyle(fontSize: 10, color: Color(0xFF64748B))),
      ],
    );
  }

  Widget _antrenmanlarBasligi() {
    final veriVar = cihaz.yenilenebilirVeriVar;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const Text(
          'ANTRENMANLAR & ANALİZ',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: Color(0xFF64748B),
            letterSpacing: 1,
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton.icon(
              onPressed: veriVar ? _verileriTemizle : null,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Yenile', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF2563EB),
                disabledForegroundColor: const Color(0xFF94A3B8),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '${cihaz.antrenmanlar.length} ANTRENMAN',
                style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Antrenman 1, 2, 3... şeklinde sıralı antrenman ve analiz listesi
  Widget _antrenmanListesi() {
    if (cihaz.antrenmanlar.isEmpty) {
      return Container(
        height: 180,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.sports_mma_outlined, size: 48, color: Colors.grey.shade400),
              const SizedBox(height: 10),
              Text(
                cihaz.calisiyor
                    ? 'Antrenman sürüyor, hareket bekleniyor...'
                    : 'Başlat\'a basın, her antrenman burada sırayla analiz edilir',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: cihaz.antrenmanlar.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, i) => _antrenmanKarti(cihaz.antrenmanlar[i]),
    );
  }

  Widget _antrenmanKarti(AntrenmanKaydi a) {
    final acik = _acikAntrenmanlar.contains(a.no);
    final aktifMi = cihaz.calisiyor && !a.tamamlandi;
    final sure = aktifMi ? cihaz.gecen : a.sureSn;
    final hiz = sure > 0 ? a.toplamVurus / sure * 60 : a.dakikada;
    final sayilar = a.sayilar;
    final ortGuc = a.ortGucDagilimi;
    final saatStr =
        '${a.baslangic.hour.toString().padLeft(2, '0')}:${a.baslangic.minute.toString().padLeft(2, '0')}:${a.baslangic.second.toString().padLeft(2, '0')}';

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: aktifMi ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
          width: aktifMi ? 1.5 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => setState(() {
              if (acik) {
                _acikAntrenmanlar.remove(a.no);
              } else {
                _acikAntrenmanlar.add(a.no);
              }
            }),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: aktifMi ? const Color(0xFF2563EB) : const Color(0xFF0F172A),
                    foregroundColor: Colors.white,
                    child: Text('${a.no}', style: const TextStyle(fontWeight: FontWeight.w900)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Antrenman ${a.no}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: aktifMi
                                    ? const Color(0xFF2563EB).withValues(alpha: 0.12)
                                    : const Color(0xFF10B981).withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                aktifMi ? 'SÜRÜYOR' : 'TAMAMLANDI',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: aktifMi ? const Color(0xFF2563EB) : const Color(0xFF059669),
                                ),
                              ),
                            ),
                            const Spacer(),
                            Text(
                              saatStr,
                              style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${a.toplamVurus} vuruş • ${sure.toStringAsFixed(1)} sn • ${hiz.toStringAsFixed(1)}/dk • Ort ${a.genelOrtGuc.toStringAsFixed(1)} g',
                          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    acik ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                    color: const Color(0xFF64748B),
                  ),
                ],
              ),
            ),
          ),
          if (acik) ...[
            const Divider(height: 1, color: Color(0xFFE2E8F0)),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _analizMetrik('TOPLAM', '${a.toplamVurus}', 'vuruş'),
                        _analizMetrik('SÜRE', sure.toStringAsFixed(1), 'sn'),
                        _analizMetrik('TEMPO', hiz.toStringAsFixed(1), 'vuruş/dk'),
                        _analizMetrik(
                          'ORT. GÜÇ',
                          a.genelOrtGuc > 0 ? a.genelOrtGuc.toStringAsFixed(1) : '-',
                          'g',
                        ),
                      ],
                    ),
                  ),
                  if (sayilar.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'Vuruş Dağılımı & Güç Analizi',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF334155)),
                    ),
                    const SizedBox(height: 8),
                    ...sayilar.entries.map((e) {
                      final oran = a.toplamVurus > 0 ? e.value / a.toplamVurus : 0.0;
                      final guc = ortGuc[e.key];
                      final gucStr = guc != null && guc > 0 ? '${guc.toStringAsFixed(1)} g' : '-';
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  e.key.toUpperCase(),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                Text(
                                  '${e.value} adet (%${(oran * 100).round()}) • Ort: $gucStr',
                                  style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: oran.clamp(0.0, 1.0),
                                minHeight: 6,
                                backgroundColor: const Color(0xFFE2E8F0),
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  e.key == 'belirsiz' ? const Color(0xFF94A3B8) : const Color(0xFF2563EB),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                  if (a.hareketler.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Hareket Akışı (${a.hareketler.length})',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF334155)),
                    ),
                    const SizedBox(height: 6),
                    ...a.hareketler.map((h) {
                      final belirsiz = h.ad == 'belirsiz';
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Text(
                              '#${h.no}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF64748B),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              h.ad.toUpperCase(),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: belirsiz ? const Color(0xFF94A3B8) : const Color(0xFF0F172A),
                              ),
                            ),
                            const Spacer(),
                            Text(
                              '${h.t.toStringAsFixed(1)} sn • ${h.guc.toStringAsFixed(1)} g • %${h.guvenYuzde}',
                              style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                      );
                    }),
                  ] else
                    const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: Text(
                        'Bu antrenmanda henüz algılanan vuruş yok.',
                        style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _analizMetrik(String etiket, String deger, String birim) {
    return Column(
      children: [
        Text(etiket, style: const TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.bold)),
        const SizedBox(height: 2),
        Text(deger, style: const TextStyle(fontSize: 15, color: Color(0xFF0F172A), fontWeight: FontWeight.w900)),
        Text(birim, style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8))),
      ],
    );
  }
}

class _AdresDialog extends StatefulWidget {
  final String mevcutAdres;

  const _AdresDialog({required this.mevcutAdres});

  @override
  State<_AdresDialog> createState() => _AdresDialogState();
}

class _AdresDialogState extends State<_AdresDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.mevcutAdres);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Row(
        children: [
          Icon(Icons.router_rounded, color: Color(0xFF0F172A)),
          SizedBox(width: 10),
          Text('Kart Bağlantı Adresi', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            style: const TextStyle(fontWeight: FontWeight.w600),
            decoration: InputDecoration(
              labelText: 'WebSocket Adresi',
              hintText: 'ws://192.168.4.1:81',
              prefixIcon: const Icon(Icons.link_rounded),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onSubmitted: (val) => Navigator.pop(context, val),
          ),
          const SizedBox(height: 12),
          const Text(
            '• Gerçek Kart: ws://192.168.4.1:81\n• Simülatör (PC): ws://<PC-IP>:81\n• Emülatör: ws://10.0.2.2:81',
            style: TextStyle(fontSize: 12, color: Color(0xFF64748B), height: 1.4),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Vazgeç', style: TextStyle(color: Color(0xFF64748B))),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, _controller.text),
          icon: const Icon(Icons.check_rounded, size: 18),
          label: const Text('Bağlan'),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF2563EB),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
      ],
    );
  }
}
