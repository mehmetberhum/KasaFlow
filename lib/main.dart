import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:image_picker/image_picker.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

// KasaFlow - Küçük işletmeler için gelir-gider takip uygulaması.
// Tüm kayıtlar yalnızca bu cihazda saklanır.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const KasaFlowApp());
}

const Color kTeal = Color(0xFF087F74);
const Color kDarkTeal = Color(0xFF074F49);
const Color kBackground = Color(0xFFF3F6F9);
const Color kGreen = Color(0xFF159A71);
const Color kRed = Color(0xFFE26964);

const List<String> kIncomeCategories = [
  'Ürün satışı',
  'Hizmet geliri',
  'Diğer gelir',
];
const List<String> kExpenseCategories = [
  'Kira',
  'Fatura',
  'Malzeme',
  'Personel',
  'Diğer gider',
];
const List<String> kMonths = [
  'Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran',
  'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık',
];

String money(double amount) {
  final negative = amount < 0 ? '-' : '';
  final parts = amount.abs().toStringAsFixed(2).split('.');
  final grouped = parts[0].replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (match) => '.',
  );
  return '$negative₺$grouped,${parts[1]}';
}

// Türkiye'de kullanılan 1.250,50 ve 1250.50 biçimlerini kabul eder.
// Kullanıcı girişinde yanlışlıkla 1,234.56 değerini 1,23 TL kabul etmeyelim.
// Desteklenen örnekler: 1250,50 / 1.250,50 / 1250.50 / 1.250.
// Tüm parasal tutarlar en fazla iki ondalık basamak içerebilir.
double? parseMoneyInput(String input) {
  var raw = input.trim().replaceAll('₺', '').replaceAll(RegExp(r'\s+'), '');
  if (raw.isEmpty || !RegExp(r'^[0-9.,]+$').hasMatch(raw)) {
    return null;
  }

  if (raw.contains(',') && raw.contains('.')) {
    if (!RegExp(r'^\d{1,3}(\.\d{3})+,\d{1,2}$').hasMatch(raw)) {
      return null;
    }
    raw = raw.replaceAll('.', '').replaceAll(',', '.');
  } else if (raw.contains(',')) {
    if (!RegExp(r'^\d+(,\d{1,2})?$').hasMatch(raw)) {
      return null;
    }
    raw = raw.replaceAll(',', '.');
  } else if (raw.contains('.')) {
    if (RegExp(r'^\d{1,3}(\.\d{3})+$').hasMatch(raw)) {
      raw = raw.replaceAll('.', '');
    } else if (!RegExp(r'^\d+\.\d{1,2}$').hasMatch(raw)) {
      return null;
    }
  }

  final amount = double.tryParse(raw);
  // Sunum/öğrenci projesi için taşmaya karşı makul üst sınır.
  if (amount == null || !amount.isFinite || amount <= 0 || amount > 999999999999.99) {
    return null;
  }
  return amount;
}

String shortDate(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}.'
    '${date.month.toString().padLeft(2, '0')}.${date.year}';

String monthLabel(DateTime date) => '${kMonths[date.month - 1]} ${date.year}';

class KasaEntry {
  final String id;
  final String title;
  final String category;
  final double amount;
  final bool income;
  final DateTime date;

  const KasaEntry({
    required this.id,
    required this.title,
    required this.category,
    required this.amount,
    required this.income,
    required this.date,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'category': category,
    'amount': amount,
    'income': income,
    'date': date.toIso8601String(),
  };

  factory KasaEntry.fromJson(Map<String, dynamic> json) => KasaEntry(
    id: json['id'] as String,
    title: json['title'] as String,
    category: json['category'] as String,
    amount: (json['amount'] as num).toDouble(),
    income: json['income'] as bool,
    date: DateTime.parse(json['date'] as String),
  );
}

// Fişte ödenecek tutarı bulmaya çalışır. Fiş düzenleri değişken olduğundan
// doğruluğu kullanıcı onayıyla sağlarız; rastgele sayıları toplam kabul etmeyiz.
double? receiptTotalFromText(String receiptText) {
  final lines = receiptText
      .split(RegExp(r'\r?\n'))
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  if (lines.isEmpty) return null;

  String normalize(String line) => line
      .toUpperCase()
      .replaceAll('İ', 'I')
      .replaceAll('Ş', 'S')
      .replaceAll('Ğ', 'G')
      .replaceAll('Ü', 'U')
      .replaceAll('Ö', 'O')
      .replaceAll('Ç', 'C')
      .replaceAll(RegExp(r'\s+'), ' ');

  // Aynı satırda birden çok sayı varsa para formatlı olanı tercih ederiz.
  // Örneğin "TOPLAM 3 KALEM 450,75" satırında 3 yerine 450,75 seçilir.
  double? sameLineAmount(String text) {
    final values = <(String, double)>[];
    for (final match in RegExp(r'\d[\d.,]*').allMatches(text)) {
      final token = match.group(0)!;
      final value = parseMoneyInput(token);
      if (value != null) values.add((token, value));
    }
    if (values.isEmpty) return null;
    for (final item in values) {
      if (RegExp(r'[,\.]\d{2}$').hasMatch(item.$1)) return item.$2;
    }
    return values.last.$2;
  }

  // Başlığın bir ALT satırına yalnızca tutar (ve isteğe bağlı TL) yazılmışsa
  // bunu kabul ederiz. "KDV 20,00" veya "FİŞ NO 12345" gibi satırları almayız.
  double? amountOnlyLine(String text) {
    var candidate = normalize(text).replaceAll('₺', '').trim();
    candidate = candidate.replaceFirst(RegExp(r'^(?:TL|TUTAR)\s*:?\s*'), '');
    final match = RegExp(r'^(\d[\d.,]*)(?:\s*TL)?$').firstMatch(candidate);
    if (match == null) return null;
    return parseMoneyInput(match.group(1)!);
  }

  // Öncelik: tahsil edilecek tutar, genel toplam, toplam.
  for (final label in ['ODENECEK', 'GENEL TOPLAM', 'TOPLAM', 'TOTAL']) {
    for (var i = lines.length - 1; i >= 0; i--) {
      final line = normalize(lines[i]);
      final pos = line.indexOf(label);
      if (pos < 0) continue;
      // KDV ve ara toplam tutarını yanlışlıkla gider olarak seçmeyelim.
      if (line.contains('ARA TOPLAM') ||
          line.contains('TOPLAM KDV') ||
          line.contains('VERGI TOPLAMI') ||
          line.contains('INDIRIM TOPLAMI')) {
        continue;
      }
      final amount = sameLineAmount(lines[i].substring(pos + label.length));
      if (amount != null) return amount;
      if (i + 1 < lines.length) {
        final below = amountOnlyLine(lines[i + 1]);
        if (below != null) return below;
      }
    }
  }
  return null;
}

// SQLite: gelir-gider kayıtlarını gerçekten bir veritabanı tablosuna yazar.
// Bu küçük öğrenci projesinde kodu basit tutmak için her değişiklikte
// tabloyu tek transaction içinde güncel listeyle eşitliyoruz.
class KasaDatabase {
  KasaDatabase._();
  static final KasaDatabase instance = KasaDatabase._();
  Database? _database;

  Future<Database> _open() async {
    if (_database != null) return _database!;
    final databasePath = await getDatabasesPath();
    final database = await openDatabase(
      '$databasePath/kasaflow.db',
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE entries (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            category TEXT NOT NULL,
            amount REAL NOT NULL,
            income INTEGER NOT NULL,
            date TEXT NOT NULL
          )
        ''');
      },
    );
    _database = database;
    return database;
  }

  Future<List<KasaEntry>> getEntries() async {
    final db = await _open();
    final rows = await db.query('entries');
    return rows.map((row) => KasaEntry(
      id: row['id'] as String,
      title: row['title'] as String,
      category: row['category'] as String,
      amount: (row['amount'] as num).toDouble(),
      income: (row['income'] as int) == 1,
      date: DateTime.parse(row['date'] as String),
    )).toList();
  }

  Future<void> replaceEntries(List<KasaEntry> entries) async {
    final db = await _open();
    await db.transaction((transaction) async {
      await transaction.delete('entries');
      final batch = transaction.batch();
      for (final item in entries) {
        batch.insert('entries', {
          'id': item.id,
          'title': item.title,
          'category': item.category,
          'amount': item.amount,
          'income': item.income ? 1 : 0,
          'date': item.date.toIso8601String(),
        });
      }
      await batch.commit(noResult: true);
    });
  }
}

class KasaFlowApp extends StatelessWidget {
  const KasaFlowApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'KasaFlow',
      locale: const Locale('tr', 'TR'),
      supportedLocales: const [Locale('tr', 'TR'), Locale('en', 'US')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: kBackground,
        colorScheme: ColorScheme.fromSeed(
          seedColor: kTeal,
          surface: Colors.white,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: kBackground,
          foregroundColor: Color(0xFF162C33),
          centerTitle: false,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 15, vertical: 15),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFDDE6E9)),
          ),
        ),
      ),
      home: const KasaHomePage(),
    );
  }
}

class KasaHomePage extends StatefulWidget {
  const KasaHomePage({super.key});

  @override
  State<KasaHomePage> createState() => _KasaHomePageState();
}

class _KasaHomePageState extends State<KasaHomePage> {
  static const String _storageKey = 'kasaflow_transactions_v2';
  static const String _migrationKey = 'kasaflow_sqlite_migrated_v1';
  static const String _budgetKey = 'kasaflow_monthly_budget_v1';
  final SharedPreferencesAsync _storage = SharedPreferencesAsync();
  Future<void> _writeQueue = Future<void>.value();
  List<KasaEntry> _entries = [];
  bool _loading = true;
  bool _databaseReady = false;
  int _page = 0;
  String _filter = 'Tümü';
  String _search = '';
  DateTimeRange? _dateRange;
  double _monthlyBudget = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    var sqlEntries = <KasaEntry>[];
    var databaseReady = false;
    try {
      sqlEntries = await KasaDatabase.instance.getEntries();
      databaseReady = true;
    } catch (_) {
      if (mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _notice('SQLite veritabanı açılamadı. Verileri kontrol edin.');
        });
      }
    }

    if (databaseReady) {
      // Eski kayıtları tek sefer taşı. Aktarım başarısız olursa en azından
      // SQLite'daki mevcut kayıtları koru; tekrar deneme hakkını kaybetme.
      try {
        final migrated = await _storage.getBool(_migrationKey) ?? false;
        if (!migrated) {
          final oldJson = await _storage.getString(_storageKey);
          if (oldJson != null && oldJson.isNotEmpty && sqlEntries.isEmpty) {
            final decoded = jsonDecode(oldJson) as List<dynamic>;
            final oldEntries = decoded
                .map((value) => KasaEntry.fromJson(value as Map<String, dynamic>))
                .toList();
            await KasaDatabase.instance.replaceEntries(oldEntries);
            sqlEntries = await KasaDatabase.instance.getEntries();
          }
          await _storage.setBool(_migrationKey, true);
        }
      } catch (_) {
        if (mounted) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _notice('Eski kayıtların aktarımı tamamlanamadı; mevcut veriler korundu.');
            }
          });
        }
      }
      _entries = sqlEntries;
    }

    // Bütçeyi SQLite aktarımından bağımsız yükle.
    try {
      final savedBudget = await _storage.getDouble(_budgetKey);
      _monthlyBudget = savedBudget != null &&
              savedBudget.isFinite && savedBudget > 0
          ? savedBudget
          : 0;
    } catch (_) {
      if (mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _notice('Aylık bütçe ayarı yüklenemedi.');
        });
      }
    }
    if (mounted) {
      setState(() {
        _loading = false;
        _databaseReady = databaseReady;
      });
    }
  }

  // Hızlı değişikliklerde sırayı korur; kaydı tek SQLite transaction'ına yazar.
  Future<void> _save() {
    final snapshot = List<KasaEntry>.from(_entries);
    _writeQueue = _writeQueue.then((_) async {
      try {
        await KasaDatabase.instance.replaceEntries(snapshot);
      } catch (_) {
        if (mounted) _notice('SQLite kaydı başarısız. Tekrar deneyin.');
      }
    });
    return _writeQueue;
  }

  Future<void> _saveBudget(double value) {
    _writeQueue = _writeQueue.then((_) async {
      try {
        await _storage.setDouble(_budgetKey, value);
      } catch (_) {
        if (mounted) {
          _notice('Bütçe kaydedilemedi.');
        }
      }
    });
    return _writeQueue;
  }

  void _notice(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  double get _income => _entries
      .where((entry) => entry.income)
      .fold<double>(0, (sum, entry) => sum + entry.amount);

  double get _expense => _entries
      .where((entry) => !entry.income)
      .fold<double>(0, (sum, entry) => sum + entry.amount);

  List<KasaEntry> get _sortedEntries {
    final data = [..._entries];
    data.sort((a, b) => b.date.compareTo(a.date));
    return data;
  }

  // Form kendi durumunu yönetir ve yalnızca sonuçla kapanır.
  // Ana ekran, sayfadan geri dönüldükten sonra verileri günceller.
  Future<void> _editEntry([KasaEntry? existing]) async {
    // Modal yerine bağımsız bir sayfa kullanıyoruz: klavye/form kapanışında
    // eski sürümde görülen widget yaşam döngüsü hatası riskini azaltır.
    final result = await Navigator.of(context).push<KasaEntry>(
      MaterialPageRoute<KasaEntry>(
        builder: (_) => KasaEntryForm(existing: existing),
      ),
    );
    if (!mounted || result == null) {
      return;
    }
    setState(() {
      if (existing == null) {
        _entries.add(result);
      } else {
        final index = _entries.indexWhere((item) => item.id == existing.id);
        if (index == -1) {
          _entries.add(result);
        } else {
          _entries[index] = result;
        }
      }
    });
    await _save();
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(now.year + 2, 12, 31),
      initialDateRange: _dateRange ?? DateTimeRange(
        start: DateTime(now.year, now.month, 1),
        end: DateTime(now.year, now.month, now.day),
      ),
      helpText: 'İşlem tarih aralığı',
      saveText: 'Uygula',
    );
    if (!mounted || selected == null) {
      return;
    }
    setState(() => _dateRange = selected);
  }

  Future<void> _editBudget() async {
    String input = _monthlyBudget > 0 ? _monthlyBudget.toStringAsFixed(0) : '';
    final value = await showDialog<double>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Aylık Gider Hedefi'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Her ay için geçerli harcama üst sınırını belirleyin.'),
            const SizedBox(height: 14),
            TextFormField(
              initialValue: input,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Aylık bütçe (TL)',
                hintText: 'Örn. 10000',
              ),
              onChanged: (text) => input = text,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('İptal'),
          ),
          if (_monthlyBudget > 0)
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(0),
              child: const Text('Kaldır'),
            ),
          FilledButton(
            onPressed: () {
              final amount = parseMoneyInput(input);
              if (amount == null || amount <= 0) {
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  const SnackBar(content: Text('Pozitif bir bütçe tutarı girin.')),
                );
                return;
              }
              Navigator.of(dialogContext).pop(amount);
            },
            child: const Text('Kaydet'),
          ),
        ],
      ),
    );
    if (!mounted || value == null) {
      return;
    }
    setState(() => _monthlyBudget = value);
    await _saveBudget(value);
  }

  Widget _budgetCard(double expenseMonth) {
    final hasBudget = _monthlyBudget > 0;
    final exceeded = hasBudget && expenseMonth > _monthlyBudget;
    final progress = !hasBudget
        ? 0.0
        : (expenseMonth >= _monthlyBudget ? 1.0 : expenseMonth / _monthlyBudget);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _boxDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.track_changes_outlined, color: kTeal),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('Aylık Gider Bütçesi',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              ),
              TextButton(
                onPressed: _editBudget,
                child: Text(hasBudget ? 'Düzenle' : 'Belirle'),
              ),
            ],
          ),
          if (!hasBudget)
            const Text('Bütçe hedefini belirleyerek harcamalarını takip et.',
              style: TextStyle(fontSize: 12, color: Color(0xFF71818A)))
          else ...[
            const SizedBox(height: 9),
            _totalRow('Hedef', money(_monthlyBudget), kDarkTeal),
            const SizedBox(height: 9),
            _totalRow('Bu ay harcanan', money(expenseMonth), kRed),
            const SizedBox(height: 14),
            LinearProgressIndicator(
              value: progress,
              minHeight: 11,
              backgroundColor: const Color(0xFFEAF0EE),
              color: exceeded ? kRed : kTeal,
              borderRadius: BorderRadius.circular(9),
            ),
            const SizedBox(height: 7),
            Text(
              exceeded
                ? 'Bütçe ${money(expenseMonth - _monthlyBudget)} aşıldı'
                : '${money(_monthlyBudget - expenseMonth)} bütçe kaldı',
              style: TextStyle(fontWeight: FontWeight.w700,
                color: exceeded ? kRed : kDarkTeal, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _deleteEntry(KasaEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('İşlem silinsin mi?'),
        content: Text('"${entry.title}" kaydi silinecek.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Sil'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => _entries.removeWhere((item) => item.id == entry.id));
    await _save();
  }

  Future<void> _addDemoData() async {
    if (_entries.isNotEmpty) {
      return;
    }
    final now = DateTime.now();
    KasaEntry demo(String name, String category, double amount, bool income,
        int monthsBack, int day) {
      final month = DateTime(now.year, now.month - monthsBack, 1);
      return KasaEntry(
        id: '${DateTime.now().microsecondsSinceEpoch}_${name}_$monthsBack',
        title: name,
        category: category,
        amount: amount,
        income: income,
        date: DateTime(month.year, month.month, day),
      );
    }
    setState(() {
      _entries = [
        demo('Günlük ürün satışları', 'Ürün satışı', 8750, true, 0, 1),
        demo('Müşteri hizmet geliri', 'Hizmet geliri', 2400, true, 0, 1),
        demo('İş yeri kirası', 'Kira', 3200, false, 0, 1),
        demo('Malzeme alımı', 'Malzeme', 1650, false, 0, 1),
        demo('Elektrik faturası', 'Fatura', 780, false, 0, 1),
        demo('Geçen ay satışlar', 'Ürün satışı', 18200, true, 1, 12),
        demo('Geçen ay giderler', 'Malzeme', 6200, false, 1, 14),
        demo('Önceki ay satışlar', 'Ürün satışı', 15400, true, 2, 11),
        demo('Önceki ay giderler', 'Kira', 5400, false, 2, 13),
        demo('Üç ay önce satışlar', 'Hizmet geliri', 13200, true, 3, 10),
      ];
    });
    await _save();
    _notice('Sunum için örnek kayıtlar eklendi.');
  }

  @override
  Widget build(BuildContext context) {
    final titles = ['Genel Bakış', 'İşlemler', 'Analiz'];
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: kTeal,
                borderRadius: BorderRadius.circular(11),
              ),
              child: const Icon(Icons.account_balance_wallet_outlined,
                  color: Colors.white, size: 21),
            ),
            const SizedBox(width: 10),
            const Text('KasaFlow',
                style: TextStyle(fontWeight: FontWeight.w900)),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(titles[_page],
                  style: const TextStyle(
                      color: Color(0xFF71818A), fontSize: 12)),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : !_databaseReady
              ? const Center(child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Veritabanı açılamadı. Uygulamayı yeniden başlatıp tekrar deneyin.',
                      textAlign: TextAlign.center),
                ))
              : IndexedStack(
              index: _page,
              children: [_dashboard(), _transactions(), _analytics()],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _loading || !_databaseReady ? null : () => _editEntry(),
        backgroundColor: kTeal,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Yeni İşlem'),
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: Colors.white,
        selectedIndex: _page,
        indicatorColor: const Color(0xFFD3EEE6),
        onDestinationSelected: (value) => setState(() => _page = value),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'Özet',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'İşlemler',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart),
            label: 'Analiz',
          ),
        ],
      ),
    );
  }

  Widget _dashboard() {
    final currentMonth = DateTime.now();
    final thisMonth = _entries.where((entry) =>
        entry.date.year == currentMonth.year &&
        entry.date.month == currentMonth.month);
    final incomeMonth = thisMonth.where((entry) => entry.income)
        .fold<double>(0, (sum, entry) => sum + entry.amount);
    final expenseMonth = thisMonth.where((entry) => !entry.income)
        .fold<double>(0, (sum, entry) => sum + entry.amount);
    final currentMonthEntries = thisMonth.toList();
    final currentCategories = <String, double>{};
    for (final entry in currentMonthEntries.where((item) => !item.income)) {
      currentCategories[entry.category] =
        (currentCategories[entry.category] ?? 0) + entry.amount;
    }
    final topCategory = currentCategories.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 95),
      children: [
        const Text('İşletmenizin Finans Özeti',
            style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900)),
        const SizedBox(height: 3),
        Text('${monthLabel(DateTime.now())} • Tüm işlemler tek yerde',
            style: const TextStyle(color: Color(0xFF71818A))),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.all(23),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [kTeal, kDarkTeal],
            ),
            borderRadius: BorderRadius.circular(24),
            boxShadow: const [
              BoxShadow(color: Color(0x1C087F74), blurRadius: 18,
                  offset: Offset(0, 8)),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.account_balance_wallet_outlined,
                      color: Colors.white70, size: 19),
                  SizedBox(width: 8),
                  Text('Net Kasa Bakiyesi',
                      style: TextStyle(color: Colors.white70)),
                ],
              ),
              const SizedBox(height: 12),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(money(_income - _expense),
                    style: const TextStyle(color: Colors.white,
                        fontSize: 36, fontWeight: FontWeight.w900)),
              ),
              const SizedBox(height: 22),
              const Text('Toplam gelir - Toplam gider',
                  style: TextStyle(color: Colors.white70, fontSize: 12)),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: _metricCard('Toplam Gelir', money(_income),
              Icons.trending_up, kGreen)),
          const SizedBox(width: 12),
          Expanded(child: _metricCard('Toplam Gider', money(_expense),
              Icons.trending_down, kRed)),
        ]),
        const SizedBox(height: 22),
        _sectionHeader('Bu Ayın Durumu', '${currentMonthEntries.length} kayıt'),
        const SizedBox(height: 11),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: _boxDecoration(),
          child: Column(
            children: [
              _totalRow('Bu ayki gelir', money(incomeMonth), kGreen),
              const SizedBox(height: 12),
              _totalRow('Bu ayki gider', money(expenseMonth), kRed),
              const Divider(height: 28),
              _totalRow('Bu ayki net', money(incomeMonth - expenseMonth),
                  kDarkTeal, bold: true),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _budgetCard(expenseMonth),
        if (topCategory.isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(
            decoration: _boxDecoration(),
            padding: const EdgeInsets.all(17),
            child: Row(children: [
              const Icon(Icons.pie_chart_outline, color: kTeal),
              const SizedBox(width: 10),
              const Expanded(
                child: Text('Bu ay en çok harcanan kategori',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(topCategory.first.key,
                  style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(money(topCategory.first.value),
                  style: const TextStyle(color: kRed, fontSize: 12)),
              ]),
            ]),
          ),
        ],
        const SizedBox(height: 24),
        _sectionHeader('Son İşlemler', 'Son 4 kayıt'),
        const SizedBox(height: 9),
        if (_entries.isEmpty) _emptyDashboard(),
        ..._sortedEntries.take(4).map(_entryCard),
        if (_entries.length > 4)
          TextButton(
            onPressed: () => setState(() => _page = 1),
            child: const Text('Tüm işlemleri gör'),
          ),
      ],
    );
  }

  Widget _emptyDashboard() => Container(
    padding: const EdgeInsets.all(22),
    decoration: _boxDecoration(),
    child: Column(children: [
      const Icon(Icons.receipt_long_outlined, size: 37, color: kTeal),
      const SizedBox(height: 8),
      const Text('Henüz kayıt yok',
          style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      const Text('Yeni işlem ekleyin veya sunum için örnek verileri yükleyin.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Color(0xFF71818A))),
      const SizedBox(height: 10),
      TextButton.icon(
        onPressed: _addDemoData,
        icon: const Icon(Icons.auto_awesome_outlined),
        label: const Text('Örnek verileri yükle'),
      ),
    ]),
  );

  Widget _transactions() {
    final data = _sortedEntries.where((entry) {
      if (_filter == 'Gelir' && !entry.income) {
        return false;
      }
      if (_filter == 'Gider' && entry.income) {
        return false;
      }
      if (_search.isNotEmpty &&
          !'${entry.title} ${entry.category}'
              .toLowerCase().contains(_search.toLowerCase())) {
        return false;
      }
      if (_dateRange != null) {
        final day = DateTime(entry.date.year, entry.date.month, entry.date.day);
        if (day.isBefore(_dateRange!.start) || day.isAfter(_dateRange!.end)) {
          return false;
        }
      }
      return true;
    }).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 95),
      children: [
        const Text('İşlem Geçmişi',
            style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        TextField(
          onChanged: (value) => setState(() => _search = value),
          decoration: const InputDecoration(
            hintText: 'İşlem veya kategori ara',
            prefixIcon: Icon(Icons.search),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          children: ['Tümü', 'Gelir', 'Gider'].map((label) =>
            ChoiceChip(
              label: Text(label),
              selected: _filter == label,
              onSelected: (_) => setState(() => _filter = label),
            ),
          ).toList(),
        ),
        const SizedBox(height: 10),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 9,
          runSpacing: 6,
          children: [
            OutlinedButton.icon(
              onPressed: _pickDateRange,
              icon: const Icon(Icons.date_range_outlined, size: 18),
              label: const Text('Tarih aralığı seç'),
            ),
            if (_dateRange != null)
              InputChip(
                label: Text(
                  '${shortDate(_dateRange!.start)} - ${shortDate(_dateRange!.end)}',
                  style: const TextStyle(fontSize: 11),
                ),
                onDeleted: () => setState(() => _dateRange = null),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text('${data.length} işlem listeleniyor',
            style: const TextStyle(color: Color(0xFF71818A))),
        const SizedBox(height: 10),
        if (data.isEmpty)
          Container(
            padding: const EdgeInsets.all(30),
            decoration: _boxDecoration(),
            child: const Center(child: Text('Gösterilecek işlem yok.')),
          ),
        ...data.map(_entryCard),
      ],
    );
  }

  Widget _analytics() {
    final now = DateTime.now();
    final monthly = List.generate(6, (index) {
      final month = DateTime(now.year, now.month - (5 - index), 1);
      final entries = _entries.where((entry) =>
          entry.date.year == month.year && entry.date.month == month.month);
      final income = entries.where((entry) => entry.income)
          .fold<double>(0, (sum, entry) => sum + entry.amount);
      final expense = entries.where((entry) => !entry.income)
          .fold<double>(0, (sum, entry) => sum + entry.amount);
      return (month: month, income: income, expense: expense);
    });
    final maxAmount = monthly.fold<double>(1.0, (current, value) {
      final candidate = value.income > value.expense
          ? value.income : value.expense;
      return candidate > current ? candidate : current;
    });

    final sixMonthIncome = monthly.fold<double>(
      0, (total, item) => total + item.income,
    );
    final sixMonthExpense = monthly.fold<double>(
      0, (total, item) => total + item.expense,
    );
    final firstMonth = DateTime(now.year, now.month - 5, 1);
    final nextMonth = DateTime(now.year, now.month + 1, 1);
    final categories = <String, double>{};
    for (final item in _entries.where((entry) =>
        !entry.income &&
        !entry.date.isBefore(firstMonth) &&
        entry.date.isBefore(nextMonth))) {
      categories[item.category] = (categories[item.category] ?? 0) + item.amount;
    }
    final sortedCategories = categories.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 95),
      children: [
        const Text('Finansal Analiz',
            style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900)),
        const SizedBox(height: 3),
        const Text('Son 6 ayın performansı',
            style: TextStyle(color: Color(0xFF71818A))),
        const SizedBox(height: 18),
        Row(children: [
          Expanded(child: _metricCard('6 Aylık Gelir', money(sixMonthIncome),
              Icons.south_west, kGreen)),
          const SizedBox(width: 12),
          Expanded(child: _metricCard('6 Aylık Gider', money(sixMonthExpense),
              Icons.north_east, kRed)),
        ]),
        const SizedBox(height: 20),
        Container(
          decoration: _boxDecoration(),
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Aylık Gelir / Gider Grafiği',
                  style: TextStyle(fontSize: 17,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              const Row(children: [
                Icon(Icons.circle, color: kGreen, size: 11),
                SizedBox(width: 5), Text('Gelir'), SizedBox(width: 14),
                Icon(Icons.circle, color: kRed, size: 11),
                SizedBox(width: 5), Text('Gider'),
              ]),
              const SizedBox(height: 17),
              ...monthly.map((item) => Padding(
                padding: const EdgeInsets.only(bottom: 15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            '${kMonths[item.month.month - 1]} ${item.month.year}',
                            style: const TextStyle(fontWeight: FontWeight.w600,
                                fontSize: 12),
                          ),
                        ),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text('${money(item.income)} / ${money(item.expense)}',
                              style: const TextStyle(fontSize: 10,
                                  color: Color(0xFF71818A))),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: item.income / maxAmount,
                      minHeight: 9,
                      backgroundColor: const Color(0xFFE9F0EE),
                      color: kGreen,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(
                      value: item.expense / maxAmount,
                      minHeight: 9,
                      backgroundColor: const Color(0xFFF5EBEA),
                      color: kRed,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ],
                ),
              )),
            ],
          ),
        ),
        const SizedBox(height: 18),
        if (sortedCategories.isNotEmpty) ...[
          Container(
            decoration: _boxDecoration(),
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                const CircleAvatar(
                  backgroundColor: Color(0xFFE1F6ED),
                  child: Icon(Icons.workspace_premium_outlined, color: kTeal),
                ),
                const SizedBox(width: 12),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('6 Ayın En Yüksek Gider Kategorisi',
                      style: TextStyle(color: Color(0xFF71818A), fontSize: 12)),
                    const SizedBox(height: 4),
                    Text(sortedCategories.first.key,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                    Text(money(sortedCategories.first.value),
                      style: const TextStyle(color: kRed, fontWeight: FontWeight.w700)),
                  ],
                )),
              ],
            ),
          ),
          const SizedBox(height: 18),
        ],
        Container(
          decoration: _boxDecoration(),
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Gider Dağılımı (Son 6 Ay)',
                  style: TextStyle(fontSize: 17,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 14),
              if (sortedCategories.isEmpty)
                const Text('Henüz gider kaydı bulunmuyor.'),
              ...sortedCategories.map((entry) => Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(
                  children: [
                    _totalRow(entry.key, money(entry.value), kDarkTeal),
                    const SizedBox(height: 7),
                    LinearProgressIndicator(
                      value: sixMonthExpense > 0 ? entry.value / sixMonthExpense : 0,
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(6),
                      color: kTeal,
                      backgroundColor: const Color(0xFFE9F0EE),
                    ),
                  ],
                ),
              )),
            ],
          ),
        ),
      ],
    );
  }

  BoxDecoration _boxDecoration() => BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(18),
    border: Border.all(color: const Color(0xFFE7ECEF)),
  );

  Widget _sectionHeader(String title, String subtitle) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Text(title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      Text(subtitle,
          style: const TextStyle(fontSize: 11, color: Color(0xFF71818A))),
    ],
  );

  Widget _metricCard(String title, String value, IconData icon, Color color) =>
      Container(
        padding: const EdgeInsets.all(16),
        decoration: _boxDecoration(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: color.withAlpha(20),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, color: color, size: 19),
            ),
            const SizedBox(height: 10),
            Text(title,
                style: const TextStyle(color: Color(0xFF71818A), fontSize: 12)),
            const SizedBox(height: 4),
            FittedBox(
              alignment: Alignment.centerLeft,
              fit: BoxFit.scaleDown,
              child: Text(value,
                  style: const TextStyle(
                      fontWeight: FontWeight.w900, fontSize: 19)),
            ),
          ],
        ),
      );

  Widget _totalRow(String title, String value, Color color,
      {bool bold = false}) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Expanded(child: Text(title,
          style: TextStyle(fontSize: 13,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w500))),
      const SizedBox(width: 8),
      Flexible(child: FittedBox(
        alignment: Alignment.centerRight,
        fit: BoxFit.scaleDown,
        child: Text(value,
          style: TextStyle(color: color,
              fontSize: 13, fontWeight: FontWeight.w800)),
      )),
    ],
  );

  Widget _entryCard(KasaEntry entry) => Container(
    margin: const EdgeInsets.only(bottom: 9),
    decoration: _boxDecoration(),
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 3),
      leading: CircleAvatar(
        backgroundColor: entry.income
            ? const Color(0xFFE1F6ED) : const Color(0xFFFCEBE8),
        child: Icon(entry.income ? Icons.south_west : Icons.north_east,
            color: entry.income ? kGreen : kRed),
      ),
      title: Text(entry.title,
          maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${entry.category} • ${shortDate(entry.date)}',
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11)),
          const SizedBox(height: 4),
          Text('${entry.income ? '+' : '-'}${money(entry.amount)}',
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: entry.income ? kGreen : kRed,
              fontWeight: FontWeight.w800,
              fontSize: 12,
            )),
        ],
      ),
      trailing: PopupMenuButton<String>(
        tooltip: 'İşlem seçenekleri',
        icon: const Icon(Icons.more_vert, size: 20),
        onSelected: (choice) {
          if (choice == 'edit') {
            _editEntry(entry);
          } else if (choice == 'delete') {
            _deleteEntry(entry);
          }
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'edit', child: Text('Düzenle')),
          PopupMenuItem(value: 'delete', child: Text('Sil')),
        ],
      ),
    ),
  );
}


// Düzenleme ekranından ana sayfaya KasaEntry sonucu döner.
// Form controller'larının yaşam döngüsü yalnızca bu widget'a aittir.
class KasaEntryForm extends StatefulWidget {
  final KasaEntry? existing;

  const KasaEntryForm({super.key, this.existing});

  @override
  State<KasaEntryForm> createState() => _KasaEntryFormState();
}

class _KasaEntryFormState extends State<KasaEntryForm> {
  late final TextEditingController _titleController;
  late final TextEditingController _amountController;
  late bool _income;
  late String _category;
  late DateTime _date;
  String? _error;
  bool _scanningReceipt = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _titleController = TextEditingController(text: existing?.title ?? '');
    _amountController = TextEditingController(
      text: existing == null ? '' : existing.amount.toStringAsFixed(2),
    );
    _income = existing?.income ?? true;
    _category = existing?.category ?? kIncomeCategories.first;
    _date = existing?.date ?? DateTime.now();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _chooseDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime(DateTime.now().year + 2, 12, 31),
    );
    if (!mounted || selected == null) {
      return;
    }
    setState(() => _date = selected);
  }

  // Yalnızca gider formunda gösterilir; kamera veya galeri seçilebilir.
  Future<void> _scanReceipt() async {
    if (_scanningReceipt) return;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Kamerayla fiş çek'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Galeriden fiş seç'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (!mounted || source == null) return;

    setState(() {
      _scanningReceipt = true;
      _error = null;
    });
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 1800,
      );
      if (!mounted || picked == null) return;
      final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      RecognizedText result;
      try {
        result = await recognizer.processImage(InputImage.fromFilePath(picked.path));
      } finally {
        await recognizer.close();
      }
      if (!mounted) return;

      final total = receiptTotalFromText(result.text);
      if (total == null) {
        setState(() => _error =
            'Fişte TOPLAM tutarı bulunamadı. Gideri elle girebilirsiniz.');
        return;
      }

      setState(() {
        // Kullanıcının seçtiği gider kategorisini değiştirme.
        _amountController.text = total.toStringAsFixed(2).replaceAll('.', ',');
        if (_titleController.text.trim().isEmpty) {
          _titleController.text = 'Fişten gider';
        }
        _error = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Fiş tutarı dolduruldu. Kaydetmeden önce kontrol edin.'),
      ));
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Fiş okunamadı. Galeriden deneyin veya tutarı elle girin.');
      }
    } finally {
      if (mounted) setState(() => _scanningReceipt = false);
    }
  }

  void _submit() {
    final title = _titleController.text.trim();
    final amount = parseMoneyInput(_amountController.text);
    if (title.isEmpty || amount == null || amount <= 0) {
      setState(() => _error = 'Açıklama ve pozitif bir tutar girin.');
      return;
    }
    final entry = KasaEntry(
      id: widget.existing?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      title: title,
      category: _category,
      amount: amount,
      income: _income,
      date: _date,
    );
    Navigator.of(context).pop(entry);
  }

  @override
  Widget build(BuildContext context) {
    final categories = _income ? kIncomeCategories : kExpenseCategories;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? 'Yeni İşlem' : 'İşlemi Düzenle'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            const Text('İşlem Bilgileri',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            const Text('Gelir veya gider kaydınızı oluşturun.',
              style: TextStyle(color: Color(0xFF71818A))),
            const SizedBox(height: 22),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment<bool>(value: true, label: Text('Gelir'),
                  icon: Icon(Icons.south_west)),
                ButtonSegment<bool>(value: false, label: Text('Gider'),
                  icon: Icon(Icons.north_east)),
              ],
              selected: {_income},
              onSelectionChanged: _scanningReceipt ? null : (values) => setState(() {
                _income = values.first;
                _category = _income ? kIncomeCategories.first : kExpenseCategories.first;
                _error = null;
              }),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: _titleController,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'İşlem açıklaması',
                hintText: 'Örn. Günlük ürün satışı',
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _amountController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Tutar (TL)',
                hintText: 'Örn. 1250,50',
                prefixIcon: Icon(Icons.payments_outlined),
              ),
            ),
            if (!_income) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _scanningReceipt ? null : _scanReceipt,
                icon: _scanningReceipt
                    ? const SizedBox(width: 18, height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.document_scanner_outlined),
                label: Text(_scanningReceipt ? 'Fiş okunuyor...' : 'Fiş Tara'),
              ),
              const SizedBox(height: 4),
              const Text('Fişin toplam tutarı otomatik doldurulur. Kontrol edin.',
                style: TextStyle(fontSize: 11, color: Color(0xFF71818A))),
            ],
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              key: ValueKey('category_$_income'),
              initialValue: _category,
              items: categories.map((item) => DropdownMenuItem<String>(
                value: item, child: Text(item),
              )).toList(),
              onChanged: (value) {
                if (value != null) {
                  setState(() => _category = value);
                }
              },
              decoration: const InputDecoration(labelText: 'Kategori'),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: _chooseDate,
              icon: const Icon(Icons.date_range_outlined),
              label: Text('Tarih: ${shortDate(_date)}'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(color: kRed)),
            ],
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _scanningReceipt ? null : _submit,
              style: FilledButton.styleFrom(
                backgroundColor: kTeal,
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('Kaydet'),
            ),
          ],
        ),
      ),
    );
  }
}
