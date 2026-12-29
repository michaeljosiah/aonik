import 'dart:io';
import 'package:payabo_mobile/desktop/insights.dart';
import 'package:payabo_mobile/desktop/moneybox_statement.dart';
import 'package:payabo_mobile/desktop/position.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

Future<void> main(List<String> args) async {
  final reader = args.first;
  final w = Workspace();
  final keys = <String>{};
  for (final path in args.skip(1)) {
    try {
      final s = await readMoneyboxStatement(File(path), reader: reader);
      stdout.writeln(
          '${s.kind} ${s.from} to ${s.to} | ${s.holdings.length} holdings | ${s.transactions.length} cash rows | cash reconciled');
      final t = s.totals;
      int v(String key) => t[key] as int? ?? 0;
      final base = v('opening') +
          v('contributions') +
          v('transfersIn') -
          v('withdrawals') -
          v('drawdown') +
          v('earnings');
      stdout.writeln(
          '  cover reconciled: ${base == s.closing}; incl tax relief: ${base + v('taxRelief') == s.closing}; incl pending interest: ${base + v('pendingInterest') == s.closing}');
      stdout.writeln(
          '  holdings match closing: ${s.holdings.fold<int>(0, (a, b) => a + (b['value'] as int)) == s.closing}; blank descriptions: ${s.transactions.where((x) => (x['description'] as String).isEmpty).length}');
      final id = w.importMoneybox(s);
      final priorCount = w.moneyboxStatements[id]!.length;
      if (w.importMoneybox(s) != id ||
          w.moneyboxStatements[id]!.length != priorCount) {
        throw StateError('duplicate import');
      }
      keys.add(s.key);
    } catch (e) {
      stdout.writeln('FAILED ${File(path).uri.pathSegments.last}: $e');
      exitCode = 1;
    }
  }
  final reopened = w.copy();
  final total = w.accounts.keys
      .fold<int>(0, (n, id) => n + w.latestMoneybox(id)!.closing);
  final position = Position(Insights(
      reopened, reopened.accounts.keys.toSet(), DateTime.utc(2026, 12, 28)));
  if (position.report(includeItems: true)['assets'] != total ||
      reopened.postings.isNotEmpty ||
      reopened.accounts.length != keys.length) {
    throw StateError('roundtrip or asset reconciliation failed');
  }
  stdout.writeln(
      'All statements round-tripped; portfolio total reconciles; duplicate imports skipped; no bank postings.');
}
