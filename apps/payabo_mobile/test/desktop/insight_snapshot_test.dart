import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/insight_snapshot.dart';
import 'package:payabo_mobile/desktop/insight_tools.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/tool_reports.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  final now = DateTime.utc(2026, 11, 30);
  test('Leap day, UK clock changes and month-end cutoffs use recorded dates',
      () {
    final w = Workspace(), id = w.addAccount('Calendar');
    final ends = [
      DateTime.utc(2024, 2, 29),
      DateTime.utc(2024, 3, 31),
      DateTime.utc(2024, 10, 31)
    ];
    for (final end in ends) {
      w.addManual(
          id,
          StatementEntry(end.add(const Duration(hours: 23)), 'Last day', 'Food',
              -250, false));
      w.addManual(
          id,
          StatementEntry(end.add(const Duration(days: 1)), 'Next month', 'Food',
              -500, false));
    }
    w.addManual(
        id,
        StatementEntry(DateTime.utc(2024, 10, 27, 1, 30), 'Clock change',
            'Food', -100, false));
    final calculator = InsightCalculator(w, null, now, {});
    expect(calculator.calculate(ends[0]).data['flow']['net'], -250);
    expect(calculator.calculate(ends[1]).data['flow']['net'], -750);
    expect(calculator.calculate(ends[2]).data['flow']['net'], -350);
    expect(() => calculator.calculate(DateTime.utc(2024, 2, 28)),
        throwsFormatException);
    expect(
        () => calculator.calculate(DateTime.utc(2027)), throwsFormatException);
  });
  test('Automatic close, repeat refresh and retrospective corrections', () {
    final dir = Directory.systemTemp.createTempSync('report-months-');
    final db = Vault.openAt(dir);
    addTearDown(() {
      db.close();
      dir.deleteSync(recursive: true);
    });
    final w = db.load(), id = w.addAccount('Personal');
    final today = calendarDay(DateTime.now());
    final end = DateTime.utc(today.year, today.month, 0);
    w.addManual(id, StatementEntry(end, 'Example', 'Dining', -700, false));
    db.save(w);
    final before = db.insights.latest(null, monthOf(end))!;
    expect(before['partial'], isFalse);
    expect(db.refreshInsights(w, manual: true, month: monthOf(end)), isTrue);
    expect(db.insights.snapshots.length, 2);
    w.postings.values.single.kind = 'transfer';
    db.save(w);
    final after = db.insights.latest(null, monthOf(end))!;
    expect(after['prior'], before['id']);
    expect(after['flow']['net'], 0);
    expect(before['flow']['net'], -700);
    final prefs = db.insights;
    prefs.configure({'minimum': 2500, 'percent': 20, 'auto': false});
    db.storeInsights(prefs, 'Disabled automatic refresh');
    w.postings.values.single.kind = null;
    db.save(w);
    expect(db.insights.latest(null, monthOf(end))!['id'], after['id']);
    expect(db.refreshInsights(w, manual: true, month: monthOf(end)), isTrue);
    expect(db.insights.latest(null, monthOf(end))!['flow']['net'], -700);
  });
  test('Thresholds, stable evidence, missing coverage and posted flow', () {
    final w = Workspace(), a = w.addAccount('A');
    for (var m = 8; m <= 11; m++) {
      w.addManual(
          a,
          StatementEntry(DateTime.utc(2026, m), 'Cafe', 'Dining',
              m == 11 ? -15000 : -12500, false));
    }
    w.links[a] = {'synced': now.toIso8601String()};
    w.addManual(a, StatementEntry(now, 'Job', 'Salary', 480000, false));
    w.addManual(a, StatementEntry(now, 'Route', 'Transfer', -90000, true));
    w.addManual(
        a, StatementEntry(now, 'Rent', 'Mum', 350000, false, held: true));
    w.addManual(
        a, StatementEntry(now, 'Rebate', 'Dining', 300, false, refund: true));
    w.addManual(
        a, StatementEntry(now, 'Withdrawal', 'Investments', 1800000, false));
    InsightSnapshot calc([Json prefs = const {}]) =>
        InsightCalculator(w, null, now, prefs).calculate(now);
    final s = calc();
    expect(s.data['flow']['net'], 465300);
    expect(s.data['position']['netWorth'], isNull);
    expect(s.findings.first['metrics']['increase'], 2500);
    final reversed = w.postings.entries.toList().reversed.toList();
    w.postings
      ..clear()
      ..addEntries(reversed);
    expect(calc().hash, s.hash);
    expect(calc({'minimum': 2501}).findings.length, 1);
    expect(calc({'percent': 21}).findings.length, 1);
    w.links.clear();
    expect(calc().findings.length, 1);
    expect(() => s.data['flow']['net'] = 0, throwsUnsupportedError);
  });
  test(
      'Linked reserve uses as-of space funds once and withholds a paused split',
      () {
    final w = Workspace(),
        a = w.addAccount('Main'),
        space = w.addAccount('Pot'),
        tax = w.addAccount('Tax');
    w.configure(tax, const AccountProfile(AccountType.tax));
    w.observe(tax, BalancePoint(now, -800000, null, 'Estimate'));
    w.observe(space, BalancePoint(now, 760000, 760000, 'Space'));
    w.observe(
        space, BalancePoint(DateTime.utc(2026, 12), 820000, 820000, 'Space'));
    w.goals['Project'] = (saved: 200000, target: 200000);
    w.goals['Tax'] = (saved: 620000, target: 800000);
    final split = <String, dynamic>{
      'first': 'Project',
      'firstTarget': 200000,
      'remainder': 'Tax',
      'remainderTarget': 800000,
      'space': space,
      'last': 820000
    };
    w.links[a] = {
      'spaceSync': <String, dynamic>{
        'enabled': true,
        'active': [space],
        'split': split
      }
    };
    InsightSnapshot calc() =>
        InsightCalculator(w, null, now, {}).calculate(now);
    expect(calc().findings.first['metrics']['gap'], 240000);
    expect(calc().data['position']['assets'], 760000);
    split['paused'] = true;
    expect(calc().findings, isEmpty);
  });
  test(
      'Protected journal, share boundaries, typed drafts, retry, revocation and supersession',
      () {
    final dir = Directory.systemTemp.createTempSync('insights-');
    final db = Vault.openAt(dir);
    addTearDown(() {
      db.close();
      dir.deleteSync(recursive: true);
    });
    final w = db.load(), a = w.addAccount('Main'), b = w.addAccount('Hidden');
    w.addManual(
        a, StatementEntry(now, 'Private merchant', 'Dining', -1250, false));
    w.addManual(
        b, StatementEntry(now, 'Hidden merchant', 'Medical', -8777, false));
    db.save(w);
    final key = pairClient(db, 'Agent', a, patterns: true, details: true);
    final other = pairClient(db, 'Other', b, patterns: true);
    final grant = db.grants.firstWhere((g) => g['client'] == 'Agent');
    final reports = ToolReports(w, grant, now);
    final initial = db.insights;
    initial.configure({
      'agent': grant['id'],
      'drafts': true,
      'details': false,
      'minimum': 2500,
      'percent': 20
    });
    db.storeInsights(initial, 'Settings');
    expect(() => db.storeInsights(InsightBook.empty(), 'Stale'),
        throwsFormatException);
    expect(
        db.refreshInsights(w,
            scope: a, month: '2026-11', manual: true, now: now),
        isTrue);
    final book = db.insights;
    final s = book.latest(a, '2026-11')!;
    final finding = records(s['findings']).single;
    final share = book.share(db, reports, s, finding, now);
    Json call(String token, String code, Json args, {DateTime? clock}) {
      final agent = LocalAgent(db, token, clock: () => clock ?? now);
      agent.handle({'jsonrpc': '2.0', 'id': 1, 'method': 'initialize'});
      agent.handle({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
      final response = agent.handle({
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/call',
        'params': {'name': 'payabo_$code', 'arguments': args}
      })!;
      if (response.containsKey('error')) return response;
      return jsonDecode(response['result']['content'][0]['text'] as String)
          as Json;
    }

    final read = <String, dynamic>{'shareId': share['id']};
    final result = call(key, 'get_insight_snapshot', read);
    expect(result['metrics']['net'], -1250);
    expect(jsonEncode(result), isNot(contains('8777')));
    expect(call(other, 'get_insight_snapshot', read), contains('error'));
    expect(
        call(key, 'get_insight_snapshot', read,
            clock: now.add(const Duration(days: 1))),
        contains('error'));
    read['revisionToken'] = result['revisionToken'];
    expect(call(key, 'get_insight_evidence', read)['records'], isEmpty);
    const submit = 'submit_insight_commentary';
    final draft = <String, dynamic>{
      ...read,
      'requestId': 'one',
      'citations': ['net'],
      'commentary': 'Net flow was {net}.'
    };
    for (final text in [
      'See https://example.com {net}',
      'Net {net} plus 50',
      '{amount}'
    ]) {
      expect(
          call(key, submit, {...draft, 'commentary': text}), contains('error'));
    }
    expect(call(key, submit, draft)['status'], 'received');
    expect(call(key, submit, draft)['status'], 'received');
    expect(call(key, submit, {...draft, 'commentary': 'Other {net}'}),
        contains('error'));
    final review = db.insights;
    review.decide(db, review.drafts.single, true);
    expect(db.insights.drafts.single['status'], 'Kept');
    w.addManual(a, StatementEntry(now, 'Cafe', 'Dining', -150, false));
    db.save(w);
    expect(call(key, submit, draft), contains('error'));
    expect(db.insights.current(s), isFalse);
    db.revoke(grant['id'] as String);
    expect(call(key, 'list_insight_snapshots', {}), contains('error'));
    db.save(Workspace(), revokeAll: true);
    expect(db.insights.snapshots, isEmpty);
  });
}
