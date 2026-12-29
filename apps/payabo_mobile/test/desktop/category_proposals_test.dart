import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/category_proposals.dart';
import 'package:payabo_mobile/desktop/desktop_app.dart';
import 'package:payabo_mobile/desktop/desktop_controller.dart';
import 'package:payabo_mobile/desktop/insights.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/recurrence.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  if (!Platform.isWindows) return;
  late Directory dir;
  late Vault db;
  late LocalAgent agent;
  late String grantId, ruleId;
  late List<String> ids;
  late Json first, second, edit, batch;
  Json request(String name, [Json args = const {}]) => agent.handle({
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/call',
        'params': {'name': 'payabo_$name', 'arguments': args}
      })!;
  Json call(String name, [Json args = const {}]) {
    final reply = request(name, args);
    expect(reply, contains('result'), reason: name);
    return jsonDecode(reply['result']['content'][0]['text'] as String) as Json;
  }

  Json pending() => (db.grants.single['proposals'] as List).single as Json;
  test(
      'Held receipts exclude only selected amounts from personal income and forecasts',
      () {
    db.setCategorisation(grantId, true);
    final w = db.load();
    final account = w.accounts.keys.first;
    final rent = <String>[];
    for (var m = 1; m <= 4; m++) {
      w.addManual(
          account,
          StatementEntry(
              DateTime.utc(2026, m, 12), 'Agent', 'Income', 255500, false));
      rent.add(w.postings.keys.last);
      w.addManual(
          account,
          StatementEntry(
              DateTime.utc(2026, m, 13), 'Agent', 'Income', 60000, false));
    }
    db.save(w);
    call('propose_category_batch', {
      'changes': [
        {
          'transactionIds': rent,
          'category': 'Rent collected',
          'treatment': 'held'
        }
      ]
    });
    final p = pending();
    db.save(CategoryPlan.review(db.load(), db.grants.single, p).next,
        approval: p);
    final saved = db.load();
    saved.apply(saved.preview(account, [
      StatementEntry(
          DateTime.utc(2026, 5, 12), 'Agent', 'Income', 255500, false),
      StatementEntry(DateTime.utc(2026, 5, 13), 'Agent', 'Income', 60000, false)
    ]));
    final report = Insights(saved.copy(), {account}, DateTime.utc(2026, 5, 20));
    expect(report.spend.held, 5);
    expect(report.spend.transfers, 0);
    expect(report.spend.incoming, 300000);
    expect(report.credits, hasLength(5));
    expect(detectSeries(report).where((s) => s.incoming).single.amount, 60000);
    expect(
        call('search_transactions', {
          'from': '2026-01-01',
          'to': '2026-04-30',
          'direction': 'held'
        })['records'],
        hasLength(4));
  });
  void approve() {
    final proposal = pending();
    final plan = CategoryPlan.review(db.load(), db.grants.single, proposal);
    db.save(plan.next, approval: proposal);
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('category-proposal-');
    db = Vault.openAt(dir);
    final w = db.load();
    final account = w.addAccount('Primary');
    final other = w.addAccount('Other');
    for (final (i, name)
        in ['Rail', 'Rail', 'Savings', 'Bakery', 'Private'].indexed) {
      w.addManual(
          i == 4 ? other : account,
          StatementEntry(
              DateTime.utc(2026, 3, i + 1), name, 'Payments', -500, false));
    }
    ids = w.postings.keys.toList();
    w.postings[ids[3]]!.override = 'Food';
    w.postings[ids[4]]!.override = 'Private';
    ruleId = CategoryRule.forPosting(w.postings[ids[3]]!);
    db.save(w);
    final key =
        pairClient(db, 'Test client', account, details: true, patterns: true);
    grantId = db.grants.single['id'] as String;
    agent = LocalAgent(db, key);
    agent.handle({'jsonrpc': '2.0', 'id': 1, 'method': 'initialize'});
    agent.handle({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
    first = {
      'transactionIds': ids.take(2).toList(),
      'category': 'Travel',
      'treatment': 'ordinary'
    };
    second = {
      'transactionIds': [ids[2]],
      'category': 'Own account transfer',
      'treatment': 'transfer'
    };
    edit = {'action': 'edit', 'ruleId': ruleId, 'category': 'Dining'};
    batch = {
      'changes': [first, second, edit]
    };
  });
  tearDown(() {
    db.close();
    dir.deleteSync(recursive: true);
  });
  test(
      'Direct category edits are opt-in, scoped, atomic, audited and reversible',
      () {
    db.setCategorisation(grantId, true);
    final args = {
      'changes': [
        first,
        edit,
        {
          'action': 'create',
          'transactionId': ids.first,
          'matchAmount': 0,
          'category': 'Travel',
          'treatment': 'ordinary'
        }
      ]
    };
    expect(request('apply_local_edits', args), contains('error'));
    db.setLocalEdits(grantId, true);
    expect(request('apply_local_edits', batch), contains('error'));
    expect(
        request('apply_local_edits', {
          'changes': [
            {
              ...first,
              'transactionIds': [ids.last]
            }
          ]
        }),
        contains('error'));
    expect(db.load().postings[ids.first]!.override, isNull);
    final receipt = call('apply_local_edits', args);
    expect(receipt['status'], 'applied');
    expect(db.load().postings[ids.first]!.override, 'Travel');
    expect(db.pending, isEmpty);
    expect(db.audit.first['decision'], 'Local edits applied');
    expect(db.load().categoryRules, hasLength(2));
    db.setCategorisation(grantId, false);
    db.setCategorisation(grantId, true);
    expect(
        request('apply_local_edits', {
          'changes': [first]
        }),
        contains('error'));
    db.undoLocalEdit(receipt['changeId'] as String);
    expect(db.load().postings[ids.first]!.override, isNull);
    expect(db.load().categoryRules, isEmpty);
    expect(db.audit.first['decision'], 'Undone');
    expect(db.lastLocalEdit, isNull);
  });
  test(
      'Undo cannot overwrite subsequent workspace changes or reclassify held funds',
      () {
    db.setCategorisation(grantId, true);
    db.setLocalEdits(grantId, true);
    final args = {
      'changes': [first]
    };
    final id = call('apply_local_edits', args)['changeId'] as String;
    final w = db.load();
    w.postings[ids.first]!.kind = 'held';
    db.save(w);
    expect(() => db.undoLocalEdit(id), throwsFormatException);
    expect(request('apply_local_edits', args), contains('error'));
    expect(db.load().postings[ids.first]!.kind, 'held');
  });
  test(
      'Direct budget changes need both permissions and can be undone with new categories',
      () {
    final key = pairClient(db, 'Full', db.load().accounts.keys.first,
        allAccounts: true, patterns: true, details: true);
    final owner =
        db.grants.singleWhere((g) => g['client'] == 'Full')['id'] as String;
    db.setCategorisation(owner, true);
    db.setLocalEdits(owner, true);
    agent = LocalAgent(db, key);
    agent.handle({'jsonrpc': '2.0', 'id': 1, 'method': 'initialize'});
    agent.handle({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
    final args = {
      'changes': [
        {'categoryName': 'Handmade'},
        {'budgetCategory': 'Handmade', 'monthlyLimit': 2000}
      ]
    };
    expect(request('apply_local_edits', args), contains('error'));
    expect(db.load().customCategories, isEmpty);
    db.setBudgetWriteAccess(owner, true);
    final receipt = call('apply_local_edits', args);
    expect(db.load().budgets['Handmade'], 2000);
    final reopened = Vault.openAt(dir, create: false);
    try {
      reopened.load();
      reopened.undoLocalEdit(receipt['changeId'] as String);
    } finally {
      reopened.close();
    }
    expect(db.load().budgets, isNot(contains('Handmade')));
    expect(db.load().customCategories, isEmpty);
  });
  test('Permission is explicit and scoped, mixed batch is one atomic approval',
      () {
    expect(request('propose_category_batch', batch), contains('error'));
    expect(request('list_category_rules'), contains('error'));
    db.setCategorisation(grantId, true);
    expect(call('list_uncategorised_transactions')['records'], hasLength(3));
    expect(call('list_category_rules')['records'], hasLength(1));
    expect(call('propose_category_batch', batch)['status'], 'pending');
    expect(request('propose_category_batch', batch), contains('error'));
    expect(call('list_category_proposals')['records'], hasLength(1));
    expect(request('approve', {'id': pending()['id']}), contains('error'));
    final plan = CategoryPlan.review(db.load(), db.grants.single, pending());
    expect(plan.preview, contains('Money out £15.00'));
    expect(plan.count, 4);
    expect(db.load().postings[ids.first]!.override, isNull);
    final original = pending();
    approve();
    final saved = db.load();
    expect(saved.postings[ids.first]!.override, 'Travel');
    expect(saved.postings[ids[1]]!.override, 'Travel');
    expect(saved.postings[ids[2]]!.kind, 'transfer');
    expect(saved.categoryRules[ruleId]!.category, 'Dining');
    expect(saved.postings[ids[3]]!.override, 'Food');
    expect(saved.postings[ids[4]]!.override, 'Private');
    expect(call('list_category_proposals')['records'], isEmpty);
    expect(() => db.save(plan.next, approval: original), throwsFormatException);
    expect(db.audit.where((e) => e['decision'] == 'Approved'), hasLength(1));
  });
  test('Duplicate, unscoped, invalid or stale members prevent the whole batch',
      () {
    db.setCategorisation(grantId, true);
    for (final bad in [
      first,
      {
        ...second,
        'transactionIds': [ids.last]
      },
      {...second, 'treatment': 'refund'},
      {...second, 'category': 'Payments'},
      {
        ...edit,
        'ruleId': CategoryRule.forPosting(db.load().postings[ids.last]!)
      },
      {...edit, 'approve': true},
      {
        'changes': [first]
      }
    ]) {
      expect(
          request('propose_category_batch', {
            'changes': [first, bad]
          }),
          contains('error'));
    }
    expect(call('list_category_proposals')['records'], isEmpty);
    call('propose_category_batch', batch);
    final w = db.load();
    w.postings[ids[2]]!.override = 'Something else';
    db.save(w);
    expect(approve, throwsFormatException);
    expect(db.load().postings[ids[0]]!.override, isNull);
    db.reject(pending());
    expect(call('list_category_proposals')['records'], isEmpty);
  });
  test('Revocation while the dialog is open prevents a commit', () {
    db.setCategorisation(grantId, true);
    call('propose_transaction_categories', first);
    final p = pending();
    final plan = CategoryPlan.review(db.load(), db.grants.single, p);
    db.setCategorisation(grantId, false);
    expect(() => db.save(plan.next, approval: p), throwsFormatException);
    db.setCategorisation(grantId, true);
    expect(call('list_category_proposals')['records'], isEmpty);
    call('propose_transaction_categories', first);
    final again = pending();
    db.revoke(grantId);
    expect(() => db.save(plan.next, approval: again), throwsFormatException);
    expect(db.load().postings[ids.first]!.override, isNull);
  });
  test('Rule creation, pausing, resuming and deletion require review', () {
    db.setCategorisation(grantId, true);
    call('propose_category_rule', {
      'action': 'create',
      'transactionId': ids.first,
      'category': 'Travel',
      'treatment': 'ordinary',
      'matchAmount': 0
    });
    approve();
    final r = db.load().categoryRules.values.single;
    expect(r.amount, isNull);
    for (final action in ['pause', 'resume', 'delete']) {
      call('propose_category_rule', {'action': action, 'ruleId': r.key});
      approve();
      expect(db.load().categoryRules[r.key]?.enabled,
          action == 'delete' ? null : action == 'resume');
    }
  });
  testWidgets(
      'One desktop approval for a mixed batch with a single audit decision',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = DesktopController(Vault.openAt(dir), null, () async => null);
    await tester.pumpWidget(PayaboDesktop(open: () => c));
    await tester.pumpAndSettle();
    Future<void> press(String text) async {
      final finder = find.text(text);
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await press('Agent access');
    await press('Category suggestions for Test client');
    call('propose_category_batch', batch);
    await press('Refresh suggestions');
    await press('Review changes');
    expect(
        find.textContaining('3 transactions · 1 rule change'), findsOneWidget);
    expect(find.text('APPROVE ALL'), findsOneWidget);
    await press('APPROVE ALL');
    expect(find.text('Category suggestions (0)'), findsOneWidget);
    expect(db.load().postings[ids.first]!.override, 'Travel');
    await tester.pumpWidget(const SizedBox());
  });
}
