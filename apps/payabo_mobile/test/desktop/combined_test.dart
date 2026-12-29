import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/desktop_app.dart';
import 'package:payabo_mobile/desktop/desktop_controller.dart';
import 'package:payabo_mobile/desktop/insights.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/position.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/tool_catalog.dart';
import 'package:payabo_mobile/desktop/tool_reports.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  if (!Platform.isWindows) return;
  late Directory dir;
  late Vault db;
  late String main, other, gid, key;
  late LocalAgent agent;
  late DateTime now;
  void start({bool forms = true}) {
    agent = LocalAgent(db, key, clock: () => now);
    agent.handle({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'initialize',
      'params': {
        'protocolVersion': '2025-11-25',
        'capabilities': {
          if (forms) 'elicitation': {'form': <String, dynamic>{}}
        }
      }
    });
    agent.handle({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
  }

  Json call(String name, Json args) => agent.handle({
        'jsonrpc': '2.0',
        'id': 4,
        'method': 'tools/call',
        'params': {'name': 'payabo_$name', 'arguments': args}
      })!;
  Json content(Json j) =>
      jsonDecode(j['result']['content'][0]['text'] as String) as Json;
  Json reply(Json form, {bool yes = true}) => agent.handle({
        'jsonrpc': '2.0',
        'id': form['id'],
        'result': {
          'action': 'accept',
          'content': {'approve': yes}
        }
      })!;
  Json propose() => content(call('propose_beneficiary', {
        'accountId': other,
        'beneficiaryName': 'Partner B',
        'labels': ['Paid']
      }));
  Json review(Json p) => call('review_proposal',
      {'proposalId': p['proposalId'], 'combineWith': 'primary'});
  setUp(() {
    now = DateTime.utc(2025, 6);
    dir = Directory.systemTemp.createTempSync('payabo-linked-');
    db = Vault.openAt(dir);
    final w = db.load();
    main = w.addAccount('First');
    other = w.addAccount('Second');
    void add(String id, int day, int amount, String category,
        {String kind = 'held'}) {
      final p = Posting(
          id,
          'Example',
          StatementEntry(
              DateTime.utc(2025, 1, day), 'Test', category, amount, false))
        ..kind = kind;
      w.postings[p.id] = p;
    }

    add(main, 3, 120000, 'Rent');
    add(main, 4, -40000, 'Paid');
    add(main, 5, -50000, 'Paid', kind: 'transfer');
    add(other, 5, 50000, 'Paid', kind: 'transfer');
    add(other, 6, -50000, 'Paid');
    add(other, 6, 40000, 'Rent');
    Beneficiary('primary', main, 'Partner', ['Rent', 'Paid'],
        expenses: ['Paid']).save(w);
    db.save(w);
    key = pairClient(db, 'Trusted', main,
        allAccounts: true, details: true, patterns: true, balances: true);
    gid = db.grants.single['id'] as String;
    db.setCategorisation(gid, true);
    start();
  });
  tearDown(() {
    db.close();
    dir.deleteSync(recursive: true);
  });
  test(
      'Approval requires opt-in, form capability and an explicit response. Combined decision is single-use',
      () async {
    final p = propose();
    expect(review(p), contains('error'));
    db.setConversationReview(gid, true);
    start(forms: false);
    expect(review(p), contains('error'));
    start();
    expect(
        call('review_proposal',
            {'proposalId': p['proposalId'], 'approve': true}),
        contains('error'));
    final first = review(p);
    expect(first['method'], 'elicitation/create');
    expect(first['params']['message'], contains('£300.00'));
    expect(content(reply(first, yes: false))['status'], 'pending');
    expect(db.pending, hasLength(1));
    final next = review(p);
    expect(content(reply(next))['status'], 'applied');
    expect(reply(next), contains('error'));
    expect(db.pending, isEmpty);
    expect(
        db.audit
            .where((a) => a['decision'] == 'Approved in conversation')
            .single['decisionDigest'],
        isNotNull);
    final w = db.load();
    expect(w.toJson()['version'], 6);
    final b = w.beneficiaries.values.single;
    expect(b.id, 'primary');
    final statement = BeneficiaryStatement(w, b, now);
    expect(statement.balance, 30000);
    expect(statement.summary['outstanding'], isNull);
    expect(statement.rows, hasLength(3));
    expect(statement.months.single['payout'], 50000);
    expect(statement.months.single['expense'], 40000);
    expect(statement.breakdown().last['movement'], -50000);
    final details =
        content(call('get_beneficiary_activity', {'beneficiaryId': b.id}));
    expect(details['records'].last['accountId'], other);
    final backup = await PortableBackup.create(w);
    final restored = await PortableBackup.read(backup.bytes, backup.key);
    expect(restored.beneficiaries.values.single.accounts, {main, other});
    expect(() => Beneficiary('bad', other, 'Private', ['Paid']).save(w),
        throwsFormatException);
  });
  test('Conversation approval preserves the separate planning permission', () {
    final w = db.load()..putBudget('Groceries', 12345);
    db.save(w);
    db.setConversationReview(gid, true);
    final pending = content(call('propose_budget',
        {'budgetCategory': 'Groceries', 'monthlyLimit': 67890}));
    final form = call('review_proposal', {'proposalId': pending['proposalId']});
    final message = form['params']['message'] as String;
    expect(message, contains('£678.90'));
    expect(message, isNot(contains('£123.45')));
    expect(message, isNot(contains('Combined monthly budget')));
    db.revoke(gid);
    expect(reply(form), contains('error'));
    expect(db.load().budgets['Groceries'], 12345);
  });
  test('Append expense links on both existing banks in one approved batch', () {
    final w = db.load();
    Beneficiary('primary', main, 'Partner', [
      'Rent',
      'Paid'
    ], expenses: [
      'Paid'
    ], additional: {
      other: BeneficiaryLink(['Paid'], [])
    }).save(w);
    final changes = <Json>[
      {'categoryName': 'Partner'},
      {'categoryName': 'Maintenance', 'parentCategory': 'Partner'}
    ];
    const label = 'Partner › Maintenance';
    for (final bank in [main, other]) {
      final p = Posting(
          bank,
          'Example',
          StatementEntry(
              DateTime.utc(2025, 2), 'Plumber', 'Payments', -4500, false));
      w.postings[p.id] = p;
      changes.add({
        'transactionIds': [p.id],
        'category': label,
        'treatment': 'held'
      });
      changes.add({
        'accountId': bank,
        'beneficiaryName': 'Partner',
        'beneficiaryId': 'primary',
        'labels': [label],
        'expenseLabels': [label]
      });
    }
    db.save(w);
    db.setConversationReview(gid, true);
    final pending =
        content(call('propose_category_batch', {'changes': changes}));
    expect(BeneficiaryStatement(w, w.beneficiaries.values.single, now).balance,
        30000);
    final form = call('review_proposal', {'proposalId': pending['proposalId']});
    expect(content(reply(form))['status'], 'applied');
    final saved = db.load();
    final person = saved.beneficiaries.values.single;
    final statement = BeneficiaryStatement(saved, person, now);
    expect(statement.balance, 21000);
    expect(statement.received, 120000);
    expect(statement.paid, 50000);
    expect(statement.expenses, 49000);
    expect(person.accounts, {main, other});
    expect(call('propose_beneficiary', changes.last), contains('error'));
    expect(
        call('propose_beneficiary', {
          ...changes.last,
          'labels': ['Rent'],
          'expenseLabels': ['Paid']
        }),
        contains('error'));
  });
  test('A linked mobile rule and exact pending payments need one live decision',
      () {
    final w = db.load();
    final device = w.addAccount('Device');
    w.configure(device, AccountProfile(AccountType.loan, funding: main));
    w.recordValue(device, DateTime.utc(2025, 5), 100000);
    w.addManual(
        main,
        StatementEntry(
            DateTime.utc(2025, 6), 'Network', 'Bills', -9200, false));
    final debit = w.postings.keys.last;
    db.save(w);
    db.includeLoans(gid, {device});
    db.setConversationReview(gid, true);
    start();
    final pending = content(call('propose_category_batch', {
      'changes': [
        {
          'transactionIds': [debit],
          'category': 'Bills › Phone & Mobile',
          'treatment': 'ordinary'
        }
      ]
    }));
    final split = {
      'transactionId': debit,
      'targetId': device,
      'month': '2025-07',
      'airtime': 2850,
      'principal': 4749
    };
    Json reviewWith(Json s) => call('review_proposal',
        {'proposalId': pending['proposalId'], 'mobileSplit': s});
    expect(reviewWith({...split, 'transactionId': 'unrelated'}),
        contains('error'));
    expect(reviewWith({...split, 'targetId': main}), contains('error'));
    expect(reviewWith({...split, 'month': '2025-05'}), contains('error'));
    expect(reviewWith({...split, 'airtime': 0}), contains('error'));
    final first = reviewWith(split);
    expect(first['method'], 'elicitation/create');
    expect(first['params']['message'], contains('£47.49'));
    expect(first['params']['message'], contains('£28.50'));
    expect(content(reply(first, yes: false))['status'], 'pending');
    expect(db.load().mobileRules, isEmpty);
    final form = reviewWith(split);
    expect(content(reply(form))['status'], 'applied');
    expect(reply(form), contains('error'));
    final saved = db.load();
    expect(saved.mobileRules[device]!.principal, 4749);
    expect(saved.entries(main).first.category, 'Bills › Phone & Mobile');
    expect(saved.repayments, isEmpty);
    expect(db.pending, isEmpty);
    expect(content(call('list_mobile_rules', {}))['records'], hasLength(1));
    expect(call('propose_mobile_rule', split), contains('error'));
  });
  test('Expired, disabled and changed reviews do not commit', () {
    db.setConversationReview(gid, true);
    final p = propose();
    final first = review(p);
    now = now.add(const Duration(minutes: 11));
    expect(reply(first), contains('error'));
    final second = review(p);
    db.setConversationReview(gid, false);
    db.setConversationReview(gid, true);
    expect(reply(second), contains('error'));
    final third = review(p);
    final w = db.load();
    w.postings.values.first.status = 'reversed';
    db.save(w);
    expect(reply(third), contains('error'));
    expect(db.pending, hasLength(1));
    expect(db.load().beneficiaries, hasLength(1));
  });
  test('A pooled opening and reserve require full scope and are counted once',
      () {
    final w = db.load();
    final a = Beneficiary('primary', main, 'Partner', ['Rent', 'Paid'],
        expenses: ['Paid'],
        start: DateTime.utc(2025),
        opening: 1000,
        reserve: true)
      ..save(w);
    final b = Beneficiary('two', other, 'Second', ['Paid'],
        start: DateTime.utc(2025), opening: 2000, reserve: true)
      ..save(w);
    final merged = a.combine(w, b);
    final s = BeneficiaryStatement(w, merged, now);
    expect(s.summary['outstanding'], 33000);
    expect(Position(Insights(w, {main, other}, now)).heldReserve, 33000);
    expect(Position(Insights(w, {main}, now)).heldReserve, 0);
    final limited = ToolReports(
        w,
        {
          ...db.grants.single,
          'accounts': [main]
        },
        now);
    expect(
        limited.run(toolsByName['payabo_list_beneficiaries']!, {})['records'],
        isEmpty);
    expect(
        () => limited.run(toolsByName['payabo_get_beneficiary_activity']!,
            {'beneficiaryId': 'primary'}),
        throwsFormatException);
  });
  test('An existing beneficiary can be extended by a scoped proposal', () {
    final p = content(call('propose_beneficiary', {
      'accountId': other,
      'beneficiaryName': 'Partner',
      'beneficiaryId': 'primary',
      'labels': ['Paid']
    }));
    db.setConversationReview(gid, true);
    final form = call('review_proposal', {'proposalId': p['proposalId']});
    expect(content(reply(form))['status'], 'applied');
    expect(db.load().beneficiaries.values.single.accounts, {main, other});
  });
  testWidgets('Review can combine and display the two account statement',
      (tester) async {
    tester.view.physicalSize = const Size(1340, 910);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    propose();
    final c = DesktopController(Vault.openAt(dir), null, () async => null);
    await tester.pumpWidget(PayaboDesktop(open: () => c));
    await tester.pumpAndSettle();
    Future<void> press(String text) async {
      final el = find.text(text).last;
      await tester.ensureVisible(el);
      await tester.tap(el);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await press('Review suggestion');
    await press('Combine with Partner');
    await press('APPROVE ALL');
    await press('Beneficiaries');
    expect(find.text('All linked banks · First + Second'), findsOneWidget);
    expect(find.text('£300.00'), findsWidgets);
    await press('Edit beneficiary');
    await press('CHOOSE CATEGORIES');
    await press('PREVIEW');
    await press('SAVE BENEFICIARY');
    expect(db.load().beneficiaries.values.single.accounts, {main, other});
    await tester.pumpWidget(const SizedBox());
  });
}
