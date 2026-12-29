import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/statement_pdf.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  List<dynamic> example({String paid = '10.00', String due = '3.00'}) {
    final lines = <dynamic>[];
    void line(int y, Map<int, String> words) {
      for (final e in words.entries) {
        lines.add([e.key, e.key + 10, y, e.value]);
      }
    }

    line(10, {10: 'Barclays', 40: 'Bank'});
    line(25, {10: 'Statement date', 90: '31 Jan 2026'});
    line(40, {10: 'Last statement', 90: '30 Dec 2025'});
    line(55, {430: 'Sort Code', 490: '00-00-00'});
    line(70, {430: 'Account no.', 490: '00000001'});
    line(85, {430: 'At', 450: 'a glance'});
    line(100, {430: 'Start balance', 490: '-£20.00'});
    line(115, {430: 'Money in', 490: '£$paid'});
    line(130, {430: 'Money out', 490: '£$due'});
    line(145, {430: 'End balance', 490: '-£13.00'});
    line(160, {10: 'Your transactions'});
    line(175, {
      10: 'Date',
      75: 'Description',
      255: 'Money',
      285: 'out',
      315: 'Money',
      345: 'in',
      390: 'Balance',
      440: 'Notes'
    });
    line(190, {10: '31 Dec', 75: 'Start balance', 390: '-20.00'});
    line(205, {
      10: '31 Dec',
      75: 'Example debit',
      280: '1.00',
      435: 'Additional note'
    });
    line(220, {75: 'Example card', 280: '2.00', 390: '-23.00'});
    line(235, {10: '07 Jan', 75: 'Incoming', 335: '10.00', 390: '-13.00'});
    line(250, {10: '31 Jan', 75: 'End balance', 390: '-13.00'});
    return [
      lines,
      [
        [10, 50, 5, 'Charges coming up'],
        [10, 50, 20, '£9.50'],
        [10, 50, 35, '2020']
      ]
    ];
  }

  test('Barclays summary, year boundary, same-day rows and notices', () {
    final data = parsePdfPages(example());
    expect(data.rows, hasLength(3));
    expect(data.rows.last.day, DateTime.utc(2025, 12, 31));
    expect(data.rows.first.day, DateTime.utc(2026, 1, 7));
    expect(data.period!.closing, -1300);
    expect(data.suffix, '0001');
    expect(data.rows.every((e) => !e.merchant.contains('note')), isTrue);
    final csv = StatementCsv.parse(
            'Date,Account,Amount,Subcategory,Memo\n07/01/2026,00-00-00 00000001,10.00,Transfer,Incoming')
        .read();
    expect(data.accountKey, csv.accountKey);
    expect(() => parsePdfPages(example(paid: '12.00', due: '5.00')),
        throwsFormatException);
    expect(() => parsePdfPages([...example(), ...example()]),
        throwsFormatException);
  });

  test(
      'Continued tables retain balances, skip footers and preserve wrapped merchants',
      () {
    final sample = example();
    final words = sample.first as List<dynamic>;
    final first = words.where((w) => (w[2] as int) <= 220).toList();
    first.singleWhere((w) => w[3] == 'Example card')[3] =
        'Card Payment to Paypal';
    first.addAll([
      [75, 145, 230, '*Example On 30 Dec'],
      [375, 410, 251, 'Continued'],
      [300, 345, 290, '1234567']
    ]);
    final next =
        words.where((w) => w[2] == 175 || (w[2] as int) > 220).toList();
    final result = parsePdfPages([first, next, sample.last]);
    expect(result.rows, hasLength(3));
    expect(result.rows.singleWhere((e) => e.pence == -200).merchant,
        'Card Payment to Paypal *Example');
    expect(() => parsePdfPages([first, sample.last]), throwsFormatException);
  });

  test('Adjacent balances, gaps and overlap are checked in either import order',
      () {
    final w = Workspace();
    final id = w.addAccount('Example');
    final input = parsePdfPages(example());
    w.applyStatement(w.preview(id, input.rows), input);
    final saved = w.copy();
    BankStatement month(int month, int opening, int closing) =>
        BankStatement('Barclays', 'Barclays PDF', input.rows,
            accountKey: input.accountKey,
            period: StatementPeriod(DateTime.utc(2026, month, 1),
                DateTime.utc(2026, month + 1, 0), opening, closing));
    expect(
        saved.statementContinuity(id, month(2, -1300, 0)), contains('agree'));
    expect(() => saved.statementContinuity(id, month(2, -1400, 0)),
        throwsFormatException);
    expect(saved.statementContinuity(id, month(3, -1550, 0)), contains('gap'));
    expect(() => saved.statementContinuity(id, input), throwsFormatException);
    BankStatement earlier(int closing) => BankStatement(
        'Barclays', 'Barclays PDF', input.rows,
        accountKey: input.accountKey,
        period: StatementPeriod(
            DateTime.utc(2025, 12, 1), DateTime.utc(2025, 12, 30), 0, closing));
    expect(saved.statementContinuity(id, earlier(-2000)), contains('agree'));
    expect(() => saved.statementContinuity(id, earlier(-1999)),
        throwsFormatException);
  });
}
