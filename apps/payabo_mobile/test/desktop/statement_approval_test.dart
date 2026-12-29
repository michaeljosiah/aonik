import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

import '../../tool/review_statement.dart';

void main() {
  final day = DateTime.utc(2026, 5, 10);
  final credit =
      StatementEntry(day, 'Example receipt', 'Uncategorised', 5600, false);
  final debit =
      StatementEntry(day, 'Sample purchase', 'Uncategorised', -1000, false);
  BankStatement example(List<StatementEntry> rows) =>
      BankStatement('Barclays', 'Barclays PDF', rows,
          accountKey: 'synthetic',
          suffix: '1111',
          period: StatementPeriod(day, day, 0, Spending(rows).net));
  test(
      'Multiple months reuse an exact learned transfer and reconcile in reverse order',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('payabo-statement-approval-');
    addTearDown(() => dir.delete(recursive: true));
    final db = Vault.openAt(dir);
    addTearDown(db.close);
    final later = day.add(const Duration(days: 1));
    final statement = BankStatement(
        'Barclays',
        'Barclays PDF',
        [
          StatementEntry(later, credit.merchant, 'Uncategorised', 5600, false),
          StatementEntry(later, 'Example debit', 'Uncategorised', -5200, false)
        ],
        accountKey: 'synthetic',
        suffix: '1111',
        period: StatementPeriod(later, later, 4600, 5000));
    final inputs = [
      statement,
      example([credit, debit])
    ];
    StatementImportPlan prepare() => StatementImportPlan.batch(db.load(),
        db.revision, inputs, {(later, 5600), (later, -5200), (day, 5600)});
    final plan = prepare();
    prepare().commit(db, plan.digest);
    final saved = db.load();
    expect(saved.batches, hasLength(2));
    expect(saved.accounts, hasLength(1));
    final totals = Spending(saved.entries(null));
    expect(totals.transfers, 3);
    expect(totals.outgoing, 1000);
    expect(totals.incoming, 0);
    expect(prepare, throwsFormatException);
  }, skip: !Platform.isWindows);
  test('Review does not guess which credit to mark', () {
    for (final rows in [
      [debit],
      [credit, credit]
    ]) {
      expect(
          () => StatementImportPlan.batch(
              Workspace(), 0, [example(rows)], {(day, 5600)}),
          throwsFormatException);
    }
  });
  test(
      'Only the approved credit is marked, without expanding grants or reimporting',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('payabo-statement-approval-');
    addTearDown(() => dir.delete(recursive: true));
    final db = Vault.openAt(dir);
    addTearDown(db.close);
    final w = db.load();
    final other = w.addAccount('Other');
    w.addManual(other, debit);
    db.save(w);
    final input = example([credit, debit]);
    StatementImportPlan prepare() => StatementImportPlan.batch(
        db.load(), db.revision, [input], {(day, 5600)});
    final plan = prepare();
    expect(() => plan.commit(db, 'wrong'), throwsFormatException);
    expect(db.load().accounts, hasLength(1));
    prepare().commit(db, plan.digest);
    final saved = db.load();
    expect(saved.accounts, hasLength(2));
    expect(saved.entries(other).single.transfer, isFalse);
    final rows = saved.entries(saved.accounts.keys.last);
    expect(Spending(rows).incoming, 0);
    expect(Spending(rows).transfers, 1);
    expect(Spending(rows).outgoing, 1000);
    expect(db.grants, isEmpty);
    expect(prepare, throwsFormatException);
    expect(() => plan.commit(db, plan.digest), throwsFormatException);
  }, skip: !Platform.isWindows);
}
