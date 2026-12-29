import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/category_proposals.dart';
import 'package:payabo_mobile/desktop/desktop_app.dart';
import 'package:payabo_mobile/desktop/desktop_controller.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/planning.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  if (!Platform.isWindows) return;
  late Directory dir;
  late Vault db;
  late LocalAgent agent;
  late String account, other;
  late Json person, pattern, batch;
  Json request(String code, [Json args = const {}]) => agent.handle({
        'jsonrpc': '2.0',
        'method': 'tools/call',
        'id': 3,
        'params': {'name': 'payabo_$code', 'arguments': args}
      })!;
  Json call(String code, [Json args = const {}]) {
    final res = request(code, args);
    expect(res, contains('result'), reason: code);
    return jsonDecode(res['result']['content'][0]['text'] as String) as Json;
  }

  void connect({bool balances = true, bool all = false}) {
    final key = pairClient(db, 'Review', account,
        details: true, patterns: true, balances: balances, allAccounts: all);
    db.setCategorisation(db.grants.single['id'] as String, true);
    agent = LocalAgent(db, key, clock: () => DateTime.utc(2025, 9, 30));
    agent.handle({'jsonrpc': '2.0', 'method': 'initialize', 'id': 1});
    agent.handle({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('payabo-learning-');
    db = Vault.openAt(dir);
    final w = db.load();
    account = w.addAccount('Main');
    other = w.addAccount('Separate');
    for (final id in [account, other]) {
      for (var m = 1; m <= 5; m++) {
        final p = Posting(
            id,
            'Synthetic',
            StatementEntry(DateTime.utc(2025, m, 14), 'Agent', 'Income',
                m == 5 ? 252000 : 250000, false));
        if (m <= 4) {
          p.override = 'Receipts';
          p.kind = 'held';
        }
        w.postings[p.id] = p;
      }
      final expense = Posting(
          id,
          'Synthetic',
          StatementEntry(
              DateTime.utc(2025, 1, 19), 'Repair', 'Payments', -10000, false));
      expense.kind = 'held';
      expense.override = 'Costs';
      w.postings[expense.id] = expense;
    }
    Beneficiary('secret', other, 'Private', ['Receipts']).save(w);
    db.save(w);
    connect();
    person = {
      'accountId': account,
      'beneficiaryName': 'Family',
      'labels': ['Receipts', 'Costs'],
      'expenseLabels': ['Costs']
    };
    pattern = {
      'patternId': (call('list_learning_patterns')['records'] as List)
          .single['patternId'],
      'mode': 'automatic'
    };
    batch = {
      'changes': [person, pattern]
    };
  });
  tearDown(() {
    db.close();
    dir.deleteSync(recursive: true);
  });
  test(
      'Catalogue matches the reference and monthly budgets group children without counting held or transfer',
      () {
    expect(stockCategories.length, 26);
    expect(stockCategories.values.expand((v) => v).length, 103);
    final w = db.load();
    w.createCategory('Design', parent: 'Subscriptions');
    expect(() => w.createCategory('design', parent: 'subscriptions'),
        throwsFormatException);
    expect(() => w.createCategory('Other'), throwsFormatException);
    expect(() => w.createCategory('x', parent: 'Subscriptions › Software'),
        throwsFormatException);
    final day = DateTime.utc(2025, 5, 1);
    final entries = [
      StatementEntry(day, 'x', 'Subscriptions › Design', -1200, false),
      StatementEntry(day, 'y', 'Subscriptions', -300, false),
      StatementEntry(day, 'z', 'Subscriptions › Design', -600, true),
      StatementEntry(day, 'w', 'Subscriptions › Design', -600, false,
          held: true)
    ];
    expect(spentOn(entries, 'Subscriptions', '2025-05'), 1500);
    expect(spentOn(entries, 'Subscriptions › Design', '2025-05'), 1200);
    w.putBudget('Subscriptions', 1500);
    expect(() => w.putBudget('Subscriptions › Software', 100),
        throwsFormatException);
  });
  test(
      'Budget proposals are scoped, atomic, order independent and never require reading saved plans',
      () {
    final changes = [
      {'budgetCategory': 'Creative › Tools', 'monthlyLimit': 1500},
      {'categoryName': 'Tools', 'parentCategory': 'Creative'},
      {'categoryName': 'Creative'},
      {'budgetCategory': 'Groceries', 'monthlyLimit': 22500}
    ];
    final args = {'changes': changes};
    expect(request('propose_category_batch', args), contains('error'));
    db.revoke(db.grants.single['id'] as String);
    connect(all: true);
    expect(
        request('get_budget_status', {'month': '2025-09'}), contains('error'));
    expect(
        request('propose_budget',
            {'budgetCategory': 'Groceries', 'monthlyLimit': -1}),
        contains('error'));
    expect(
        request('propose_category_batch', {
          'changes': [...changes, changes.last]
        }),
        contains('error'));
    expect(
        request('propose_category_batch', {
          'changes': [
            ...changes,
            {'budgetCategory': 'Creative', 'monthlyLimit': 5000}
          ]
        }),
        contains('error'));
    expect(call('propose_category_batch', args)['status'], 'pending');
    final (g, p) = db.pending.single;
    expect(db.load().budgets, isEmpty);
    expect(db.load().customCategories, isEmpty);
    final plan = CategoryPlan.review(db.load(), g, p);
    expect(plan.preview, contains('£240.00'));
    db.save(plan.next, approval: p);
    expect(db.load().budgets, {'Creative › Tools': 1500, 'Groceries': 22500});
    expect(call('list_categories', {'query': 'Creative'})['records'],
        hasLength(2));
    expect(db.pending, isEmpty);
    call('propose_budget',
        {'budgetCategory': 'Groceries', 'monthlyLimit': 12300});
    final (g2, p2) = db.pending.single;
    final w = db.load()..putBudget('Groceries', 35000);
    db.save(w);
    expect(() => CategoryPlan.review(db.load(), g2, p2), throwsFormatException);
    db.setCategorisation(g2['id'] as String, false);
    expect(db.pending, isEmpty);
  });
  const dates = {'from': '2025-01-01', 'to': '2025-09-30'};
  test(
      'Review finds two streams, a missing month, shifting dates and scoped evidence',
      () {
    final w = db.load();
    for (final id in [account, other]) {
      for (final m in [5, 6, 8, 9]) {
        for (final price in [899, 2100]) {
          final p = Posting(
              id,
              'Demo',
              StatementEntry(DateTime.utc(2025, m, m == 8 ? 10 : 5),
                  'PayPal * Netflix #1234$m', 'Payments', -price, false));
          w.postings[p.id] = p;
        }
      }
    }
    db.save(w);
    final rows = call('review_recurring_payments', dates)['records'] as List;
    expect(rows, hasLength(2));
    expect(rows.first['possibleGap'], isTrue);
    expect(rows.first['merchant'], 'Netflix');
    expect(rows.first['suggestedCategory'], 'Subscriptions › Streaming');
    expect(rows.first['inForecast'], isFalse);
    expect(rows.expand((s) => s['evidenceIds'] as List).toSet(), hasLength(8));
    final page = call('get_recurring_evidence',
        {...dates, 'seriesId': rows.first['seriesId'], 'limit': 2});
    expect(page['nextCursor'], 2);
    expect(page['records'][0]['accountId'], account);
    expect(
        request('get_recurring_evidence',
            {...dates, 'seriesId': rows.first['seriesId'], 'accountId': other}),
        contains('error'));
    expect(
        call('list_merchant_profiles', {...dates, 'query': 'paypal'})['records']
            [0]['count'],
        8);
    expect(call('get_recurring_payments')['records'], isEmpty);
    db.setCategorisation(db.grants.single['id'] as String, false);
    expect(request('review_recurring_payments', dates), contains('error'));
  });
  test(
      'One alias and correction batch preserves raw labels and cannot reach another account',
      () {
    final w = db.load();
    final ids = <String>[];
    for (final id in [account, account, other]) {
      final p = Posting(
          id,
          'Demo',
          StatementEntry(DateTime.utc(2025, 8, ids.length + 1),
              'SQ * Corner shop', 'Payments', -400, false));
      w.postings[p.id] = p;
      ids.add(p.id);
    }
    db.save(w);
    final change = {
      'transactionId': ids.first,
      'aliasAction': 'set',
      'displayName': 'Local bakery'
    };
    expect(
        request(
            'propose_merchant_alias', {...change, 'transactionId': ids.last}),
        contains('error'));
    expect(
        request('propose_category_batch', {
          'changes': [
            change,
            {...change, 'transactionId': ids[1]}
          ]
        }),
        contains('error'));
    call('propose_category_batch', {
      'changes': [
        change,
        {
          'transactionIds': [ids.first],
          'category': 'Bread',
          'treatment': 'ordinary'
        }
      ]
    });
    expect(db.load().merchantAliases, isEmpty);
    final (g, p) = db.pending.single;
    final plan = CategoryPlan.review(db.load(), g, p);
    expect(plan.preview, contains('2 posted entries'));
    db.save(plan.next, approval: p);
    final purchases =
        call('search_transactions', {...dates, 'query': 'bakery'})['records']
            as List;
    expect(purchases, hasLength(2));
    expect(purchases.first['merchant'], 'SQ * Corner shop');
    expect(db.load().merchantAliases.keys.single, account);
    call('propose_merchant_alias',
        {'transactionId': ids.first, 'aliasAction': 'remove'});
    final (g2, p2) = db.pending.single;
    db.save(CategoryPlan.review(db.load(), g2, p2).next, approval: p2);
    expect(db.load().merchantAliases, isEmpty);
    expect(db.load().postings[ids.first]!.override, 'Bread');
  });
  test(
      'Do not infer bills from everyday spending, held funds or transfers. Mixed categories require review',
      () {
    final w = db.load();
    for (var day = 1; day <= 28; day++) {
      for (final name in ['Cafe', 'Held merchant', 'Own bank']) {
        final p = Posting(
            account,
            'Demo',
            StatementEntry(DateTime.utc(2025, 8, day), name, 'Payments', -400,
                name == 'Own bank'));
        if (name == 'Held merchant') p.kind = 'held';
        if (name == 'Cafe') p.override = day.isEven ? 'Meals' : 'Coffee';
        w.postings[p.id] = p;
      }
    }
    db.save(w);
    final profile =
        (call('list_merchant_profiles', dates)['records'] as List).single;
    expect(profile['suggestedCategory'], isNull);
    expect(profile['conflictingCategories'], isTrue);
    expect(call('review_recurring_payments', dates)['records'], isEmpty);
  });
  test(
      'Agent review and combined proposal stay account scoped with a single decision',
      () {
    expect(call('list_learning_patterns')['reviewDue'], isTrue);
    expect(call('list_category_matches')['records'], hasLength(1));
    expect(call('list_beneficiaries')['records'], isEmpty);
    expect(request('get_beneficiary_activity', {'beneficiaryId': 'secret'}),
        contains('error'));
    expect(request('propose_beneficiary', {...person, 'accountId': other}),
        contains('error'));
    final foreign = CategoryRuleBook(db.load())
        .learning
        .patterns
        .values
        .firstWhere((p) => p.policy.source.account == other);
    expect(
        request('propose_learning_policy',
            {...pattern, 'patternId': foreign.policy.id}),
        contains('error'));
    expect(request('propose_learning_policy', {...pattern, 'lastDay': 32}),
        contains('error'));
    expect(request('propose_beneficiary', {...person, 'reserve': true}),
        contains('error'));
    expect(call('propose_category_batch', batch)['status'], 'pending');
    final (g, p) = db.pending.single;
    expect(db.load().learningPolicies, isEmpty);
    final plan = CategoryPlan.review(db.load(), g, p);
    expect(plan.preview, contains('£9900.00'));
    db.save(plan.next, approval: p);
    final b = (call('list_beneficiaries')['records'] as List).single;
    expect(b['name'], 'Family');
    expect(b['outstanding'], isNull);
    expect(b['movement'], 990000);
    final args = {'beneficiaryId': b['beneficiaryId'], 'limit': 2};
    final page = call('get_beneficiary_activity', args);
    expect(page['recentMonths'], hasLength(4));
    expect(page['recentMonths'][3]['movement'], 240000);
    expect(page['recentMonths'][3]['closing'], isNull);
    expect(page['nextCursor'], 2);
    expect(page['records'][1]['daysAfterReceipt'], 5);
    expect(
        call('get_beneficiary_activity', {...args, 'cursor': 4})['nextCursor'],
        isNull);
    expect(db.load().learningPolicies.values.single.mode, 'automatic');
    expect(() => db.save(plan.next, approval: p), throwsFormatException);
    expect(db.audit.where((e) => e['decision'] == 'Approved'), hasLength(1));
  });
  test('A batch cannot bypass balance permissions or a changed input', () {
    db.revoke(db.grants.single['id'] as String);
    connect(balances: false);
    expect(request('propose_category_batch', batch), contains('error'));
    expect(request('list_beneficiaries'), contains('error'));
    expect(call('propose_learning_policy', pattern)['status'], 'pending');
    final (g, p) = db.pending.single;
    final w = db.load();
    w.postings.values.first.override = 'Edited';
    db.save(w);
    expect(() => CategoryPlan.review(db.load(), g, p), throwsFormatException);
    db.reject(p);
    expect(db.pending, isEmpty);
  });
  test('Weekly review and policy lifecycle keep earlier transactions intact',
      () {
    final w = db.load();
    w.lastLearningReview = '2025-09-24';
    db.save(w);
    expect(call('list_learning_patterns')['reviewDue'], isFalse);
    w.lastLearningReview = '2025-09-23';
    db.save(w);
    expect(call('list_learning_patterns')['reviewDue'], isTrue);
    for (final mode in ['automatic', 'paused', 'automatic', 'remove']) {
      final policy = {...pattern, 'mode': mode};
      expect(call('propose_learning_policy', policy)['status'], 'pending');
      final (grant, proposal) = db.pending.single;
      final plan = CategoryPlan.review(db.load(), grant, proposal);
      db.save(plan.next, approval: proposal);
      final current = db.load();
      expect(current.entries(account).first.held, isFalse);
      final incoming = StatementEntry(
          DateTime.utc(2025, 7, 14), 'Agent', 'Income', 252500, false);
      current.apply(current.preview(account, [incoming]));
      expect(current.entries(account).first.held, mode == 'automatic');
      expect(current.learningPolicies.isEmpty, mode == 'remove');
    }
  });
  testWidgets(
      'Choose a new category and budget, then inspect recurring merchant evidence',
      (tester) async {
    tester.view.physicalSize = const Size(1360, 940);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    final w = db.load();
    for (var i = 2; i <= 6; i++) {
      final p = Posting(
          account,
          'Demo',
          StatementEntry(DateTime.utc(now.year, now.month - i, 3),
              'NETFLIX.COM', 'Payments', -900, false));
      w.postings[p.id] = p;
    }
    db.save(w);
    final c = DesktopController(Vault.openAt(dir), null, () async => null);
    await tester.pumpWidget(PayaboDesktop(open: () => c));
    await tester.pumpAndSettle();
    Future<void> press(String text) async {
      final button = find.text(text).last;
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: text);
    }

    await press('Planning');
    await press('Categories');
    await press('New category');
    await tester.enterText(find.byType(TextFormField).first, 'Pottery');
    await press('SAVE');
    await press('Categories');
    await press('Pottery');
    await tester.enterText(find.byType(TextFormField).at(1), '42');
    await press('SAVE');
    expect(db.load().budgets['Pottery'], 4200);
    await press('Merchants');
    await press('Netflix  ·  5 purchases');
    expect(find.text('NETFLIX.COM'), findsWidgets);
    await press('Close');
    await press('Bills & income');
    expect(find.text('Recurring payment review'), findsOneWidget);
    await press('Historical (1)');
    await press('Netflix · monthly');
    expect(find.text('NETFLIX.COM'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('A keyboard review can skip, restore and confirm a match',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = DesktopController(Vault.openAt(dir), null, () async => null);
    await tester.pumpWidget(PayaboDesktop(open: () => c));
    await tester.pumpAndSettle();
    c.switchTo(account);
    c.select(page: 13);
    await tester.pumpAndSettle();
    Future<void> activate(String label) async {
      final f = find.text(label);
      await tester.ensureVisible(f);
      Focus.of(tester.element(f)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    await activate('Skip entry');
    expect(c.data.skippedMatches, hasLength(1));
    await tester.tap(find.text('How scoring and weekly agent review work'));
    await tester.pumpAndSettle();
    await activate('Restore 1 skipped entries');
    expect(c.data.skippedMatches, isEmpty);
    await activate('Apply suggestion');
    await activate('APPLY CORRECTION');
    expect(db.load().entries(account).first.held, isTrue);
    expect(db.load().entries(other).first.held, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
      'Live notice, one review, Learning and Beneficiaries on desktop and narrow windows',
      (tester) async {
    tester.view.physicalSize = const Size(1330, 870);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = DesktopController(Vault.openAt(dir), null, () async => null);
    await tester.pumpWidget(PayaboDesktop(open: () => c));
    await tester.pumpAndSettle();
    Future<void> press(String text) async {
      final f = find.text(text).last;
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: text);
    }

    call('propose_category_batch', batch);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await press('Review suggestion');
    await press('APPROVE ALL');
    await press('Beneficiaries');
    expect(find.text('Recorded movement'), findsOneWidget);
    expect(find.text('£9,900.00'), findsOneWidget);
    await press('Expense');
    expect(find.textContaining('Receipt nearby'), findsOneWidget);
    await press('Edit beneficiary');
    await press('CHOOSE CATEGORIES');
    await press('PREVIEW');
    await press('SAVE BENEFICIARY');
    c.switchTo(account);
    await tester.pumpAndSettle();
    await press('Learning');
    await press('Mark reviewed');
    expect(c.data.lastLearningReview, isNotNull);
    await press('Agent · Receipts');
    await press('Review pattern');
    await press('PREVIEW');
    await press('SAVE PATTERN');
    tester.view.physicalSize = const Size(720, 610);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    c.select(page: 14);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
