import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/spending_view.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/windows_statement_store.dart';

const _header = 'Date,Counter Party,Amount (GBP),Type,Spending Category';
const _csv = '$_header\n'
    '28/02/2026,"Bread, Ltd",-0.01,Card,Food\n'
    '28/02/2026,"Bread, Ltd",-0.01,Card,Food\n'
    '2026-03-01,Company,"1,000.30",Payment,Income\n'
    '2026-03-02,Space,-500.00,INTERNAL_TRANSFER,Savings\n'
    '2026-03-03,Company,12.3,Refund,Food\n';

void main() {
  test(
      'Handles BOM, quotes, repeated purchases, dates, refunds and Spaces in exact pence',
      () {
    final entries = parseStarlingCsv('\uFEFF${_csv.replaceAll('\n', '\r\n')}');
    expect(entries.length, 5);
    expect(entries.first.day, DateTime.utc(2026, 3, 3));
    expect(entries.last.merchant, 'Bread, Ltd');
    final totals = Spending(entries);
    expect(totals.incoming, 101260);
    expect(totals.outgoing, 2);
    expect(totals.transfers, 1);
    expect(totals.categories, {'Food': 2});
    expect(pounds(totals.net), '£1,012.58');
    expect(pounds(-1), '−£0.01');
  });

  test('Rejects bad files and rows without disclosing merchant names', () {
    for (final csv in [
      '',
      '$_header\n',
      _csv.replaceAll('GBP', 'EUR'),
      _csv.replaceFirst('28/02', '29/02'),
      _csv.replaceFirst('12.3', '12.345'),
      _csv.replaceFirst('12.3', '12,3'),
      _csv.replaceFirst('12.3', 'NaN'),
      _csv.replaceFirst('12.3', '"1,23"'),
      _csv.replaceFirst('Company', '"Company')
    ]) {
      expect(
          () => parseStarlingCsv(csv),
          throwsA(isA<FormatException>().having(
              (e) => e.message, 'safe error', isNot(contains('Company')))));
    }
  });

  test('Example reconciles cash flow separately from the savings transfer',
      () async {
    final data = parseStarlingCsv(
        await File('docs/desktop/starling-example.csv').readAsString());
    expect(Spending(data).net, 257005);
    expect(Spending(data.where((e) => e.month == '2026-12')).outgoing, 117153);
  });

  test(
      'DPAPI protects, reopens, replaces, rejects corruption and removes a statement',
      () async {
    final directory = await Directory.systemTemp.createTemp('payabo-test-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/statement');
    final store = WindowsStatementStore(file);
    expect(await store.read(), isEmpty);
    final entries = parseStarlingCsv(_csv);
    await store.save(entries);
    final bytes = await file.readAsBytes();
    expect(latin1.decode(bytes), isNot(contains('Bread')));
    final reopened = await WindowsStatementStore(file).read();
    expect(jsonEncode(reopened), jsonEncode(entries));
    await store.save(entries.take(1).toList());
    expect(await store.read(), hasLength(1));
    bytes[bytes.length - 1] ^= 1;
    await file.writeAsBytes(bytes);
    await expectLater(store.read(), throwsA(isA<FileSystemException>()));
    expect(await file.readAsBytes(), bytes);
    await store.clear();
    expect(await file.exists(), isFalse);
  }, skip: !Platform.isWindows);
}
