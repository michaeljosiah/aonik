import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/insight_snapshot.dart';
import 'package:payabo_mobile/desktop/insight_tools.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/tool_catalog.dart';
import 'package:payabo_mobile/desktop/tool_reports.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  test(
      'A pinned report share cannot expose transaction rows or other account tools',
      () {
    final dir = Directory.systemTemp.createTempSync('summary-scope-');
    final db = Vault.openAt(dir);
    addTearDown(() {
      db.close();
      dir.deleteSync(recursive: true);
    });
    final day = calendarDay(DateTime.now());
    final w = db.load(),
        first = w.addAccount('Primary'),
        other = w.addAccount('Private');
    w.addManual(first, StatementEntry(day, 'Cafe', 'Dining', -100, false));
    w.addManual(
        other, StatementEntry(day, 'Secret merchant', 'Food', -250, false));
    w.budgets['Food'] = 200;
    db.save(w);
    pairClient(db, 'Agent', first, details: true, patterns: true);
    pairClient(db, 'Other', first, details: true, patterns: true);
    final grant = db.grants.firstWhere((g) => g['client'] == 'Agent');
    final reports = ToolReports(w, grant, day);
    final book = db.insights;
    final s = book.latest(null, monthOf(day))!;
    final f = reportFinding(s)!;
    final config = <String, dynamic>{
      'agent': grant['id'],
      'minimum': 2500,
      'percent': 20,
      'details': true,
      'drafts': true
    };
    book.configure(config);
    expect(() => book.share(db, reports, s, f, day), throwsFormatException);
    book.configure({...config, 'summaryScope': summaryScope(grant, w)});
    final share = book.share(db, reports, s, f, day);
    final reader = InsightTools(db, reports, day);
    final tool = toolsByName['payabo_get_insight_evidence']!;
    final args = <String, dynamic>{
      'shareId': share['id'],
      'revisionToken': share['token']
    };
    final result = reader.run(tool, args);
    expect(result['metrics']['net'], -350);
    expect(result['metrics']['over'], 50);
    expect(result['transactionDetails'], false);
    expect(result['records'], isEmpty);
    expect(jsonEncode(result), isNot(contains('Secret merchant')));
    expect(reports.accounts, {first});
    expect(reports.canUse(toolsByName['payabo_get_budget_status']!), false);
    final stranger = ToolReports(
        w, db.grants.firstWhere((g) => g['client'] == 'Other'), day);
    expect(eligibleFinding(stranger, f, settings: book.settings), false);
    expect(() => InsightTools(db, stranger, day).run(tool, args),
        throwsFormatException);
    final third = w.copy()..addAccount('New');
    expect(
        eligibleFinding(ToolReports(third, grant, day), f,
            settings: book.settings),
        false);
    final submit = toolsByName['payabo_submit_insight_commentary']!;
    reader.run(submit, {
      ...args,
      'requestId': 'example',
      'commentary': 'Net flow was {net}.',
      'citations': ['net']
    });
    final updated = db.insights;
    updated.decide(db, updated.drafts.single, true);
    expect(db.insights.drafts.single['status'], 'Kept');
    updated.configure(config);
    db.storeInsights(updated, 'Settings updated');
    expect(() => InsightTools(db, reports, day).run(tool, args),
        throwsFormatException);
    expect(db.insights.portable['settings'], isNot(contains('summaryScope')));
  });
}
