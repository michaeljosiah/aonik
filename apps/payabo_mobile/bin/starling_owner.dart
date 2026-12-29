// Private, owner-operated exporter. Do not bundle this with customer builds.
import 'dart:convert';
import 'dart:io';

import 'package:payabo_mobile/desktop/bank_feeds.dart';
import 'package:payabo_mobile/desktop/owner_sync.dart';
import 'package:payabo_mobile/desktop/starling_owner.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/windows_statement_store.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

Future<void> main(List<String> args) async {
  final withBalance = !args.contains('--transactions-only');
  args = args.where((a) => a != '--transactions-only').toList();
  if (args.length != 2 ||
      !{'--demo', '--sandbox', '--own-account'}.contains(args.first) ||
      (!args.last.endsWith('.payabofeed') &&
          !{'--sync', '--watch'}.contains(args.last))) {
    stderr.writeln(
        'Use --demo, --sandbox or --own-account with a new .payabofeed path, --sync or --watch. Optional --transactions-only.');
    exitCode = 64;
    return;
  }
  try {
    final mode = args.first;
    final sandbox = mode == '--sandbox';
    final provider = mode == '--demo'
        ? 'Starling Demo'
        : sandbox
            ? 'Starling Sandbox'
            : 'Starling Direct';
    Future<List<BankFeed>> fetch(Map<String, DateTime> since) async {
      final now = DateTime.now().toUtc();
      final List<BankFeed> feeds;
      if (args.first == '--demo') {
        feeds = [
          BankFeed(
              'Starling Demo',
              'demo',
              'Example account',
              [
                FeedRow(
                    'a',
                    StatementEntry(
                        now, 'Demo market', 'Groceries', -3260, false),
                    'settled'),
                FeedRow(
                    'b',
                    StatementEntry(now, 'Demo café', 'Eating out', -430, false),
                    'pending'),
              ],
              now,
              balance: withBalance
                  ? BalancePoint(now, 250000, 249570, provider)
                  : null)
        ];
      } else {
        final token = Platform.environment[args.first == '--sandbox'
            ? 'STARLING_SANDBOX_TOKEN'
            : 'STARLING_OWNER_TOKEN'];
        if (token == null || token.isEmpty) throw const FormatException();
        feeds = await fetchOwnerFeed(token,
            sandbox: sandbox, includeBalance: withBalance, since: since);
      }
      if (feeds.isEmpty) throw const FormatException();
      return feeds;
    }

    if (args.last == '--sync' || args.last == '--watch') {
      do {
        final vault = Vault.local(create: false);
        try {
          final count = await syncOwner(vault, provider, fetch);
          stdout.writeln(
              'Updated $count mapped accounts. Reload in Payabo to see the latest data.');
        } finally {
          vault.close();
        }
        if (args.last == '--sync') return;
        stdout.writeln('Checking again in 60 minutes. Press Ctrl+C to stop.');
        await Future<void>.delayed(const Duration(hours: 1));
      } while (true);
    }
    final feeds = await fetch({});
    final output = File(args.last);
    final bytes = protectWindowsData(
        utf8.encode(jsonEncode({'version': 1, 'accounts': feeds})),
        protect: true);
    await output.create(exclusive: true);
    await output.writeAsBytes(bytes, flush: true);
    stdout.writeln(
        'Protected ${feeds.length} GBP account feeds for this Windows profile.');
  } on HttpException catch (e) {
    stderr.writeln(e.message.startsWith('Starling returned HTTP')
        ? e.message
        : 'Bank request failed.');
    exitCode = 1;
  } catch (_) {
    stderr.writeln(
        'No update saved. Check the owner credential, balance permission, mapped accounts and destination or reload after a concurrent change.');
    exitCode = 1;
  }
}
