import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/bank_feeds.dart';
import 'package:payabo_mobile/desktop/insights.dart';
import 'package:payabo_mobile/desktop/planning.dart';
import 'package:payabo_mobile/desktop/portfolio.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  late Workspace w;
  late String bank, loan;
  final start = DateTime.utc(2027);
  final prior = DateTime.utc(2026, 12);
  final at = DateTime.utc(2027, 5);
  FeedRow row(String ref, int amount,
          {String merchant = 'Carrier',
          String status = 'settled',
          int month = 1,
          bool transfer = false}) =>
      FeedRow(
          ref,
          StatementEntry(DateTime.utc(2027, month, 4), merchant, 'Bills',
              -amount, transfer),
          status);
  void sync(List<FeedRow> rows, {bool space = false}) {
    final feed = BankFeed('Starling Direct', 'fake', 'Personal', rows, at);
    w = (space
            ? reviewSpaceFeed(w, bank, feed, allPayments: true)
            : reviewFeed(w, bank, feed, prior))
        .next
        .copy();
  }

  int? outstanding() =>
      Portfolio(Insights(w, {bank, loan}, at)).estimatedOutstanding(loan);
  setUp(() {
    w = Workspace();
    bank = w.addAccount('Personal');
    loan = w.addAccount('Device');
    w.configure(loan, AccountProfile(AccountType.loan, funding: bank));
    w.recordValue(loan, prior, 99700);
    MobileRule(bank, 'Carrier', loan, 4749, 2850, start).save(w);
    sync([]);
  });
  test(
      'Bills Space applies variable prices, ignores small payments and duplicate syncs',
      () {
    final payments = [
      row('one', 12702, merchant: ' carrier '),
      row('two', 1706),
      row('three', 9298, month: 2)
    ];
    sync(payments, space: true);
    sync(payments, space: true);
    expect(w.toJson()['version'], 9);
    expect(w.repayments, hasLength(2));
    expect(w.repayments.values.first.automatic, isTrue);
    expect(w.repayments.values.first.parts,
        {'Bills › Mobile airtime': 2850, 'Bills › Mobile extras': 5103});
    expect(w.repayments.values.last.parts['Bills › Mobile extras'], 1699);
    expect(outstanding(), 90202);
    final all = w.entries(bank);
    expect(all.length, 3);
    expect(spentOn(all, 'Bills › Phone & Mobile', '2027-01'), 7953);
    expect(Spending(all).outgoing, 7953 + 1706 + 4549);
    final first = w.repayments.keys.first;
    w.undoRepayment(first);
    sync(payments, space: true);
    expect(w.repayments, hasLength(1));
    expect(outstanding(), 94951);
  });
  test(
      'Pending, reversal, different payee, dates, transfers and ambiguous charges',
      () {
    sync([
      row('p', 9298, status: 'pending'),
      row('prior', 9298, month: 0),
      row('alias', 9298, merchant: 'Carrier Store'),
      row('transfer', 9298, transfer: true),
      row('a', 9000, month: 2),
      row('b', 10000, month: 2),
      row('refund', -9200, month: 3)
    ]);
    expect(w.repayments, isEmpty);
    sync([row('p', 9298)]);
    expect(outstanding(), 94951);
    sync([row('second', 8500)]);
    expect(w.repayments, hasLength(1));
    sync([row('p', 9298, status: 'reversed')]);
    expect(outstanding(), 99700);
    expect(w.repayments.values.single.current(w), isFalse);
  });
  test('Single final partial instalment, chronological processing and payoff',
      () {
    w.recordValue(loan, DateTime.utc(2026, 12, 30), 5000);
    sync([
      row('mar', 9500, month: 3),
      row('feb', 3101, month: 2),
      row('jan', 7599)
    ]);
    expect(w.repayments.values.map((r) => r.principal), [4749, 251]);
    expect(w.repayments.values.first.parts, {'Bills › Mobile airtime': 2850});
    expect(outstanding(), 0);
    expect(Spending(w.entries(bank)).outgoing, 2850 + 2850 + 9500);
  });
  test(
      'Statement imports apply once, manual edits and disabled rules stay untouched',
      () {
    final rule = w.mobileRules[loan]!;
    final other = w.addAccount('Other');
    expect(() => rule.save(w), throwsFormatException);
    expect(
        () =>
            w.configure(loan, AccountProfile(AccountType.loan, funding: other)),
        throwsFormatException);
    w.apply(w.preview(other, [row('a', 8000).entry]));
    w.addManual(bank, row('b', 8000, month: 4).entry);
    rule.change(enabled: false).save(w, replace: true);
    sync([row('c', 8000)]);
    expect(w.repayments, isEmpty);
    rule.save(w, replace: true);
    w.apply(w.preview(bank, [row('d', 8000, month: 2).entry]));
    expect(
        w.copy().repayments.values.single.parts['Bills › Mobile extras'], 401);
    w.mobileRules.clear();
    expect(w.copy().repayments, hasLength(1));
  });
  test('No estimated debt reduction without a preceding loan balance', () {
    w.balances.remove(loan);
    sync([row('a', 8200)]);
    expect(w.repayments, isEmpty);
    expect(outstanding(), isNull);
  });

  test('explicit v10 goal metadata preserves a real v9 automatic repayment',
      () {
    sync([row('migration-payment', 12702)], space: true);
    final legacy = w.toJson();
    expect(legacy['version'], 9);
    expect(w.repayments.values.single.automatic, isTrue);
    w.goals['Annual goal'] = (target: 600000, saved: 0);
    w.setGoalProgramme('Annual goal',
        start: DateTime(2027, 1, 1),
        deadline: DateTime(2027, 12, 31),
        monthlyContribution: 50000,
        priority: 1,
        confirmedProgress: false);
    final upgraded = w.copy();
    expect(upgraded.toJson()['version'], 10);
    expect(upgraded.repayments.values.single.automatic, isTrue);
    expect(upgraded.repayments.values.single.toJson(),
        w.repayments.values.single.toJson());
    expect(upgraded.mobileRules.values.single.toJson(),
        w.mobileRules.values.single.toJson());
    expect(upgraded.postings.values.single.toJson(),
        w.postings.values.single.toJson());
    expect(upgraded.goalProgrammes['Annual goal']!.id,
        w.goalProgrammes['Annual goal']!.id);
  });
}
