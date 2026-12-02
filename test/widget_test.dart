import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kasaflow/main.dart';

void main() {
  group('Para biçimlendirme', () {
    test('TL gösterimi ve negatif değerler', () {
      expect(money(3500), '₺3.500,00');
      expect(money(-1250.5), '-₺1.250,50');
      expect(money(0), '₺0,00');
    });

    test('Türkçe ve noktalı ondalık biçimleri', () {
      expect(parseMoneyInput('1.250,50'), 1250.5);
      expect(parseMoneyInput('1250.50'), 1250.5);
      expect(parseMoneyInput('1250,50'), 1250.5);
      expect(parseMoneyInput('1.250'), 1250);
      expect(parseMoneyInput('5000'), 5000);
    });

    test('Geçersiz ve tehlikeli parasal girişler reddedilir', () {
      expect(parseMoneyInput('-50'), isNull);
      expect(parseMoneyInput('0'), isNull);
      expect(parseMoneyInput('abc'), isNull);
      expect(parseMoneyInput('1,234.56'), isNull);
      expect(parseMoneyInput('12.3.4'), isNull);
      expect(parseMoneyInput('12,345'), isNull);
      expect(parseMoneyInput('100000000000000'), isNull);
    });
  });

  test('Fiş TOPLAM tutarı doğru okunur', () {
    expect(receiptTotalFromText('MARKET\nARA TOPLAM 200,00\nKDV 20,00\nGENEL TOPLAM 220,00 TL'), 220);
    expect(receiptTotalFromText('TARİH: 01.12.2026\nTOPLAM\n1.250,75 TL'), 1250.75);
    expect(receiptTotalFromText('MARKET\nKDV 12,50\nÜRÜNLER'), isNull);
    // KDV ve fiş numarasını yanlışlıkla toplam olarak kabul etmemeli.
    expect(receiptTotalFromText('TOPLAM\nKDV 20,00 TL\nFİŞ NO 9923'), isNull);
    expect(receiptTotalFromText('GENEL TOPLAM\nFİŞ NO 123456'), isNull);
    expect(receiptTotalFromText('TOPLAM 3 KALEM 450,75 TL'), 450.75);
    expect(receiptTotalFromText('ÖDENECEK 220,00 TL\nGENEL TOPLAM 200,00 TL'), 220);
    expect(receiptTotalFromText('TOPLAM\nTL 1.250,50'), 1250.5);
    expect(receiptTotalFromText('GENEL TOPLAM (KDV DAHİL) 250,00 TL'), 250);
  });

  test('İşlem kaydı JSON ile geri yüklenebilir', () {
    final entry = KasaEntry(
      id: 's1',
      title: 'Ürün satışı',
      category: 'Ürün satışı',
      amount: 5000,
      income: true,
      date: DateTime(2026, 12, 1),
    );
    final restored = KasaEntry.fromJson(entry.toJson());
    expect(restored.id, 's1');
    expect(restored.title, 'Ürün satışı');
    expect(restored.amount, 5000);
    expect(restored.income, isTrue);
    expect(restored.date, DateTime(2026, 12, 1));
  });

  testWidgets('Yeni işlem ekranı gelir ve gider arasında geçiş yapar',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: KasaEntryForm()),
    );
    expect(find.text('Yeni İşlem'), findsOneWidget);
    expect(find.text('Gelir'), findsOneWidget);
    expect(find.text('Gider'), findsOneWidget);
    await tester.tap(find.text('Gider'));
    await tester.pumpAndSettle();
    expect(find.text('Kira'), findsOneWidget);
  });

  testWidgets('Fiş tara yalnızca gider ekranında görünür', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: KasaEntryForm()));
    expect(find.text('Fiş Tara'), findsNothing);
    await tester.tap(find.text('Gider'));
    await tester.pumpAndSettle();
    expect(find.text('Fiş Tara'), findsOneWidget);
  });
}
