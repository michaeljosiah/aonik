import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/category_proposals.dart';
import 'package:payabo_mobile/desktop/insight_snapshot.dart';
import 'package:payabo_mobile/desktop/insights.dart';
import 'package:payabo_mobile/desktop/planning.dart';
import 'package:payabo_mobile/desktop/portfolio.dart';
import 'package:payabo_mobile/desktop/split_dialog.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/tool_catalog.dart';
import 'package:payabo_mobile/desktop/tool_reports.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  final day = DateTime.utc(2025, 2, 4);
  late Workspace w;
  late String cash, loan, id;
  const lines = {
    'Bills › Mobile airtime': 2850,
    'Bills › Mobile extras': 900,
    'Bills › Mobile calls': 703,
    'Bills › Mobile roaming': 3500
  };
  const window = {'from': '2025-02-01', 'to': '2025-02-28'};
  Json grant() => {
        'version': 2,
        'details': true,
        'balances': true,
        'patterns': true,
        'categorisation': true,
        'accounts': [cash, loan]
      };
  Portfolio book() => Portfolio(Insights(w, {cash, loan}, day));
  setUp(() {
    w = Workspace();
    cash = w.addAccount('Bank');
    loan = w.addAccount('Device');
    w.configure(loan, AccountProfile(AccountType.loan, funding: cash));
    w.recordValue(loan, DateTime.utc(2025, 1, 1), 100000);
    w.addManual(
        cash, StatementEntry(day, 'Test mobile', 'Bills', -12702, false));
    id = w.postings.keys.single;
  });
  test('Bill is one debit, four expense categories and one principal reduction',
      () {
    final before = w.postings[id]!.toJson();
    w.splitPayment(id, lines, target: loan, principal: 4749);
    expect(w.toJson()['version'], 8);
    w = Workspace.read(jsonDecode(jsonEncode(w.toJson())) as Json);
    expect(w.postings[id]!.toJson(), before);
    final rows = w.entries(cash);
    expect(rows.single.postedPence, -12702);
    expect(rows.single.pence, -7953);
    expect(Spending(rows).categories, lines);
    expect(spentOn(rows, 'Bills', '2025-02'), 7953);
    expect(spentOn(rows, 'Bills › Phone & Mobile', '2025-02'), 7953);
    expect(spentOn(rows, 'Bills › Mobile calls', '2025-02'), 703);
    expect(book().estimatedOutstanding(loan), 95251);
    expect(w.paymentCandidates(loan), isEmpty);
    w.putBudget('Bills', 5000);
    expect(
        () => w.putBudget('Bills › Mobile calls', 1000), throwsFormatException);
    final calc = InsightCalculator(w, null, day, {});
    final flow = calc.flow('2025-02');
    expect(flow['posted'], -12702);
    expect(flow['excluded'], {'Transfers and principal': -4749});
    expect(flow['outflows'], 7953);
    expect(flow['categories'], lines);
    final snapshot = calc.calculate(day);
    final over =
        snapshot.findings.singleWhere((f) => f['key'] == 'budget:Bills');
    expect(over['refs'], [id]);
    expect(over['metrics']['spent'], 7953);
    w.recordValue(loan, day, 95000);
    expect(book().estimatedOutstanding(loan), 95000);
    w.undoRepayment(id);
    expect(w.toJson()['version'], 7);
    expect(w.entries(cash).single.pence, -12702);
  });
  test(
      'Spending only splits persist, exclude transfers and never train single-label rules',
      () {
    w.splitPayment(id, {'Groceries': 12000, 'Other': 702});
    w = w.copy();
    expect(w.entries(cash).single.pence, -12702);
    expect(Spending(w.entries(cash)).categories,
        {'Groceries': 12000, 'Other': 702});
    expect(CategoryRuleBook(w).rules, isEmpty);
    expect(w.paymentCandidates(loan), isEmpty);
    expect(() => w.reconcile(loan, id), throwsFormatException);
    expect(book().estimatedOutstanding(loan), 100000);
    w.purchases.remove(id);
    expect(w.copy().entries(null).single.category, 'Bills');
    for (final kind in ['held', 'transfer', 'refund']) {
      w.postings[id]!.kind = kind;
      expect(() => w.splitPayment(id, lines, target: loan, principal: 4749),
          throwsFormatException);
    }
  });
  test(
      'Reject mismatched amounts, invalid categories, stale evidence and reuse',
      () {
    for (final bad in [4748, 4750, 0, -1]) {
      expect(() => w.splitPayment(id, lines, target: loan, principal: bad),
          throwsFormatException);
    }
    for (final bad in [
      {'Bills': 12702},
      {'Groceries': 0, 'Other': 12702},
      {'Other': 12703, 'Bills': -1},
      {'Savings': 10000, 'Bills': 2702},
      {'Unknown': 11000, 'Other': 1702}
    ]) {
      expect(() => w.splitPayment(id, bad), throwsFormatException);
    }
    expect(w.purchases, isEmpty);
    expect(w.repayments, isEmpty);
    w.splitPayment(id, lines, target: loan, principal: 4749);
    expect(() => w.splitPayment(id, lines, target: loan, principal: 4749),
        throwsFormatException);
    final raw = w.toJson();
    (raw['repayments'] as List).single['principal'] = 4849;
    expect(() => Workspace.read(raw), throwsFormatException);
    w.postings[id]!.original =
        StatementEntry(day, 'Test mobile', 'Bills', -9999, false);
    expect(w.entries(cash).single.pence, -9999);
    expect(book().estimatedOutstanding(loan), 100000);
  });
  test(
      'Scope, exact amounts, approval preview and category queries for mobile bill',
      () {
    final spec = toolsByName['payabo_propose_repayments']!;
    final row = <String, dynamic>{
      'transactionId': id,
      'targetId': loan,
      'principal': 4749,
      'interest': 0,
      'fees': 0,
      'allocationBasis': 'statement',
      'expenseParts': [
        for (final e in lines.entries) {'category': e.key, 'pence': e.value}
      ]
    };
    CategoryPlan propose(Json g, Json r) => CategoryPlan.prepare(w, g, spec, {
          'repayments': [r]
        });
    expect(
        () => propose({
              ...grant(),
              'accounts': [cash]
            }, row),
        throwsFormatException);
    for (final bad in [
      {'principal': 4700},
      {'fees': 10},
      {'allocationBasis': 'estimated'},
      {
        'expenseParts': [
          {'category': 'Other', 'pence': 1},
          {'category': 'Other', 'pence': 7953}
        ]
      },
      {
        'expenseParts': [
          {'category': 'Other', 'pence': 7953.0}
        ]
      }
    ]) {
      expect(() => propose(grant(), {...row, ...bad}), throwsFormatException);
    }
    final plan = propose(grant(), row);
    expect(plan.count, 1);
    expect(w.repayments, isEmpty);
    expect(plan.preview, contains('£47.49'));
    expect(plan.preview, contains('Mobile roaming · £35.00'));
    w = plan.next.copy();
    final reports = ToolReports(w, grant(), day);
    final result =
        reports.run(toolsByName['payabo_get_category_breakdown']!, window);
    expect(result['categories'], hasLength(4));
    for (final c in records(result['categories'])) {
      expect(c['records'], 1);
      expect(c['spending'], lines[c['category']]);
    }
    final scoped = ToolReports(
        w,
        {
          ...grant(),
          'accounts': [cash]
        },
        day);
    final search = scoped.run(toolsByName['payabo_search_transactions']!,
        {...window, 'category': lines.keys.last});
    final payment = records(search['records']).single;
    expect(payment['expenseParts'], lines);
    expect(payment['amount'], -7953);
    expect(payment['bankAmount'], -12702);
    expect(jsonEncode(payment), isNot(contains(loan)));
    expect(scoped.run(toolsByName['payabo_list_repayments']!, {})['records'],
        isEmpty);
  });
  testWidgets(
      'Mobile preset requires an exact match and can be reviewed and removed',
      (tester) async {
    tester.view.physicalSize = const Size(690, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () async {
                      w = await editSplit(context, w, id, loan: loan) ?? w;
                    },
                    child: const Text('Start'))))));
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('Start');
    await tap('Mobile bill');
    expect(find.byType(TextFormField), findsNWidgets(5));
    for (final (i, v) in ['47.49', '28.50', '9', '7.03', '34.99'].indexed) {
      await tester.enterText(find.byType(TextFormField).at(i), v);
    }
    await tester.pumpAndSettle();
    expect(find.text('£0.01 left to allocate'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Save split'))
            .onPressed,
        isNull);
    await tester.enterText(find.byType(TextFormField).last, '35');
    await tester.pumpAndSettle();
    await tap('Save split');
    expect(w.repayments[id]!.parts, lines);
    await tap('Start');
    await tap('Remove split');
    await tap('REMOVE');
    expect(w.repayments, isEmpty);
    expect(w.entries(cash).single.pence, -12702);
  });
}
