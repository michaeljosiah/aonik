import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/accounts_view.dart';
import 'package:payabo_mobile/desktop/card_statement.dart';
import 'package:payabo_mobile/desktop/category_proposals.dart';
import 'package:payabo_mobile/desktop/desktop_controller.dart';
import 'package:payabo_mobile/desktop/forecast.dart';
import 'package:payabo_mobile/desktop/insights.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/portfolio.dart';
import 'package:payabo_mobile/desktop/position.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/tool_catalog.dart';
import 'package:payabo_mobile/desktop/tool_reports.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  final now = DateTime.utc(2026, 1, 31);
  late Workspace w;
  late String cash, card, loan;
  Insights data() => Insights(w, w.accounts.keys.toSet(), now);
  Portfolio book() => Portfolio(data());
  String post(int amount, {String name = 'Lender', DateTime? day}) {
    w.addManual(
        cash, StatementEntry(day ?? now, name, 'Payments', amount, false));
    return w.postings.keys.last;
  }

  setUp(() {
    w = Workspace();
    cash = w.addAccount('Everyday');
    card = w.addAccount('Card');
    loan = w.addAccount('Loan');
    w.configure(
        card,
        AccountProfile(AccountType.card,
            limit: 200000, rate: 2000, funding: cash));
    w.configure(
        loan,
        AccountProfile(AccountType.loan,
            original: 200000,
            rate: 1200,
            payment: 10000,
            due: DateTime.utc(2026, 2, 28),
            funding: cash));
    w.observe(cash, BalancePoint(now, 500000, 490000, 'Bank'));
    w.recordValue(loan, DateTime.utc(2026, 1), 100000);
  });
  BankStatement example({bool reverse = false, int closing = 0}) {
    final s = reverse ? '-' : '';
    final d = reverse ? '' : '-';
    final csv = StatementCsv.parse(
            'Date,Payee,Amount\n30/01/2026,Shop,${d}525.00\n31/01/2026,Refund,${s}25.00\n29/01/2026,Payment,${s}500.00')
        .read(const StatementColumns(0, 1, amount: 2));
    return cardStatement(w, card, csv,
        reverse: reverse,
        start: DateTime.utc(2026, 1),
        end: now,
        opening: 0,
        closing: closing,
        payments: {2});
  }

  test(
      'Legacy accounts stay cash, v7 preserves original identities, terms and validation',
      () {
    final legacy = Workspace();
    final id = legacy.addAccount('Old');
    legacy.addManual(id, StatementEntry(now, 'Coffee', 'Food', -260, false));
    final old = legacy.toJson()
      ..remove('profiles')
      ..remove('repayments');
    for (final v in [2, 3, 4, 5, 6]) {
      final prior = Workspace.read({...old, 'version': v});
      expect(prior.profile(id).type, AccountType.current);
      prior.configure(
          id, const AccountProfile(AccountType.savings, share: 5000));
      expect(prior.copy().postings.keys, legacy.postings.keys);
      expect(prior.toJson()['version'], 7);
    }
    expect(w.copy().profile(loan).funding, cash);
    expect(() => w.configure(cash, const AccountProfile(AccountType.loan)),
        throwsFormatException);
    expect(
        () =>
            w.configure(loan, AccountProfile(AccountType.loan, funding: card)),
        throwsFormatException);
    expect(
        () => w.configure(
            loan, const AccountProfile(AccountType.loan, share: 10001)),
        throwsFormatException);
    expect(
        () =>
            w.configure(card, const AccountProfile(AccountType.card, limit: 0)),
        throwsFormatException);
    expect(w.profile(loan).funding, cash);
  });
  for (final reverse in [true, false]) {
    test(
        'Card CSV sign convention $reverse, reconciled closing balance, refunds, duplicates and payment',
        () {
      expect(
          () => example(reverse: reverse, closing: 1), throwsFormatException);
      final input = example(reverse: reverse);
      saveCardStatement(w, card, input);
      expect(() => saveCardStatement(w, card, input), throwsFormatException);
      final id = post(-50000);
      final e = w.view(w.postings[id]!);
      final match = w.cardMatches(card, e).single;
      expect(() => w.reconcile(card, id), throwsFormatException);
      w.reconcile(card, id, credit: match.id);
      w = w.copy();
      expect(data().spend.outgoing, 52500);
      expect(data().spend.refunds, 2500);
      expect(data().income, 0);
      expect(data().spend.net, -50000);
      expect(book().details(card)['availableCredit'], 200000);
      expect(book().position.opening, 490000);
      expect(w.repayments[id]!.credit, match.id);
      expect(() => w.reconcile(card, post(-50000), credit: match.id),
          throwsFormatException);
      w.undoRepayment(id);
      expect(w.view(w.postings[id]!).transfer, false);
    });
  }
  test(
      'Missing card evidence can be completed later, duplicate candidates require an explicit decision',
      () {
    final id = post(-50000);
    w.reconcile(card, id);
    expect(w.repayments[id]!.credit, isNull);
    saveCardStatement(w, card, example());
    w.addManual(
        card, StatementEntry(now, 'Other payment', 'Payment', 50000, true));
    final matches = w.cardMatches(card, w.postings[id]!.original);
    expect(matches, hasLength(2));
    w.reconcile(card, id, credit: matches.last.id);
    expect(w.repayments[id]!.current(w), true);
    w.postings[matches.last.id]!.status = 'reversed';
    expect(w.repayments[id]!.current(w), false);
    expect(w.view(w.postings[id]!).transfer, false);
  });
  test(
      'Only interest and fees count, original bank evidence and observations survive',
      () {
    final id = post(-10000);
    expect(() => w.reconcile(loan, id, fees: 10001), throwsFormatException);
    w.reconcile(loan, id, interest: 1000, fees: 100, estimated: true);
    w = w.copy();
    expect(w.postings[id]!.original.pence, -10000);
    expect(data().spend.outgoing, 1100);
    expect(data().transaction(data().rows.first)['bankAmount'], -10000);
    expect(book().estimatedOutstanding(loan), 91100);
    expect(book().position.point(loan)!.cleared, -100000);
    w.recordValue(loan, now, 91000);
    expect(book().estimatedOutstanding(loan), 91000);
    expect(() => w.reconcile(loan, id), throwsFormatException);
    w.undoRepayment(id);
    expect(data().spend.outgoing, 10000);
  });
  test('Reject held, pending and refund matches', () {
    final id = post(-50000);
    final p = w.postings[id]!;
    for (final kind in ['held', 'refund', 'transfer']) {
      p.kind = kind;
      expect(() => w.reconcile(loan, id), throwsFormatException);
    }
    p.kind = null;
    p.status = 'pending';
    expect(() => w.reconcile(card, id), throwsFormatException);
  });
  test(
      'Ownership, linked property, LTV, family loan and historical missing values',
      () {
    final property = w.addAccount('Home');
    w.configure(
        property, const AccountProfile(AccountType.property, share: 5000));
    w.recordValue(property, now, 40000000);
    w.configure(loan,
        AccountProfile(AccountType.mortgage, share: 5000, property: property));
    w.recordValue(loan, now, 20000000);
    w.recordValue(card, now, 50000);
    final owed = w.addAccount('Receivable');
    w.configure(owed, AccountProfile(AccountType.receivable, funding: cash));
    w.recordValue(owed, DateTime.utc(2026, 1), 50000);
    w.reconcile(owed, post(20000));
    expect(data().income, 0);
    expect(book().estimatedOutstanding(owed), 30000);
    expect(book().details(property)['equity'], 20000000);
    expect(book().details(property)['ltvBps'], 5000);
    expect(book().details(card)['utilisationBps'], 2500);
    for (final type in [AccountType.pension, AccountType.investment]) {
      final id = w.addAccount(type.label);
      w.configure(id, AccountProfile(type, share: 0));
      w.recordValue(id, now, 999999);
    }
    expect(book().history().last['netWorth'], 10500000);
    expect(book().history().first['netWorth'], isNull);
    w.recordValue(property, DateTime.utc(2026, 2), 90000000);
    expect(book().history().last['netWorth'], 10500000);
    expect(Position(data()).opening, 490000);
  });
  test(
      'Schedule counts debt once, excludes credit capacity, clamps month ends and applies rate expiry',
      () {
    w.recordValue(card, now, 0);
    w.configure(
        loan,
        AccountProfile(AccountType.loan,
            funding: cash,
            rate: 1200,
            promoRate: 0,
            promoEnd: DateTime.utc(2026, 2, 28),
            payment: 10000,
            due: DateTime.utc(2026, 1, 31)));
    final s = book().simulate(loan, extra: 5000);
    final schedule = s['baseline']['schedule'] as List;
    expect(schedule[0]['interest'], 0);
    expect(schedule[1]['day'], '2026-02-28');
    expect(schedule[2]['day'], '2026-03-31');
    expect(schedule[2]['interest'], 800);
    expect(s['monthsSaved'], greaterThan(0));
    expect(s['interestSaved'], greaterThan(0));
    final f = Forecast(data(), days: 31, dailyOverride: 0).report;
    expect(f['bills'], 20000);
    expect(f['closing'], 470000);
    expect(book().simulate(loan, payment: 100)['baseline']['status'],
        'insufficientPayment');
  });
  test('Zero interest final instalment, no persisted simulation, bounds', () {
    w.configure(loan, const AccountProfile(AccountType.loan, rate: 0));
    final before = jsonEncode(w.toJson());
    final s = book().simulate(loan, payment: 30000, extra: 20000);
    expect(s['baseline']['schedule'].last['amount'], 10000);
    expect(s['monthsSaved'], 2);
    expect(book().simulate(loan, payment: 1)['baseline']['status'], 'horizon');
    expect(() => book().simulate(loan, payment: 0), throwsFormatException);
    expect(jsonEncode(w.toJson()), before);
  });

  test('Profile and matching tools respect shared accounts and planning', () {
    final other = w.addAccount('Private');
    w.configure(other, const AccountProfile(AccountType.property));
    w.configure(
        loan,
        AccountProfile(AccountType.mortgage,
            property: other, funding: cash, rate: 600));
    post(-10000);
    final grant = <String, dynamic>{
      'version': 2,
      'accounts': [loan],
      'details': true,
      'patterns': true,
      'balances': true,
      'planning': true,
      'categorisation': true
    };
    final reports = ToolReports(w, grant, now);
    Json run(String name, Json args) =>
        reports.run(toolsByName['payabo_$name']!, args);
    final report = jsonEncode(run('get_account_profiles', {}));
    expect(report, isNot(contains(other)));
    expect(report, isNot(contains(cash)));
    expect(
        () => run('simulate_debt_payoff', {'targetId': card, 'payment': 100}),
        throwsFormatException);
    expect(() => run('get_net_worth_history', {}), throwsFormatException);
    expect(
        run('find_repayment_matches', {'targetId': loan})['records'], isEmpty);
    final proposal = toolsByName['payabo_propose_repayments']!;
    expect(
        () => CategoryPlan.prepare(w, grant, proposal, {
              'repayments': [
                {
                  'targetId': loan,
                  'transactionId': w.postings.keys.first,
                  'interest': 0,
                  'fees': 0,
                  'allocationBasis': 'statement'
                }
              ]
            }),
        throwsFormatException);
    expect(
        () => proposal.check({
              'repayments': [
                {'targetId': loan, 'transactionId': 'x', 'fees': -1}
              ]
            }),
        throwsFormatException);
    expect(
        () => proposal.check({
              'repayments': [
                {'targetId': loan, 'transactionId': 'x', 'approve': 'yes'}
              ]
            }),
        throwsFormatException);
  });
  test(
      'Bank statement closing values contribute to history, never available cash',
      () {
    final bank = w.addAccount('Statement only');
    w.batches.add(
        {'account': bank, 'periodEnd': '2026-01-31', 'closingPence': 52100});
    final p = Position(Insights(w, {bank}, now));
    expect(p.point(bank)!.cleared, 52100);
    expect(p.opening, isNull);
    expect(Position(Insights(w, {bank}, DateTime.utc(2026, 1, 30))).point(bank),
        isNull);
    w.observe(bank, BalancePoint(now, 53400, 53000, 'Bank'));
    expect(p.history(bank).length, 1);
    expect(p.opening, 53000);
  });
  test('Manual values cannot replace a reconciled card closing amount', () {
    saveCardStatement(w, card, example());
    expect(() => w.recordValue(card, now, 45000), throwsFormatException);
    expect(book().details(card)['ownedBalance'], 0);
  });
  test('Beneficiary reserve is deducted once after personal ownership', () {
    w.recordValue(card, now, 0);
    Beneficiary('person', cash, 'Family', ['Family rent'],
            start: DateTime.utc(2026, 1), opening: 17500, reserve: true)
        .save(w);
    final p = book().history().last;
    expect(p['heldReserve'], 17500);
    expect(p['netWorth'], 382500);
    expect(
        Forecast(data(), days: 7, dailyOverride: 0).report['opening'], 472500);
  });
  test(
      'Bill calendar and forecast include the funded obligation once and respect scope',
      () {
    w.recordValue(card, now, 0);
    final d = data();
    expect(Forecast(d, days: 30, dailyOverride: 0).report['bills'], 10000);
    final reports = ToolReports(
        w,
        {
          'version': 2,
          'accounts': [cash, card, loan],
          'patterns': true,
          'balances': true
        },
        now);
    final calendar = toolsByName['payabo_get_bill_calendar']!;
    final rows = reports.run(calendar, {'days': 30})['records'] as List;
    expect(rows.single['bills'], 10000);
    expect(rows.single['day'], '2026-02-28');
    for (final g in [
      {
        'version': 2,
        'accounts': [cash, card, loan],
        'patterns': true
      },
      {
        'version': 2,
        'accounts': [cash],
        'patterns': true,
        'balances': true
      }
    ]) {
      final r = ToolReports(w, g, now);
      expect(r.run(calendar, {'days': 30})['records'], isEmpty);
      expect(
          r.run(toolsByName['payabo_forecast_cashflow']!,
              {'days': 30, 'dailyCost': 0})['bills'],
          0);
    }
  });
  test('Adjacent statements and split column card CSV require exact continuity',
      () {
    saveCardStatement(w, card, example());
    final csv = StatementCsv.parse(
            'Day,Shop,Debit,Credit\n02/02/2026,Book,9.00,\n03/02/2026,Refund,,2.00')
        .read(const StatementColumns(0, 1, debit: 2, credit: 3));
    BankStatement feb(int opening) => cardStatement(w, card, csv,
        reverse: false,
        start: DateTime.utc(2026, 2),
        end: DateTime.utc(2026, 2, 28),
        opening: opening,
        closing: opening + 700,
        payments: {});
    expect(() => saveCardStatement(w, card, feb(1)), throwsFormatException);
    saveCardStatement(w, card, feb(0));
    expect(w.balances[card]!.first.cleared, -700);
    expect(book().position.point(card)!.cleared, 0);
  });
  test(
      'Matched regular repayments do not repeat as everyday or scheduled spending',
      () {
    final anchor = DateTime.utc(2026, 1, 28);
    for (final m in [10, 11, 12]) {
      post(-10000, day: DateTime.utc(2025, m, 28));
    }
    final id = post(-10000, day: anchor);
    w.configure(
        loan,
        AccountProfile(AccountType.loan,
            funding: cash, rate: 0, payment: 10000, due: anchor));
    w.reconcile(loan, id, interest: 500);
    expect(book().upcoming(DateTime.utc(2026, 2, 28)), hasLength(1));
    expect(Forecast(data(), days: 30, dailyOverride: 0).report['bills'], 10000);
    expect(matchesEntry(w.view(w.postings[id]!), {'minAmount': 10000}), true);
    expect(w.view(w.postings[id]!).postedPence, -10000);
  });
  if (!Platform.isWindows) return;
  test('Sharing a statement account preserves abilities and other scopes', () {
    final dir = Directory.systemTemp.createTempSync('payabo-share-statement-');
    final db = Vault.openAt(dir);
    addTearDown(() {
      db.close();
      dir.deleteSync(recursive: true);
    });
    db.load();
    final bank = w.addAccount('Statement bank');
    final other = w.addAccount('Separate');
    w.batches.add({
      'account': bank,
      'statementAccount': 'example',
      'periodEnd': '2026-01-30',
      'closingPence': -500
    });
    db.save(w);
    pairClient(db, 'First', cash,
        details: true, patterns: true, balances: true);
    final before = db.grants.single;
    final id = before['id'] as String;
    for (final invalid in [other, card, loan, 'missing']) {
      expect(
          () => db.includeStatementAccount(id, invalid), throwsFormatException);
      expect(db.grants.single, before);
    }
    db.includeStatementAccount(id, bank);
    expect(db.grants.single, {
      ...before,
      'accounts': [cash, bank]
    });
    expect(db.audit.first['decision'], 'Added statement account');
    expect(() => db.includeStatementAccount(id, bank), throwsFormatException);
  });
  test('Property sharing adds only approved assets and preserves permissions',
      () {
    final dir = Directory.systemTemp.createTempSync('payabo-share-property-');
    final db = Vault.openAt(dir);
    addTearDown(() {
      db.close();
      dir.deleteSync(recursive: true);
    });
    db.load();
    final home = w.addAccount('Residential asset');
    final flat = w.addAccount('Let asset');
    for (final asset in [home, flat, w.addAccount('Other property')]) {
      w.configure(asset, const AccountProfile(AccountType.property));
    }
    db.save(w);
    pairClient(db, 'First', cash,
        details: true, patterns: true, balances: true);
    final before = db.grants.single;
    final id = before['id'] as String;
    for (final invalid in [card, loan, cash, 'missing']) {
      expect(() => db.includeProperties(id, {home, invalid}),
          throwsFormatException);
      expect(db.grants.single, before);
    }
    db.includeProperties(id, {home, flat});
    expect(db.grants.single, {
      ...before,
      'accounts': [cash, home, flat]
    });
    expect(db.audit.first['decision'], 'Added property accounts');
    expect(() => db.includeProperties(id, {flat}), throwsFormatException);
  });

  test('Explicit loan sharing is atomic and excludes unrelated accounts', () {
    final dir = Directory.systemTemp.createTempSync('payabo-share-loans-');
    final db = Vault.openAt(dir);
    addTearDown(() {
      db.close();
      dir.deleteSync(recursive: true);
    });
    db.load();
    final home = w.addAccount('Home');
    final flat = w.addAccount('Flat');
    final separate = w.addAccount('Separate bank');
    w.configure(home, const AccountProfile(AccountType.mortgage));
    w.configure(flat, const AccountProfile(AccountType.rentalMortgage));
    db.save(w);
    pairClient(db, 'First', cash,
        details: true, patterns: true, balances: true);
    final before = db.grants.single;
    final id = before['id'] as String;
    for (final invalid in [card, cash, separate, 'missing']) {
      expect(() => db.includeLoans(id, {home, invalid}), throwsFormatException);
      expect(db.grants.single, before);
    }
    db.includeLoans(id, {home, flat, loan});
    expect(db.grants.single, {
      ...before,
      'accounts': [cash, home, flat, loan]
    });
    expect(db.audit.first['decision'], 'Added borrowing accounts');
    expect(() => db.includeLoans(id, {loan}), throwsFormatException);
  });
  test('Sharing one card preserves capabilities, other grants and scope', () {
    final dir = Directory.systemTemp.createTempSync('payabo-share-card-');
    final db = Vault.openAt(dir);
    addTearDown(() {
      db.close();
      dir.deleteSync(recursive: true);
    });
    db.load();
    db.save(w);
    pairClient(db, 'First', cash,
        details: true, patterns: true, balances: true);
    final first = db.grants.single;
    final gid = first['id'] as String;
    pairClient(db, 'Other', cash, details: true, patterns: true);
    Json other() => db.grants.singleWhere((g) => g['client'] == 'Other');
    final before = other();
    expect(() => db.includeMonzo(gid, card), throwsFormatException);
    expect(() => db.includeCreditCard(gid, loan), throwsFormatException);
    expect(() => db.includeCreditCard(gid, 'missing'), throwsFormatException);
    db.includeCreditCard(gid, card);
    expect(db.grants.singleWhere((g) => g['id'] == gid), {
      ...first,
      'accounts': [cash, card]
    });
    expect(other(), before);
    expect(db.audit.first['decision'], 'Added credit card');
    expect(() => db.includeCreditCard(gid, card), throwsFormatException);
  });
  test('Encrypted backup roundtrip retains v7 balances, ownership and splits',
      () async {
    final id = post(-10000);
    w.reconcile(loan, id, interest: 700);
    w.configure(cash, const AccountProfile(AccountType.current, share: 4500));
    saveCardStatement(w, card, example());
    final result = await PortableBackup.create(w);
    final reloaded = await PortableBackup.read(result.bytes, result.key);
    expect(reloaded.repayments[id]!.principal, 9300);
    expect(reloaded.profile(cash).share, 4500);
    expect(reloaded.balances[card]!.first.cleared, 0);
    expect(reloaded.view(reloaded.postings[id]!).postedPence, -10000);
    expect(reloaded.accounts.keys, w.accounts.keys);
  });
  testWidgets(
      'Review card CSV then link one payment without duplicating spending',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('payabo-card-ui-');
    final vault = Vault.openAt(dir);
    addTearDown(() {
      vault.close();
      dir.deleteSync(recursive: true);
    });
    final c = DesktopController(
        vault,
        null,
        () async => StatementCsv.parse(
            'Date,Payee,Amount\n30/01/2026,Shop,-500.00\n31/01/2026,Payment,500.00'));
    final id = post(-50000);
    vault.load();
    vault.save(w);
    c.load();
    tester.view.physicalSize = const Size(1100, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ListenableBuilder(
                listenable: c,
                builder: (_, child) =>
                    ListView(children: [AccountsView(c)])))));
    Future<void> tap(Finder element) async {
      expect(element, findsWidgets);
      await tester.ensureVisible(element.first);
      await tester.pumpAndSettle();
      await tester.tap(element.first);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Card'));
    await tap(find.text('Import card CSV'));
    await tap(find.text('PREVIEW'));
    await tester.enterText(find.byType(TextFormField).at(2), '0');
    await tester.enterText(find.byType(TextFormField).at(3), '0');
    await tap(find.text('CHECK CREDITS'));
    await tap(find.byType(CheckboxListTile));
    await tap(find.text('Preview'));
    expect(vault.load().batches, isEmpty);
    await tap(find.text('IMPORT TRANSACTIONS'));
    expect(vault.load().batches.single['count'], 2);
    await tap(find.text('Match repayment'));
    await tap(find.textContaining('Lender ·'));
    await tap(find.text('CONTINUE'));
    expect(vault.load().repayments, isEmpty);
    await tap(find.text('SAVE'));
    final saved = vault.load();
    expect(saved.repayments[id]!.credit, isNotNull);
    expect(Spending(saved.entries(null)).outgoing, 50000);
    await tester.pumpWidget(const SizedBox());
  });

  test(
      'One protected decision for a mixed batch, stale evidence rejected and approval consumed',
      () {
    final dir = Directory.systemTemp.createTempSync('payabo-portfolio-');
    final vault = Vault.openAt(dir);
    addTearDown(() {
      vault.close();
      dir.deleteSync(recursive: true);
    });
    final id = post(-10000),
        cc = post(-50000),
        device = post(-6000, name: 'Mobile');
    saveCardStatement(w, card, example());
    vault.load();
    vault.save(w);
    final key = pairClient(vault, 'Fixture', cash,
        details: true,
        patterns: true,
        balances: true,
        allAccounts: true,
        planning: true);
    final grantId = vault.grants.single['id'] as String;
    vault.setCategorisation(grantId, true);
    final agent = LocalAgent(vault, key, clock: () => now);
    agent.handle({'jsonrpc': '2.0', 'method': 'initialize', 'id': 1});
    agent.handle({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
    Json request(String name, Json args) => agent.handle({
          'jsonrpc': '2.0',
          'id': 2,
          'method': 'tools/call',
          'params': {'name': 'payabo_$name', 'arguments': args}
        })!;
    final rows = [
      {
        'targetId': loan,
        'transactionId': device,
        'interest': 0,
        'fees': 0,
        'principal': 4000,
        'expenseParts': [
          {'category': 'Bills › Mobile airtime', 'pence': 2000}
        ],
        'allocationBasis': 'statement'
      },
      {
        'targetId': loan,
        'transactionId': id,
        'interest': 100,
        'fees': 50,
        'allocationBasis': 'statement'
      },
      {
        'targetId': card,
        'transactionId': cc,
        'creditId': w.cardMatches(card, w.postings[cc]!.original).single.id
      }
    ];
    expect(
        request('propose_repayments', {
          'repayments': [rows.first, rows.first]
        }),
        contains('error'));
    final reply = request('propose_repayments', {'repayments': rows});
    expect(reply, contains('result'));
    expect(vault.load().repayments, isEmpty);
    final grant = vault.grants.single;
    final batch = (grant['proposals'] as List).single as Json;
    final stale = w.copy();
    stale.postings[id]!.override = 'Changed';
    expect(
        () => CategoryPlan.review(stale, grant, batch), throwsFormatException);
    final plan = CategoryPlan.review(vault.load(), grant, batch);
    expect(plan.count, 3);
    vault.save(plan.next, approval: batch);
    expect(vault.load().repayments.length, 3);
    expect(vault.load().repayments[device]!.principal, 4000);
    expect((vault.grants.single['proposals'] as List), isEmpty);
    expect(() => CategoryPlan.review(vault.load(), grant, batch),
        throwsFormatException);
    expect(request('list_repayments', {}), contains('result'));
  });
  testWidgets(
      'Accounts opens credit details, saves terms, shows scenario and supports a narrow layout',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('payabo-types-');
    final vault = Vault.openAt(dir);
    final c = DesktopController(vault, null, () async => null);
    addTearDown(() {
      vault.close();
      dir.deleteSync(recursive: true);
    });
    w.recordValue(card, now, 25000);
    vault.load();
    vault.save(w);
    c.load();
    tester.view.physicalSize = const Size(740, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ListenableBuilder(
                listenable: c,
                builder: (_, child) =>
                    ListView(children: [AccountsView(c)])))));
    Future<void> press(String name) async {
      final f = find.text(name).first;
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await press('Card');
    expect(find.textContaining('Available credit'), findsOneWidget);
    await press('Edit terms');
    await tester.enterText(find.byType(TextFormField).first, 'Test card');
    await press('SAVE');
    expect(vault.load().profile(card).provider, 'Test card');
    await press('Simulate payoff');
    await tester.enterText(find.byType(TextFormField).first, '100');
    await press('COMPARE');
    expect(find.textContaining('Estimated payoff'), findsOneWidget);
    await press('Close');
    tester.view.physicalSize = const Size(440, 780);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
