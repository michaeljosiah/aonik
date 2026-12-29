import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:payabo_mobile/desktop/insight_snapshot.dart';
import 'package:payabo_mobile/desktop/insight_tools.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/tool_reports.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

/// Runs the compiled MCP over stdio with a temporary Windows profile.
/// The explicit local preview only computes aggregate figures in memory.
Future<void> main(List<String> args) async {
  final today = calendarDay(DateTime.now());
  if (args.length != 1) {
    throw const FormatException(
        'Choose the packaged MCP path or --local-preview.');
  }
  if (args.single == '--local-preview') {
    final db = Vault.local(create: false);
    try {
      final w = db.load();
      final calculator =
          InsightCalculator(w, null, today, db.insights.settings);
      for (final day in [DateTime.utc(today.year, today.month, 0), today]) {
        final s = calculator.calculate(day).data,
            flow = s['flow'] as Json,
            pos = s['position'] as Json;
        final excluded = (flow['excluded'] as Json)
            .values
            .cast<int>()
            .fold<int>(0, (sum, v) => sum + v);
        if (db.needsRefresh ||
            (flow['posted'] as int) - excluded != flow['net'] ||
            (flow['income'] as int) +
                    (flow['refunds'] as int) -
                    (flow['outflows'] as int) !=
                flow['net'] ||
            (pos['assets'] as int) - (pos['liabilities'] as int) !=
                pos['recordedNet']) {
          throw StateError('Inputs changed or reconciliation failed.');
        }
        stdout.writeln(jsonEncode({
          'through': s['through'],
          'unit': 'GBP pence',
          'accounts': w.accounts.length,
          'entries': flow['count'],
          'coverageWarnings': (s['warnings'] as List).length,
          'missingBalances': (pos['missingAccounts'] as List).length,
          'staleBalances': (pos['staleAccounts'] as List).length,
          'uncertain': flow['unknown'],
          'activityGaps': (flow['gaps'] as List).length,
          'income': flow['income'],
          'refunds': flow['refunds'],
          'outflows': flow['outflows'],
          'net': flow['net'],
          'count': records(s['findings']).length,
          'lastSync': [
            for (final link in w.links.values)
              if (link['synced'] != null) link['synced']
          ],
          'taxReserve': records(s['findings'])
              .where((f) => f['title'] == 'Tax reserve')
              .firstOrNull?['metrics']
        }));
      }
    } finally {
      db.close();
    }
    return;
  }
  final root = await Directory.systemTemp.createTemp('payabo-insights-smoke-');
  final vault = Vault.openAt(Directory('${root.path}/Payabo/Desktop'));
  try {
    final w = vault.load(), a = w.addAccount('Demo');
    w.addManual(
        a, StatementEntry(today, 'Synthetic purchase', 'Dining', -750, false));
    vault.save(w);
    final key = pairClient(vault, 'Test client', a, patterns: true);
    final grant = vault.grants.single;
    final book = vault.insights;
    book.configure(
        {'minimum': 2500, 'percent': 20, 'drafts': true, 'agent': grant['id']});
    final snapshot = book.latest(null, monthOf(today))!;
    book.share(vault, ToolReports(w, grant, today), snapshot,
        records(snapshot['findings']).single, DateTime.now());
    final p = await Process.start(args.single, [],
        environment: {'LOCALAPPDATA': root.path, 'PAYABO_MCP_KEY': key});
    final lines = StreamIterator(
        p.stdout.transform(utf8.decoder).transform(const LineSplitter()));
    var sequence = 0;
    Future<Json> send(String method, [Json? params]) async {
      p.stdin.writeln(jsonEncode({
        'jsonrpc': '2.0',
        'id': ++sequence,
        'method': method,
        'params': params ?? {}
      }));
      if (!await lines.moveNext().timeout(const Duration(seconds: 20))) {
        throw StateError('No reply');
      }
      return jsonDecode(lines.current) as Json;
    }

    Future<Json> call(String code, Json args) async {
      final response =
          await send('tools/call', {'name': 'payabo_$code', 'arguments': args});
      if (response.containsKey('error')) return response;
      return jsonDecode(response['result']['content'][0]['text'] as String)
          as Json;
    }

    try {
      await send('initialize');
      p.stdin.writeln(jsonEncode(
          {'jsonrpc': '2.0', 'method': 'notifications/initialized'}));
      final result = await call('list_insight_snapshots', {});
      final id = records(result['records']).single['shareId'];
      final finding = await call('get_insight_snapshot', {'shareId': id});
      final query = <String, dynamic>{
        'shareId': id,
        'revisionToken': finding['revisionToken']
      };
      final evidence = await call('get_insight_evidence', query);
      if (evidence['metrics']['net'] != -750 ||
          evidence['transactionDetails'] != false ||
          records(evidence['records']).isNotEmpty) {
        throw StateError('Evidence scope failed.');
      }
      final receipt = await call('submit_insight_commentary', {
        ...query,
        'requestId': 'example',
        'commentary': 'The recorded flow is {net}.',
        'citations': ['net']
      });
      final review = vault.insights;
      if (review.drafts.single['run'] != receipt['run']) {
        throw StateError('Draft missing.');
      }
      review.decide(vault, review.drafts.single, true);
      vault.revoke(grant['id'] as String);
      if (!(await call('get_insight_evidence', query)).containsKey('error')) {
        throw StateError('Revocation failed.');
      }
      stdout.writeln(
          'Compiled MCP passed scoped reads, hidden detail, draft, keep and revocation checks.');
    } finally {
      await p.stdin.close();
      await lines.cancel();
      await p.exitCode.timeout(const Duration(seconds: 10), onTimeout: () {
        p.kill();
        return 1;
      });
    }
  } finally {
    vault.close();
    await root.delete(recursive: true);
  }
}
