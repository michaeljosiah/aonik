import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/ask_payabo.dart';
import 'package:payabo_mobile/desktop/insights.dart';
import 'package:payabo_mobile/desktop/portfolio.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  final today = DateTime.utc(2026, 1, 16);
  final w = Workspace();
  final id = w.addAccount('Primary');
  final other = w.addAccount('Other');
  void add(String account, int value,
      {bool transfer = false,
      bool held = false,
      bool refund = false,
      DateTime? date}) {
    final p = Posting(
        account,
        'Example',
        StatementEntry(date ?? today, 'Market', 'Food', value, transfer,
            held: held, refund: refund));
    w.postings[p.id] = p;
  }

  add(id, -400);
  add(id, 1000);
  add(id, 20, refund: true);
  add(id, 700, held: true);
  add(id, -500, transfer: true);
  add(id, -650, date: DateTime.utc(2025, 12, 31));
  add(id, -100, date: DateTime.utc(2026, 1, 17));
  add(other, -300);
  const q = MoneyQuestion(Topic.spending, '2026-01');
  test(
      'Follow-ups respect month, account, today, transfers, refunds and held funds',
      () {
    int result(MoneyQuestion question) =>
        total(question.answer(w, id, today).map((e) => e.pence));
    expect(result(q), -400);
    expect(result(q.follow('Cash flow', today)!), 620);
    expect(result(q.follow('Income', today)!), 1000);
    expect(result(q.follow('Refunds', today)!), 20);
    final search = q.follow('How much did I spend at Market?', today)!;
    expect(
        result(q.follow('How much did I spend at Market last month?', today)!),
        -650);
    expect(result(search), -400);
    expect(result(search.follow('Previous month', today)!), -650);
    expect(q.follow('Pay my bills', today), isNull);
    expect(q.follow('Spending on something else', today)!.answer(w, id, today),
        isEmpty);
  });
  testWidgets('Question, evidence drilldown and previous period',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: AskPayabo(w, id, q.month, today)))));
    await tester.tap(find.text('Food · £4.00'));
    await tester.pumpAndSettle();
    expect(find.text('Market'), findsOneWidget);
    await tester.tap(find.text('Previous month'));
    await tester.pumpAndSettle();
    expect(find.text('Food · £6.50'), findsOneWidget);
    await tester.tap(find.text('Clear conversation'));
    await tester.pumpAndSettle();
    expect(find.text('Food · £4.00'), findsOneWidget);
  });
  test(
      'Portfolio excludes future, hidden and cash values and respects ownership',
      () {
    final book = Workspace();
    final asset = book.addAccount('Fund'), missing = book.addAccount('Pension');
    book.configure(
        asset, const AccountProfile(AccountType.investment, share: 5000));
    book.configure(missing, const AccountProfile(AccountType.pension));
    book.recordValue(asset, DateTime.utc(2025, 5), 10000);
    book.recordValue(asset, DateTime.utc(2025, 9), 14000);
    book.recordValue(asset, DateTime.utc(2026, 5), 30000);
    book.addAccount('Cash');
    final track =
        InvestmentTrack(Insights(book, book.accounts.keys.toSet(), today));
    expect(track.holdings, hasLength(1));
    expect(track.recorded, 7000);
    expect(track.holdings[asset]!.change, 2000);
    expect(track.holdings[asset]!.stale, isTrue);
    expect(track.missing, [missing]);
    expect(InvestmentTrack(Insights(book, {missing}, today)).recorded, 0);
  });
  test('Plan uses end of month contributions, losses, gap and bounded inputs',
      () {
    final flat = investmentScenario(
        opening: 50000,
        monthly: 2000,
        months: 12,
        annualBps: 0,
        target: 100000);
    expect(flat.balance, 74000);
    expect(flat.gap, 26000);
    expect(flat.growth, 0);
    expect(
        investmentScenario(
                opening: 10000,
                monthly: 500,
                months: 1,
                annualBps: -1200,
                target: 0)
            .balance,
        10400);
    expect(
        investmentScenario(
                opening: 10000,
                monthly: 500,
                months: 2,
                annualBps: 1200,
                target: 0)
            .balance,
        11206);
    expect(
        () => investmentScenario(
            opening: 100, monthly: 0, months: 361, annualBps: 0, target: 0),
        throwsFormatException);
  });
}
