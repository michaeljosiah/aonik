import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/statement_pdf.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

const bank = 'Number,Date,Account,Amount,Subcategory,Memo\r\n'
    '0,07/07/2026,12-34-56 01234567,11.98,Transfer,"Bank, transfer"\r\n'
    '1,09/07/2026,12-34-56 01234567,-1.28,Card Payment,Corner Shop\r\n'
    '2,28/07/2026,12-34-56 01234567,150.00,Transfer,Bank transfer\r\n';

void main() {
  test(
      'Barclays detects an account, preserves pence and leaves candidate transfers for review',
      () {
    final file = StatementCsv.bytes(utf8.encode('\uFEFF$bank')).read();
    expect(file.source, 'Barclays CSV');
    expect(file.suffix, '4567');
    expect(file.accountKey, hasLength(64));
    expect(file.rows.last.merchant, 'Bank, transfer');
    expect(file.rows.any((e) => e.transfer), isFalse);
    expect(Spending(file.rows).net, 16070);
    expect(jsonEncode(file.rows), isNot(contains('01234567')));
    final w = Workspace();
    final id = w.addAccount('Current');
    w.apply(w.preview(id, file.rows), source: file.source);
    expect(w.preview(id, file.rows.reversed.toList()).repeat, isTrue);
    expect(w.postings.values.first.source, 'Barclays CSV');
    expect(
        StatementCsv.bytes(latin1.encode(bank.replaceFirst('11.98', '£11.98')))
            .read()
            .rows
            .last
            .pence,
        1198);
  });
  test('Invalid statements never partially import', () {
    for (final raw in [
      bank.replaceFirst('01234567', '11111111'),
      bank.replaceFirst('11.98', '11.989'),
      bank.replaceFirst('07/07', '31/02'),
      bank.replaceFirst('Memo', 'Account'),
      bank.replaceFirst('Card Payment', 'A,B'),
      'date,merchant,amount,currency\n01/01/2026,Shop,20,USD',
      'date,merchant,amount (eur)\n01/01/2026,Shop,20'
    ]) {
      expect(
          () => StatementCsv.parse(raw)
              .read(const StatementColumns(0, 1, amount: 2)),
          throwsFormatException);
    }
  });
  test('Column mapping handles split, signed, quoted and delimited exports',
      () {
    final file = StatementCsv.parse(
        'posted;description;out;in;label\n01/01/2026;Rent;120;;Home\n02/01/2026;Cash;;1,012.38;Pay');
    final rows = file
        .read(const StatementColumns(0, 1, debit: 2, credit: 3, category: 4))
        .rows;
    expect(rows.first.pence, 101238);
    expect(rows.last.pence, -12000);
    expect(rows.last.category, 'Home');
    expect(() => file.read(const StatementColumns(0, 1, debit: 2, credit: 2)),
        throwsFormatException);
    expect(
        () => StatementCsv.parse('date,a,b,c\n01/01/2026,Name,10,20')
            .read(const StatementColumns(0, 1, debit: 2, credit: 3)),
        throwsFormatException);
    final tab =
        StatementCsv.parse('Date\tDetails\tAmount\n2026-01-01\tWater\t-15.22');
    expect(tab.read(const StatementColumns(0, 1, amount: 2)).rows.single.pence,
        -1522);
  });

  List<dynamic> page({String value = '111.98'}) => [
        [
          [10, 70, 10, 'GBP'],
          [10, 42, 30, 'Date'],
          [110, 155, 30, 'Description'],
          [300, 335, 30, 'Debit'],
          [375, 410, 30, 'Credit'],
          [452, 500, 30, 'Balance'],
          [110, 140, 50, 'Opening'],
          [145, 185, 50, 'balance'],
          [460, 500, 50, '100.00'],
          [10, 70, 70, '07/07/2026'],
          [110, 200, 70, 'Payment'],
          [380, 410, 70, '11.98'],
          [460, 500, 70, value],
          [10, 70, 90, '09/07/2026'],
          [110, 200, 90, 'Store'],
          [310, 335, 90, '1.28'],
          [460, 500, 90, '110.70']
        ]
      ];
  test(
      'PDF recognises GBP columns, checks balances, and rejects ambiguous pages',
      () {
    final result = parsePdfPages(page());
    expect(result.rows.map((e) => e.pence), [-128, 1198]);
    expect(() => parsePdfPages(page(value: '110.98')), throwsFormatException);
    expect(() => parsePdfPages([<dynamic>[]]), throwsFormatException);
    expect(
        () => parsePdfPages([...page(), <dynamic>[]]), throwsFormatException);
    expect(
        () => parsePdfPages([
              [
                [0, 20, 20, 'Statement']
              ]
            ]),
        throwsFormatException);
  });
  test('Local PDF reader verifies complete multi-page documents', () async {
    final reader = File('build/statement_pdf/PayaboPdf.exe').absolute.path;
    Future<BankStatement> read(String name) =>
        readStatementPdf(File('test/desktop/fixtures/pdf/$name.pdf'),
            reader: reader);
    for (final kind in ['statement', 'signed']) {
      final result = await read(kind);
      expect(result.bank, 'Barclays');
      expect(result.rows.map((e) => e.pence), [15000, -128, 1198]);
      expect(Spending(result.rows).net, 16070);
    }
    for (final kind in ['bad', 'scan', 'mixed']) {
      await expectLater(read(kind), throwsFormatException);
    }
  },
      skip: !Platform.isWindows ||
          !File('build/statement_pdf/PayaboPdf.exe').existsSync());
}
