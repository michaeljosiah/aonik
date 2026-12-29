import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/desktop_app.dart';
import 'package:payabo_mobile/desktop/desktop_controller.dart';
import 'package:payabo_mobile/desktop/insights.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/moneybox_statement.dart';
import 'package:payabo_mobile/desktop/position.dart';
import 'package:payabo_mobile/desktop/tool_catalog.dart';
import 'package:payabo_mobile/desktop/tool_reports.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

List<dynamic> words(double y, double x, String s) =>
    [x, x + s.length * 4, y, s];

List<dynamic> sample({bool broken = false}) => [
      [
        words(25, 435, 'Digital Moneybox Limited'),
        words(100, 52, 'Statement period'),
        words(100, 229, 'From'),
        words(100, 250, '01/01/2026'),
        words(100, 300, 'to'),
        words(100, 312, '27/12/2026'),
        words(125, 52, 'Account Reference'),
        words(125, 229, 'SYNTHETIC123'),
        words(170, 32, 'Stocks & Shares ISA'),
        words(200, 52, 'Value of your product on'),
        words(200, 229, '£0.00'),
        words(225, 52, 'Total contributions'),
        words(225, 229, '£100.00'),
        words(250, 52, 'Total withdrawals'),
        words(250, 229, '£0.00'),
        words(275, 52, 'After charges your earnings are'),
        words(275, 229, '£10.00'),
        words(300, 52, 'Total fees paid'),
        words(300, 229, '£0.00'),
        words(325, 52, 'Value of your product on'),
        words(325, 229, '£110.00'),
      ],
      [
        words(100, 37, 'Fund name'),
        words(100, 182, 'Allocation'),
        words(100, 278, 'Units held'),
        words(100, 375, 'Unit Price'),
        words(100, 471, 'Value'),
        words(130, 37, 'Synthetic Fund'),
        words(130, 182, '100%'),
        words(130, 278, '10.000'),
        words(130, 375, '11.00'),
        words(130, 471, '£110.00')
      ],
      [
        words(100, 120, 'Details of transaction'),
        words(100, 320, 'Money out'),
        words(100, 402, 'Money in'),
        words(100, 485, 'Cash balance'),
        words(130, 37, '01/01/2026'),
        words(130, 120, 'Contribution'),
        words(130, 320, '–'),
        words(130, 402, '£100.00'),
        words(130, 485, '£100.00'),
        words(160, 37, '02/01/2026'),
        words(160, 120, 'Purchase'),
        words(160, 320, '£100.00'),
        words(160, 402, '–'),
        words(160, 485, broken ? '£1.00' : '£0.00'),
        words(190, 37, '27/12/2026'),
        words(190, 120, 'Closing cash balance'),
        words(190, 320, '–'),
        words(190, 402, '–'),
        words(190, 485, '£0.00')
      ]
    ];

void main() {
  test('statement parser reconciles cover, holdings and cash', () {
    final s = parseMoneyboxPages(sample());
    expect(s.closing, 11000);
    expect(s.holdings.single['value'], 11000);
    expect(s.transactions.length, 3);
    expect(s.raw['cashReconciled'], true);
    expect(s.raw.toString(), isNot(contains('SYNTHETIC123')));
  });
  test('rejects a bad cash balance before any import', () {
    expect(
        () => parseMoneyboxPages(sample(broken: true)), throwsFormatException);
  });
  test('import creates non-spendable asset, deduplicates and persists', () {
    final w = Workspace();
    final s = parseMoneyboxPages(sample());
    final id = w.importMoneybox(s);
    expect(w.importMoneybox(s), id);
    expect(w.accounts.length, 1);
    expect(w.moneyboxStatements[id]!.length, 1);
    expect(w.postings, isEmpty);
    expect(w.profile(id).type.cash, false);
    expect(w.toJson()['version'], 12);
    final copy = w.copy();
    expect(copy.latestMoneybox(id)!.closing, 11000);
    final pos = Position(Insights(copy, {id}, DateTime.utc(2026, 12, 28)));
    expect(pos.report(includeItems: true)['assets'], 11000);
    expect(pos.report(includeItems: true)['available'], isNull);
  });
  test('read-only reports filter by selected accounts and grants', () {
    final w = Workspace();
    final id = w.importMoneybox(parseMoneyboxPages(sample()));
    final other = w.addAccount('Other');
    final spec =
        catalog.singleWhere((s) => s.code == 'get_investment_overview');
    final hold =
        catalog.singleWhere((s) => s.code == 'get_investment_holdings');
    final report = ToolReports(
        w,
        {
          'version': 2,
          'accounts': [id],
          'balances': true,
          'details': true
        },
        DateTime.utc(2026, 12, 28));
    expect((report.run(spec, {})['investments'] as List).length, 1);
    expect((report.run(hold, {'accountId': id})['holdings'] as List).length, 1);
    final limited = ToolReports(
        w,
        {
          'version': 2,
          'accounts': [other],
          'balances': true,
          'details': true
        },
        DateTime.utc(2026, 12, 28));
    expect(limited.run(spec, {})['investments'], isEmpty);
    expect(() => limited.run(hold, {'accountId': id}), throwsFormatException);
    expect(hold.schema['annotations']['readOnlyHint'], true);
  });
  test(
      'encrypted v12 workspace preserves existing goal, budget and scoped agent writes',
      () {
    if (!Platform.isWindows) return;
    final dir = Directory.systemTemp.createTempSync('payabo-investment-test-');
    final db = Vault.openAt(dir);
    try {
      final w = db.load();
      final bank = w.addAccount('Synthetic bank');
      w.goals['Existing goal'] = (target: 600000, saved: 0);
      w.putBudget('Eating Out', 35000);
      db.save(w);
      final token = pairClient(db, 'Existing agent', bank);
      final grantId = db.grants.single['id'] as String;
      db.setBudgetWriteAccess(grantId, true);
      db.setGoalAccess(grantId, write: true, enabled: true);
      final next = db.load();
      final id = next.importMoneybox(parseMoneyboxPages(sample()));
      db.save(next);
      expect(db.grants.single['accounts'], [bank]);
      expect(db.load().toJson()['version'], 12);
      final agent = LocalAgent(db, token);
      agent.handle({'jsonrpc': '2.0', 'method': 'initialize', 'id': 1});
      agent.handle({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
      Json call(String name, Json args) => agent.handle({
            'jsonrpc': '2.0',
            'id': 2,
            'method': 'tools/call',
            'params': {'name': 'payabo_$name', 'arguments': args}
          })!;
      final budget = call('set_budget',
          {'budgetCategory': 'Eating Out', 'monthlyLimit': 36000});
      expect(budget.containsKey('error'), false);
      final goal = call('configure_goal_programme', {
        'goalName': 'Existing goal',
        'goalStart': '2027-01-01',
        'goalDeadline': '2027-12-31',
        'monthlyContribution': 50000,
        'goalPriority': 1
      });
      expect(goal.containsKey('error'), false);
      final check = db.load();
      expect(check.toJson()['version'], 12);
      expect(check.latestMoneybox(id)!.closing, 11000);
      expect(check.budgets['Eating Out'], 36000);
      expect(check.goalProgrammes['Existing goal'], isNotNull);
      expect(db.grants.single['accounts'], [bank]);
    } finally {
      db.close();
      dir.deleteSync(recursive: true);
    }
  });
  test(
      'v12 investment workspace migrates to v13 with all prior data and grants preserved',
      () {
    if (!Platform.isWindows) return;
    final dir = Directory.systemTemp.createTempSync('payabo-commitment-v12-');
    final db = Vault.openAt(dir);
    try {
      final w = db.load();
      final a = w.addAccount('Synthetic bank');
      final inv = w.importMoneybox(parseMoneyboxPages(sample()));
      w.goals['Old goal'] = (target: 50000, saved: 1000);
      w.putBudget('Eating Out', 12345);
      db.save(w);
      final key = pairClient(db, 'Synthetic agent', a, details: true);
      final grantBefore = jsonEncode(db.grants);
      final original = db.load();
      expect(original.toJson()['version'], 12);
      final next = original.copy();
      next.addBillCommitment(BillCommitment(
          id: 'new',
          name: 'Synthetic bill',
          account: a,
          merchant: 'Merchant',
          category: 'Housing',
          scope: 'personal',
          method: 'manual',
          frequency: 'monthly',
          firstDue: isoDay('2027-01-27'),
          minAmount: 4200,
          maxAmount: 4200,
          businessDay: 'exact',
          priority: 1,
          leadDays: 2,
          graceDays: 2));
      db.save(next);
      final saved = db.load();
      expect(saved.toJson()['version'], 13);
      expect(saved.latestMoneybox(inv)!.closing, 11000);
      expect(saved.goals, original.goals);
      expect(saved.budgets, original.budgets);
      expect(jsonEncode(db.grants), grantBefore);
      final agent = LocalAgent(db, key);
      expect(
          agent.handle({
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'initialize'
          })!.containsKey('result'),
          true);
    } finally {
      db.close();
      dir.deleteSync(recursive: true);
    }
  });
  testWidgets('investment card and cash history render from a saved statement',
      (tester) async {
    if (!Platform.isWindows) return;
    await (FontLoader('PayaboOpenSans')
          ..addFont(rootBundle.load('assets/fonts/OpenSans.ttf')))
        .load();
    final dir = Directory.systemTemp.createTempSync('payabo-investment-ui-');
    final db = Vault.openAt(dir);
    addTearDown(() {
      db.close();
      dir.deleteSync(recursive: true);
    });
    final w = db.load();
    w.importMoneybox(parseMoneyboxPages(sample()));
    db.save(w);
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PayaboDesktop(
        open: () => DesktopController(db, null, () async => null)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Net worth').last);
    await tester.pumpAndSettle();
    expect(find.text('Import Moneybox PDF statements'), findsOneWidget);
    final item = find.byType(ExpansionTile).first;
    await tester.ensureVisible(item);
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(find.text('Provider-recorded contributions'), findsOneWidget);
    expect(
        find.text('After-charge earnings (provider figure)'), findsOneWidget);
    await tester.ensureVisible(find.text('Browse all statement transactions'));
    await tester.tap(find.text('Browse all statement transactions'));
    await tester.pumpAndSettle();
    expect(find.text('Stocks & Shares ISA · statement cash history'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Close').last);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });
}
