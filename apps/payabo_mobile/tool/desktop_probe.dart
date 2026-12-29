import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:payabo_mobile/desktop/bank_feeds.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

// Run against packaged binaries with an isolated Windows data directory.
Future<void> main(List<String> args) async {
  final root = await Directory.systemTemp.createTemp('payabo-probe-');
  final directory = Directory('${root.path}/Payabo/Desktop');
  final vault = Vault.openAt(directory);
  try {
    final watch = Stopwatch()..start();
    var workspace = vault.load();
    final id = workspace.addAccount('Synthetic');
    Beneficiary('sample', id, 'Example person', ['Sample amounts'])
        .save(workspace);
    workspace = CategoryRuleBook(workspace).save(
        CategoryRule(id, 'Shop 1', false, 'Groceries', 1, 'Food', 'ordinary'));
    workspace.configure(
        id, const AccountProfile(AccountType.savings, share: 7500));
    final csv =
        StringBuffer('Date,Counter Party,Amount (GBP),Spending Category\n');
    for (var i = 0; i < 25000; i++) {
      csv.writeln('01/12/2026,Shop ${i % 100},-0.01,Groceries');
    }
    final items = parseStarlingCsv(csv.toString());
    workspace.apply(workspace.preview(id, items));
    final loan = workspace.addAccount('Synthetic device');
    workspace.configure(loan, AccountProfile(AccountType.loan, funding: id));
    workspace.addManual(
        id,
        StatementEntry(DateTime.utc(2026, 11, 4), 'Synthetic carrier', 'Bills',
            -6000, false));
    final debit = workspace.postings.keys.last;
    workspace.splitPayment(
        debit, {'Bills › Mobile airtime': 1500, 'Bills › Mobile extras': 500},
        target: loan, principal: 4000);
    MobileRule(id, 'Synthetic carrier', loan, 4000, 1500, DateTime.utc(2027))
        .save(workspace);
    vault.save(workspace);
    stdout.writeln(
        'Imported 25,000 synthetic rows in ${watch.elapsedMilliseconds} ms');
    watch.reset();
    final reopened = vault.load();
    if (reopened.entries(null).where((e) => e.category == 'Food').length !=
        250) {
      throw StateError('Category rule reconciliation failed');
    }
    if (Spending(reopened.entries(null)).outgoing != 27000) {
      throw StateError('Reconciliation failed');
    }
    stdout.writeln(
        'Reopened and totalled in ${watch.elapsedMilliseconds} ms. Resident process bytes ${ProcessInfo.currentRss}.');
    final file = '${root.path}/demo.payabofeed';
    final result = await Process.run(args[1], ['--demo', file],
        environment: {'LOCALAPPDATA': root.path});
    if (result.exitCode != 0 ||
        (await readOwnerFeed(File(file))).single.rows.length != 2) {
      throw StateError('Owner demo failed');
    }
    final feed = (await readOwnerFeed(File(file))).single;
    final bank = reopened.addAccount('Mapped');
    vault.save(reviewFeed(reopened, bank, feed, calendarDay(feed.asOf)).next);
    final synced = await Process.run(args[1], ['--demo', '--sync'],
        environment: {'LOCALAPPDATA': root.path});
    final after = vault.load();
    if (synced.exitCode != 0 ||
        after.repayments[debit]?.principal != 4000 ||
        after.mobileRules[loan]?.airtime != 1500 ||
        after.view(after.postings[debit]!).parts['Bills › Mobile extras'] !=
            500 ||
        after.beneficiaries['sample']?.account != id ||
        after.entries(bank).length != 1 ||
        after.balances[bank]?.first.available != 249570) {
      throw StateError('Mapped sync failed');
    }
    stdout.writeln('Owner export and mapped balance sync verified.');
    final watcher = await Process.start(args[1], ['--demo', '--watch'],
        environment: {'LOCALAPPDATA': root.path});
    try {
      await watcher.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .firstWhere((line) => line.contains('60 minutes'))
          .timeout(const Duration(seconds: 30));
    } finally {
      watcher.kill();
      await watcher.exitCode;
    }
    final refreshed = vault.load();
    if (refreshed.entries(bank).length != 1 ||
        refreshed.balances[bank]?.length != 3) {
      throw StateError('Owner watch failed');
    }
    refreshed.links.clear();
    vault.save(refreshed);
    final denied = await Process.run(args[1], ['--demo', '--sync'],
        environment: {'LOCALAPPDATA': root.path});
    if (denied.exitCode == 0) {
      throw StateError('Disconnected owner refreshed');
    }
    stdout.writeln(
        'Watch performed its first cycle. A disconnected refresh was denied.');
    final key = pairClient(vault, 'Probe', id, patterns: true, balances: true);
    final process = await Process.start(args[0], [],
        environment: {'PAYABO_MCP_KEY': key, 'LOCALAPPDATA': root.path});
    final lines =
        process.stdout.transform(utf8.decoder).transform(const LineSplitter());
    final sequence = StreamIterator<String>(lines);
    Future<Json> command(int n, String method, [Json? params]) async {
      process.stdin.writeln(jsonEncode({
        'jsonrpc': '2.0',
        'id': n,
        'method': method,
        'params': params ?? <String, dynamic>{}
      }));
      if (!await sequence.moveNext().timeout(const Duration(seconds: 30))) {
        throw StateError('No MCP response');
      }
      return jsonDecode(sequence.current) as Json;
    }

    try {
      if ((await command(
              1, 'initialize', {'protocolVersion': '2025-11-25'}))['result'] ==
          null) {
        throw StateError('Handshake failed');
      }
      process.stdin.writeln(jsonEncode(
          {'jsonrpc': '2.0', 'method': 'notifications/initialized'}));
      final tools = await command(2, 'tools/list');
      if (jsonEncode(tools).contains('search_transactions')) {
        throw StateError('Unexpected detail grant');
      }
      final profiles = await command(6, 'tools/call', {
        'name': 'payabo_get_account_profiles',
        'arguments': <String, dynamic>{}
      });
      final profilesJson =
          jsonDecode(profiles['result']['content'][0]['text'] as String)
              as Json;
      if (profilesJson['profiles'].length != 1 ||
          profilesJson['profiles'][0]['share'] != 7500 ||
          profilesJson['profiles'][0]['type'] != 'savings') {
        throw StateError('Scoped account was lost.');
      }
      stdout.writeln('Compiled profile read preserved ownership and scope.');
      final categories = await command(7, 'tools/call', {
        'name': 'payabo_get_category_breakdown',
        'arguments': {'from': '2026-11-01', 'to': '2026-11-30'}
      });
      final summary =
          jsonDecode(categories['result']['content'][0]['text'] as String)
              as Json;
      final lines = summary['categories'] as List;
      if (lines.length != 2 ||
          lines.first['spending'] != 1500 ||
          lines.last['spending'] != 500 ||
          jsonEncode(summary).contains(loan)) {
        throw StateError('Scoped v8 split reconciliation failed.');
      }
      stdout.writeln(
          'Mobile rule and itemised payment survived sync and scoped MCP reconciliation.');
      final projection = await command(5, 'tools/call', {
        'name': 'payabo_simulate_scenario',
        'arguments': {
          'opening': 50000,
          'reserve': 10000,
          'dailyCost': 100,
          'expense': 5000,
          'expenseDate':
              dateKey(calendarDay(DateTime.now()).add(const Duration(days: 1))),
          'days': 7
        }
      });
      if (!jsonEncode(projection).contains('34300')) {
        throw StateError('Unexpected scenario estimate.');
      }
      stdout.writeln('Compiled agent scenario matched the expected allowance.');
      final request = <String, dynamic>{
        'name': 'payabo_get_spending_summary',
        'arguments': {'from': '2026-12-01', 'to': '2026-12-31'}
      };
      final response = await command(3, 'tools/call', request);
      if (!jsonEncode(response).contains('25000')) {
        throw StateError('Wrong MCP summary');
      }
      vault.revoke(vault.grants.single['id'] as String);
      if ((await command(4, 'tools/call', request))['error'] == null) {
        throw StateError('Revocation failed');
      }
      stdout.writeln(
          'MCP subprocess returned the expected total and enforced revocation.');
    } finally {
      await process.stdin.close();
      await sequence.cancel();
      await process.exitCode.timeout(const Duration(seconds: 10),
          onTimeout: () {
        process.kill();
        return 1;
      });
    }
  } finally {
    vault.close();
    await root.delete(recursive: true);
  }
}
