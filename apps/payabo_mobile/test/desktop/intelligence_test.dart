import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/bank_feeds.dart';
import 'package:payabo_mobile/desktop/forecast.dart';
import 'package:payabo_mobile/desktop/insights.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/moneybox_statement.dart';
import 'package:payabo_mobile/desktop/owner_sync.dart';
import 'package:payabo_mobile/desktop/position.dart';
import 'package:payabo_mobile/desktop/recurrence.dart';
import 'package:payabo_mobile/desktop/starling_owner.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/tool_catalog.dart';
import 'package:payabo_mobile/desktop/tool_reports.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

final today = DateTime.utc(2026, 12, 23);
Workspace sample() {
  final w = Workspace();
  final id = w.addAccount('Main');
  for (final m in [8, 9, 10, 11]) {
    w.addManual(
        id,
        StatementEntry(
            DateTime.utc(2026, m, 28), 'Work', 'Salary', 200000, false));
    w.addManual(
        id,
        StatementEntry(DateTime.utc(2026, m, 25), 'Music club', 'Subscriptions',
            m == 11 ? -1500 : -1200, false));
    w.addManual(
        id,
        StatementEntry(
            DateTime.utc(2026, m, 12), 'Coffee', 'Food', -400, false));
  }
  w.addManual(id, StatementEntry(today, 'Coffee', 'Food', -1800, false));
  w.addManual(
      id, StatementEntry(today, 'Shop', 'Shopping', 5000, false, refund: true));
  w.addManual(id, StatementEntry(today, 'Spaces', 'Savings', 10000, true));
  for (var i = 0; i < 2; i++) {
    w.addManual(id, StatementEntry(today, 'Tea', 'Food', -200, false));
  }
  w.observe(id, BalancePoint(today, 50000, 48000, 'Manual'));
  w.valueItem('bike', Valuation('Bike', 75000, false, today));
  w.valueItem('loan', Valuation('Loan', 20000, true, today));
  w.budgets['Food'] = 10000;
  w.goals['Trip'] = (target: 25000, saved: 10000);
  return w;
}

Insights view(Workspace w) => Insights(w, w.accounts.keys.toSet(), today);

Vault temporary() {
  final folder = Directory.systemTemp.createTempSync('payabo-eval-');
  addTearDown(() => folder.deleteSync(recursive: true));
  final vault = Vault.openAt(folder);
  addTearDown(vault.close);
  vault.load();
  return vault;
}

void main() {
  test(
      'Older workspaces, valuation changes, incomplete accounts, overdrafts, restore',
      () async {
    final old = sample().toJson()
      ..remove('balances')
      ..remove('valuations')
      ..['version'] = 2;
    final w = Workspace.read(old);
    expect(w.balances, isEmpty);
    final main = w.accounts.keys.single;
    w.observe(main, BalancePoint(today, -2500, -2500, 'Manual'));
    w.observe(main, BalancePoint(today, -2600, -2600, 'Manual'));
    w.valueItem('bike', Valuation('Bike', 9000, false, today));
    w.valueItem('bike', Valuation('Bike', 8000, false, today));
    w.valueItem('debt', Valuation('Loan', 1000, true, today));
    expect(() => w.valueItem('x', Valuation('Loan', 10, true, today)),
        throwsFormatException);
    expect(Position(view(w)).report(includeItems: true)['netWorth'], 4400);
    w.addAccount('Missing');
    final backup = await PortableBackup.create(w);
    final restored = await PortableBackup.read(backup.bytes, backup.key);
    final report = Position(view(restored)).report(includeItems: true);
    expect(report['netWorth'], isNull);
    expect(report['recordedNet'], 4400);
    expect(restored.balances[main], hasLength(1));
    expect(report['available'], isNull);
  });
  test(
      'Transaction evidence, recurring income, category pattern and bill change',
      () {
    final data = view(sample());
    expect(data.income, 800000);
    expect(data.spend.refunds, 5000);
    expect(data.stability['meanDeviationPercent'], 0);
    expect(data.merchant(' COFFEE ')['spending'], 3400);
    expect(data.duplicates.single['matches'], 2);
    expect(data.unusual.single['typical'], 400);
    expect(data.unusual.single['amount'], -1800);
    expect(data.patterns['weekday'], isNotEmpty);
    expect(data.opportunities.single['potential'], 300);
    final series = detectSeries(data);
    expect(series, hasLength(2));
    final bill = series.first;
    expect(bill.subscription, isTrue);
    expect(bill.report()['change'], 300);
    expect(bill.report()['next'], '2026-12-25');
    expect(series.last.incoming, isTrue);
    expect(series.last.confidence, 'higher');
    expect(
        detectSeries(
            Insights(data.workspace, data.accounts, DateTime.utc(2027, 2))),
        isEmpty);
  });
  test(
      'Cadences roll forward over leap days without drifting or combining accounts',
      () {
    final w = Workspace();
    final id = w.addAccount('First');
    for (final m in [11, 12, 13]) {
      w.addManual(
          id,
          StatementEntry(
              DateTime.utc(2023, m + 1, 0), 'Rent', 'Home', -90000, false));
    }
    final day = DateTime.utc(2024, 2, 1);
    for (final n in [0, 1, 2]) {
      for (final distance in [7, 14]) {
        w.addManual(
            id,
            StatementEntry(day.subtract(Duration(days: n * distance)),
                'Shop $distance', 'Food', -850, false));
      }
    }
    final second = w.addAccount('Other');
    w.addManual(second, StatementEntry(day, 'Rent', 'Home', -90000, false));
    final found = detectSeries(Insights(w, {id, second}, day));
    expect(found.map((s) => s.frequency),
        [Frequency.weekly, Frequency.fortnightly, Frequency.monthly]);
    expect(dateKey(found.last.due(1)), '2024-02-29');
    expect(dateKey(found.last.due(2)), '2024-03-31');
    expect(Frequency.quarterly.shift(day, 1, 1), DateTime.utc(2024, 5, 1));
    expect(Frequency.annual.shift(day, 1, 1), DateTime.utc(2025, 2, 1));
  });
  test(
      'Spending allowance uses the pre-payday low point and leaves original history intact',
      () {
    final w = sample();
    final before = jsonEncode(w);
    final baseline =
        Forecast(view(w), days: 7, reserve: 10000, dailyOverride: 100).report;
    expect(baseline['minimum'], 46100);
    expect(baseline['minimumDate'], '2026-12-27');
    expect(baseline['safeToSpend'], 36100);
    expect(baseline['closing'], 245800);
    final scenario = Forecast(view(w),
            days: 7,
            reserve: 10000,
            dailyOverride: 100,
            expense: 40000,
            expenseDay: today.add(const Duration(days: 2)))
        .report;
    expect(scenario['safeToSpend'], 0);
    expect(scenario['shortfall'], 3900);
    expect(scenario['closing'], 205800);
    expect(jsonEncode(w), before);
    expect(Forecast(view(w), days: 30).daily, greaterThan(0));
    w.balances.clear();
    expect(Forecast(view(w), days: 30).report['safeToSpend'], isNull);
    w.observe(
        w.accounts.keys.first,
        BalancePoint(
            today.subtract(const Duration(days: 3)), 40000, 40000, 'Manual'));
    expect(Forecast(view(w), days: 30).report['closing'], isNull);
    final empty = Workspace()..addAccount('Cash');
    expect(view(empty).savings['ratePercent'], isNull);
    expect(
        Forecast(view(empty), days: 30, openingOverride: 1000)
            .report['minimum'],
        isNull);
  });
  test(
      'Owner changes request GBP balances, honour cursor and guard disconnected or changed accounts',
      () async {
    final db = temporary();
    final w = db.load();
    final id = w.addAccount('Bank');
    var currency = 'GBP';
    var at = today;
    String? cursor;
    Future<List<BankFeed>> fetch(Map<String, DateTime> since) =>
        starlingChanges((route, q) async {
          if (route == 'accounts') {
            return {
              'accounts': [
                {
                  'accountUid': 'uid',
                  'currency': 'GBP',
                  'defaultCategory': 'main'
                }
              ]
            };
          }
          if (route == 'accounts/uid/balance') {
            return {
              'clearedBalance': {'currency': currency, 'minorUnits': 2000},
              'effectiveBalance': {'currency': currency, 'minorUnits': 1700}
            };
          }
          cursor = q['changesSince'];
          return {
            'feedItems': [
              {
                'feedItemUid': 'one',
                'status': 'SETTLED',
                'transactionTime': today.toIso8601String(),
                'direction': 'OUT',
                'amount': {'currency': 'GBP', 'minorUnits': 100}
              }
            ]
          };
        }, 'Starling Sandbox', at, includeBalance: true, since: since);
    final feed = (await fetch({})).single;
    db.save(reviewFeed(w, id, feed, today).next);
    at = at.add(const Duration(hours: 1));
    await syncOwner(db, 'Starling Sandbox', fetch);
    expect(cursor, today.subtract(const Duration(days: 2)).toIso8601String());
    expect(db.load().balances[id], hasLength(2));
    expect(db.load().postings, hasLength(1));
    currency = 'EUR';
    await expectLater(
        syncOwner(db, 'Starling Sandbox', fetch), throwsFormatException);
    expect(db.load().balances[id]!.first.available, 1700);
    currency = 'GBP';
    await expectLater(
        syncOwner(db, 'Starling Sandbox', (since) async {
          final other = db.load()..links.clear();
          db.save(other);
          return fetch(since);
        }),
        throwsFormatException);
    await expectLater(
        syncOwner(db, 'Starling Sandbox', fetch), throwsFormatException);
    expect(db.load().links, isEmpty);
  }, skip: !Platform.isWindows);
  test(
      'Agent evaluation exercises every registered tool, evidence, date validation and re-pairing',
      () {
    final db = temporary();
    final w = sample();
    final debt = w.addAccount('Settled loan');
    w.configure(debt,
        AccountProfile(AccountType.loan, rate: 0, payment: 100, due: today));
    w.recordValue(debt, today, 0);
    final investment = w.importMoneybox(MoneyboxStatement({
      'providerKey': 'synthetic-isa',
      'kind': 'Stocks & Shares ISA',
      'from': '2025-01-01',
      'to': '2025-12-31',
      'coverReconciled': true,
      'cashReconciled': true,
      'totals': {'opening': 0, 'closing': 0},
      'holdings': [],
      'transactions': [],
    }));
    db.save(w);
    final id = w.accounts.keys.first;
    final key = pairClient(db, 'Agent', id,
        allAccounts: true,
        details: true,
        patterns: true,
        balances: true,
        planning: true);
    final agent = LocalAgent(db, key, clock: () => today);
    agent.handle({'jsonrpc': '2.0', 'method': 'initialize', 'id': 1});
    agent.handle({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
    Json request(String name, Json args) => agent.handle({
          'jsonrpc': '2.0',
          'method': 'tools/call',
          'id': 2,
          'params': {'name': 'payabo_$name', 'arguments': args}
        })!;
    List<String> names() {
      final response =
          agent.handle({'jsonrpc': '2.0', 'method': 'tools/list', 'id': 3})!;
      return ((response['result'] as Json)['tools'] as List)
          .map((row) => row['name'] as String)
          .toList();
    }

    Json call(String name, Json args) {
      final response = request(name, args);
      expect(response, contains('result'), reason: name);
      return jsonDecode(response['result']['content'][0]['text'] as String)
          as Json;
    }

    const dates = {'from': '2026-08-01', 'to': '2026-12-31'};
    final input = {
      ...dates,
      'baselineFrom': '2026-04-01',
      'baselineTo': '2026-07-31',
      'month': '2026-12',
      'expense': 1000,
      'expenseDate': '2026-12-26',
      'merchant': 'Coffee',
      'accountId': investment,
      'id': w.postings.keys.first,
      'targetId': debt,
      'seriesId': detectSeries(view(w)).first.id,
      'goalTarget': 100000,
      'monthlyContribution': 10000,
      'goalStart': '2026-01-01',
      'goalDeadline': '2026-12-31',
      'reviewDate': '2026-03-01'
    };
    expect(names(), hasLength(46));
    expect(names(), isNot(contains('payabo_apply_local_edits')));
    const granted = {
      Access.details,
      Access.patterns,
      Access.balances,
      Access.planning,
    };
    final readTools = catalog.where((s) => s.needs.every(granted.contains));
    expect(names().toSet(), readTools.map((s) => s.name).toSet());
    for (final spec in readTools) {
      final args = {for (final field in spec.required) field: input[field]};
      expect(call(spec.code, args)['unit'], 'pence');
      expect(request(spec.code, {...args, 'sql': 'select'}), contains('error'));
    }
    final page = call('search_transactions', {
      ...dates,
      'direction': 'spending',
      'minAmount': 400,
      'maxAmount': 400,
      'merchant': 'coffee',
      'limit': 2
    });
    expect(page['nextCursor'], 2);
    final t = call('get_transaction', {'id': page['records'][0]['id']});
    expect(t['amount'], -400);
    expect(
        call('get_budget_status', {'month': '2026-12'})['records'][0]
            ['remaining'],
        7800);
    expect(call('get_net_worth', {})['netWorth'], 105000);
    expect(call('get_savings_goals', {})['records'][0]['gap'], 15000);
    expect(call('forecast_income', {'days': 7})['income'], 200000);
    expect(call('get_bill_calendar', {'days': 7})['records'][0]['bills'], 1500);
    expect(
        call('simulate_scenario', {
          'days': 7,
          'dailyCost': 100,
          'reserve': 10000,
          'expense': 40000,
          'expenseDate': '2026-12-25'
        })['shortfall'],
        3900);
    for (final args in [
      {'days': 366},
      {'days': true},
      {'days': -4},
      {'dailyCost': -1},
      {'days': 2.1}
    ]) {
      expect(request('forecast_balance', args), contains('error'));
    }
    expect(
        request('get_budget_status', {'month': '2026-00'}), contains('error'));
    expect(request('get_transaction', {'id': 'x'}), contains('error'));
    expect(request('pay_bill', {}), contains('error'));
    final newId = w.addAccount('Confidential');
    w.addManual(
        newId, StatementEntry(today, 'Private', 'Secret', -19000, false));
    db.save(w);
    expect(names(), isNot(contains('payabo_get_net_worth')));
    expect(
        request('get_budget_status', {'month': '2026-12'}), contains('error'));
    expect(request('get_transaction', {'id': w.postings.keys.last}),
        contains('error'));
    expect(request('search_transactions', {...dates, 'accountId': newId}),
        contains('error'));
    expect(
        jsonEncode(call('list_accounts', {})), isNot(contains('Confidential')));
    db.revoke(db.grants.first['id'] as String);
    expect(request('get_income_summary', dates), contains('error'));
  }, skip: !Platform.isWindows);
  test(
      'Summary, named, balance and legacy grants do not leak protected information',
      () {
    final w = sample(), id = w.accounts.keys.single;
    final legacy = ToolReports(w, {'account': id}, today);
    expect(catalog.where(legacy.canUse), hasLength(3));
    final named =
        ToolReports(w, {'account': id, 'patterns': true, 'version': 2}, today);
    final flow = named.run(toolsByName['payabo_forecast_cashflow']!, {});
    expect(flow['opening'], isNull);
    expect(flow['timeline'][0]['closing'], isNull);
    for (final name in [
      'get_account_balance',
      'get_net_worth',
      'get_payment_history',
      'get_transaction',
      'get_budget_status',
      'get_safe_to_spend'
    ]) {
      expect(named.canUse(toolsByName['payabo_$name']!), isFalse);
    }
  });
  test(
      'A stale window cannot grant access to an account the user has never seen',
      () {
    final folder = Directory.systemTemp.createTempSync('pairing-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final first = Vault.openAt(folder);
    addTearDown(first.close);
    final w = first.load();
    final id = w.addAccount('Main');
    first.save(w);
    final other = Vault.openAt(folder);
    addTearDown(other.close);
    final edited = other.load()..addAccount('Unseen');
    other.save(edited);
    expect(() => pairClient(first, 'Reader', id, allAccounts: true),
        throwsFormatException);
    expect(first.grants, isEmpty);
  }, skip: !Platform.isWindows);

  test(
      'Supplied six-month example reconciles with its merchant and bill evidence',
      () {
    final w = Workspace();
    final account = w.addAccount('Example');
    final sampleRows = parseStarlingCsv(
        File('docs/desktop/insights-example.csv').readAsStringSync());
    w.apply(w.preview(account, sampleRows));
    final d = view(w);
    expect(d.rows, hasLength(85));
    expect(d.spend.outgoing, 970714);
    expect(d.spend.net, 593036);
    expect(d.duplicates.single['merchant'], 'Park Café');
    expect(d.unusual.single['merchant'], 'The Orchard');
    expect(d.income, 1562500);
    final f = Forecast(d, days: 30, openingOverride: 251420);
    expect(f.report['bills'], 135298);
    expect(f.report['recurringIncome'], 312500);
    expect(f.report['closing'], 394632);
    expect(f.report['minimum'], 249154);
  });

  test('Income alone cannot establish a non-recurring spending baseline', () {
    final w = Workspace();
    final id = w.addAccount('Only income');
    for (final n in [0, 30, 60]) {
      w.addManual(
          id,
          StatementEntry(
              today.subtract(Duration(days: n)), 'PAY', 'Income', 5000, false));
    }
    final result = Forecast(view(w), days: 7, openingOverride: 5000);
    expect(result.report['safeToSpend'], isNull);
  });
}
