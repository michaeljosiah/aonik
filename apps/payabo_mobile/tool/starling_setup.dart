// Private owner utility. Keep separate from the customer release.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:payabo_mobile/desktop/bank_feeds.dart';
import 'package:payabo_mobile/desktop/daily_sync.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/monzo_owner.dart';
import 'package:payabo_mobile/desktop/owner_sync.dart';
import 'package:payabo_mobile/desktop/starling_owner.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/windows_statement_store.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

import 'owner_schedule.dart';

File get keyFile => File(path.join(
    WindowsStatementStore.local().file.parent.path, 'codex-mcp.dpapi'));

String label(String name) => name
    .replaceAll(RegExp(r'[^a-zA-Z0-9 ._()-]'), '?')
    .substring(0, name.length.clamp(0, 60));

String prompt(String question) {
  stdout.write(question);
  return stdin.readLineSync()?.trim() ?? '';
}

String secret([String provider = 'Starling']) {
  if (!stdin.hasTerminal) throw const FormatException();
  final echo = stdin.echoMode;
  try {
    stdin.echoMode = false;
    return prompt(
        'Paste your $provider token here (hidden), then press Enter. ');
  } finally {
    stdin.echoMode = echo;
    stdout.writeln();
  }
}

OwnerFetch direct(String token) =>
    (since) => fetchOwnerFeed(token, sandbox: false, since: since);

Future<void> enableDaily(Vault db) async {
  DailySync.mapping(db.load());
  stdout.writeln('PAYABO  /  Daily Starling sync\n'
      'Refresh the one linked Starling account now and daily at 07:00 local time\n'
      'while signed in, including when Payabo is closed. Windows can catch up later.\n'
      'Use a read-only token with account-list:read, balance:read and transaction:read.\n'
      'Entering it here authorises saving it under this Windows profile for updates.\n'
      'Other programs running as you may access it. Disable in Bank feeds.\n'
      'Press Enter with no token to cancel. Never enter the token in chat.\n');
  final token = secret();
  if (token.isEmpty) return;
  stdout.writeln('Checking the mapped account and refreshing your data...');
  await DailySync.local()
      .configure(db, token, direct(token), () => scheduleOwner(enable: true));
  stdout.writeln('Daily sync enabled. Your account is up to date.');
}

Future<List<BankFeed>> privateFetch() async {
  if (!stdin.hasTerminal) throw const FormatException();
  stdout.writeln('STARLING OWNER  /  Private setup on this PC\n'
      'Use a personal read-only Starling token for your own account only.\n'
      'Select account-list:read, balance:read and transaction:read.\n'
      'If denied, this checks token permissions directly with Starling.\n'
      'This requests 364 days of GBP activity and the main balance directly\n'
      'from api.starlingbank.com. No payment, Plaid or AONIK calls.\n'
      'The token stays in memory for this request only. Never send it in chat.\n');
  final token = secret();
  if (token.isEmpty) return [];
  if (token.contains(RegExp(r'\s'))) throw const FormatException();
  stdout.writeln('Requesting account list...');
  final feeds = await fetchOwnerFeed(token,
      sandbox: false, progress: stdout.writeln, chooseAccount: (names) {
    for (final (i, name) in names.indexed) {
      stdout.writeln('${i + 1}. ${label(name)} (GBP)');
    }
    final choice = int.tryParse(prompt(
        'Enter the list number to read this account, or Enter to cancel. '));
    if (choice == null || choice < 1 || choice > names.length) return null;
    return choice - 1;
  });
  if (feeds.isEmpty) stdout.writeln('No GBP account selected.');
  return feeds;
}

Future<void> monzoSetup(Vault db, {bool balanceOnly = false}) async {
  stdout.writeln('PAYABO  /  Monzo Direct  /  Private owner setup\n'
      '${balanceOnly ? "Refresh a linked account balance only" : "Read activity and the main account balance"}. No payments.\n'
      'Open https://developers.monzo.com/ and authorise your own account in the Monzo app.\n'
      'Use a fresh API Playground access token.\n'
      'The token is used for this run only. Never send it in chat.\n');
  final token = secret('Monzo');
  if (token.isEmpty) return;
  final now = DateTime.now().toUtc();
  int? choose(List<String> accounts) {
    for (final (i, name) in accounts.indexed) {
      stdout.writeln('${i + 1}. ${label(name)}');
    }
    final selected = int.tryParse(prompt(
        'Enter the list number for your Monzo account or Enter to cancel. '));
    if (selected == null || selected < 1 || selected > accounts.length) {
      return null;
    }
    stdout.writeln('Reading from Monzo...');
    return selected - 1;
  }

  String display(BankFeed feed) {
    final p = feed.balance!.available!;
    return 'Main available balance excluding Pots: GBP ${p < 0 ? "-" : ""}${p.abs() ~/ 100}.${(p.abs() % 100).toString().padLeft(2, "0")}';
  }

  if (balanceOnly) {
    final feed = await fetchMonzoOwner(token, now, choose, balanceOnly: true);
    if (feed == null) return;
    final result = reviewMonzoBalance(db.load(), feed);
    stdout.writeln(
        'Account: ${label(result.next.accounts[result.account]!)}\n${display(feed)}');
    if (prompt('Type SAVE to record only this balance or Enter to cancel. ') ==
        'SAVE') {
      db.save(result.next);
      stdout.writeln(
          'Saved locally. Transaction history and permissions unchanged.');
    }
    return;
  }
  var days = 365;
  BankFeed? feed;
  try {
    feed = await fetchMonzoOwner(token, now, choose);
  } on MonzoRequestError catch (e) {
    if (e.route != 'transactions' || e.status != 403) rethrow;
    stdout.writeln(
        'Full history denied. Reauthorise in Monzo for older activity. A short import cannot cover six months.');
    if (prompt('Type SHORT to retry for 89 days only, or Enter to cancel. ') !=
        'SHORT') {
      return;
    }
    days = 89;
    feed = await fetchMonzoOwner(token, now, choose, days: days);
  }
  if (feed == null) return;
  final start = calendarDay(now).subtract(Duration(days: days - 1));
  final result = reviewMonzo(db.load(), feed, start);
  final review = result.review;
  final dates = feed.rows.map((e) => e.entry.day).toList()..sort();
  stdout.writeln(
      'Account: ${label(review.next.accounts[result.account]!)}. Requested from ${dateKey(start)}.\n'
      '${dates.isEmpty ? "No activity returned" : "Returned dates: ${dateKey(dates.first)} to ${dateKey(dates.last)}"}. Check against your statement.\n'
      '${review.added} added, ${review.changed} updated, ${review.pending} pending, ${review.reversed} reversals.\n'
      '${display(feed)}\n'
      'Agent permissions stay unchanged. You can share Monzo separately in Agent access.');
  if (dates.isEmpty || dates.first.difference(start).inDays > 7) {
    stdout.writeln(
        'Warning: older transactions may be missing. Try a fresh authorisation.');
  }
  if (db.pending.isNotEmpty) {
    stdout.writeln(
        'Resolve pending workspace category or budget changes before adding another account.');
  }
  if (prompt('Type SAVE to import, or press Enter to cancel. ') != 'SAVE') {
    return;
  }
  db.save(review.next);
  stdout.writeln(
      'Saved locally. Select Monzo in Payabo. Repeat setup with a fresh token to refresh.');
}

String? activeAccount(Vault db) {
  if (!keyFile.existsSync()) return null;
  final key = protectWindowsData(keyFile.readAsBytesSync(), protect: false);
  final hash = sha256.convert(key).toString();
  key.fillRange(0, key.length, 0);
  final grant = db.grants.where((g) => g['hash'] == hash).firstOrNull;
  if (grant == null) return null;
  if (grant['details'] != true ||
      grant['patterns'] != true ||
      grant['balances'] != true ||
      grant['planning'] != false ||
      (grant['accounts'] as List).isEmpty ||
      grant['accounts'][0] != grant['account']) {
    throw const FormatException();
  }
  return grant['account'] as String;
}

void pair(Vault db, String account) {
  final active = activeAccount(db);
  if (active != null) {
    if (active != account) throw const FormatException();
    stdout.writeln('Codex is already paired with this account.');
    return;
  }
  stdout.writeln(
      '\nCodex can read this ONE local account including named patterns,\n'
      'individual transactions and balances. No plans, other accounts or payments.\n'
      'Results used in Codex can be sent to its model. Revoke in Agent access.');
  if (prompt('Type PAIR to allow read access or Enter to skip. ') != 'PAIR') {
    return;
  }
  final key = pairClient(db, 'Codex on this PC', account,
      details: true, patterns: true, balances: true);
  final staged = File('${keyFile.path}.${newId()}');
  try {
    staged.writeAsBytesSync(protectWindowsData(utf8.encode(key), protect: true),
        flush: true);
    staged.renameSync(keyFile.path);
    if (activeAccount(db) != account) throw const FormatException();
  } catch (_) {
    final hash = sha256.convert(utf8.encode(key)).toString();
    db.revoke(db.grants.singleWhere((g) => g['hash'] == hash)['id'] as String);
    rethrow;
  }
  stdout.writeln(
      'Paired. Windows protects the local key. Restart Codex to load Payabo.');
}

void importOne(Vault db, List<BankFeed> feeds) {
  if (feeds.isEmpty) return;
  final feed = feeds.single;
  final w = db.load();
  final linked =
      w.links.entries.where((e) => e.value['key'] == feed.key).firstOrNull;
  if (linked == null && w.accounts.isNotEmpty) {
    stdout.writeln(
        'An existing workspace needs manual mapping in Bank feeds. No import performed.');
    return;
  }
  final account = linked?.key ?? w.addAccount('Starling');
  final dates = feed.rows.map((r) => calendarDay(r.entry.day)).toList()..sort();
  final cutover = linked == null
      ? (dates.firstOrNull ?? calendarDay(feed.asOf))
      : isoDay(linked.value['cutover']);
  final review = reviewFeed(w, account, feed, cutover);
  if (review.excluded != 0) throw const FormatException();
  stdout.writeln('Selected ${label(feed.name)}. From ${dateKey(cutover)}.\n'
      '${review.added} new, ${review.changed} updated, ${review.pending} pending, ${review.reversed} reversed.\n'
      'Save this account and its balance in your Windows-protected Payabo workspace?');
  if (prompt('Type SAVE to confirm or Enter to cancel. ') != 'SAVE') return;
  db.save(review.next);
  stdout.writeln('Saved. In Payabo choose Bank feeds > Reload local updates.');
  pair(db, account);
}

Future<void> main(List<String> args) async {
  final mode = args.isEmpty ? 'setup' : args.single;
  if (mode == '--mcp') {
    try {
      final file = path.join(
          File(Platform.resolvedExecutable).parent.parent.path,
          'Desktop',
          'PayaboMcp.exe');
      final key = protectWindowsData(keyFile.readAsBytesSync(), protect: false);
      final child = await Process.start(file, [],
          mode: ProcessStartMode.inheritStdio,
          environment: {
            'PAYABO_MCP_KEY': utf8.decode(key),
            'STARLING_OWNER_TOKEN': '',
            'STARLING_SANDBOX_TOKEN': ''
          });
      key.fillRange(0, key.length, 0);
      exitCode = await child.exitCode;
    } catch (_) {
      stderr.writeln(
          'Complete the private Starling setup and Codex pairing first.');
      exitCode = 1;
    }
    return;
  }
  final interactive = mode == 'setup' ||
      mode == '--pair' ||
      mode == '--enable-daily' ||
      mode == '--monzo' ||
      mode == '--monzo-balance';
  Vault? db;
  try {
    if (mode == '--test-schedule') {
      await scheduleOwner(enable: true, probe: true);
      stdout.writeln('Disabled daily test task verified and removed.');
      return;
    }
    if (mode == '--disable-daily') {
      DailySync.local().forget();
      await scheduleOwner(enable: false);
      return;
    }
    db = Vault.local(create: false);
    if (mode == '--conversation-reviews' || mode == '--desktop-reviews') {
      final primary = activeAccount(db);
      if (primary == null) throw const FormatException();
      final key = protectWindowsData(keyFile.readAsBytesSync(), protect: false);
      final hash = sha256.convert(key).toString();
      key.fillRange(0, key.length, 0);
      final grant = db.grants.singleWhere((g) =>
          g['hash'] == hash &&
          g['account'] == primary &&
          g['client'] == 'Codex on this PC');
      db.setConversationReview(
          grant['id'] as String, mode == '--conversation-reviews');
      stdout.writeln(
          'Codex desktop approval required: ${mode == "--desktop-reviews"}');
    } else if (mode == '--enable-budget-limits' ||
        mode == '--disable-budget-limits') {
      // Same audited owner setting as Agent access; never exposed over MCP.
      // Select only the existing DPAPI-paired Codex client on this PC.
      final primary = activeAccount(db);
      if (primary == null) throw const FormatException();
      final key = protectWindowsData(keyFile.readAsBytesSync(), protect: false);
      final hash = sha256.convert(key).toString();
      key.fillRange(0, key.length, 0);
      final grant = db.grants.singleWhere((g) =>
          g['hash'] == hash &&
          g['account'] == primary &&
          g['client'] == 'Codex on this PC' &&
          g['version'] == 2);
      final enabled = mode == '--enable-budget-limits';
      if ((grant['budgetWrite'] == true) != enabled) {
        db.setBudgetWriteAccess(grant['id'] as String, enabled);
      }
      stdout.writeln('Codex direct budget limits: $enabled');
    } else if (mode.startsWith('--create-savings-goal=')) {
      // Private owner command, not a new MCP grant or a bank operation.
      if (activeAccount(db) == null) throw const FormatException();
      final raw = mode.substring('--create-savings-goal='.length);
      final colon = raw.indexOf(':');
      if (colon <= 0) throw const FormatException();
      final target = int.tryParse(raw.substring(0, colon));
      if (target == null) throw const FormatException();
      stdout.writeln(jsonEncode(
          db.createOwnerSavingsGoal(raw.substring(colon + 1), target)));
    } else if (mode == '--monzo' || mode == '--monzo-balance') {
      await monzoSetup(db, balanceOnly: mode == '--monzo-balance');
    } else if (mode == '--enable-daily') {
      await enableDaily(db);
    } else if (mode == '--enable-spaces') {
      await DailySync.local().refreshSpaces(db, enable: true);
    } else if (mode == '--stop-spaces') {
      final w = db.load();
      final (id, _) = DailySync.mapping(w);
      final settings = w.links[id]?['spaceSync'] as Json?;
      if (settings != null) {
        settings['enabled'] = false;
        db.save(w);
      }
    } else if (mode == '--daily-sync') {
      await DailySync.local().refresh(db, direct);
    } else if (RegExp(
            r'^--(review|import)-broadband(-recurring)?(=[a-f0-9]{64})?$')
        .hasMatch(mode)) {
      final parts = mode.split('=');
      if (mode.startsWith('--import') != (parts.length == 2)) {
        throw const FormatException();
      }
      await DailySync.local().reviewBills(
          db, BillsQuery('Virgin Media'), stdout.writeln,
          recurring: parts.first.endsWith('-recurring'),
          approvedDigest: parts.length == 2 ? parts.last : null);
    } else if (mode == '--review-bills' ||
        RegExp(r'^--import-bills=[a-f0-9]{64}$').hasMatch(mode)) {
      final service = DailySync.local();
      await service.reviewBills(db, service.paymentsQuery(db), stdout.writeln,
          recurring: true,
          approvedDigest: mode.contains('=') ? mode.split('=').last : null);
    } else if (mode == '--stop-broadband' || mode == '--stop-bills') {
      DailySync.local().stopBills(db);
      stdout
          .writeln('Bills Space refresh stopped. Main account sync unchanged.');
    } else if (mode == '--check') {
      stdout.writeln('Daily Starling sync: ${DailySync.local().status}');
      final w = db.load();
      final spaces = w.links.values
          .where((l) => l['provider'] == 'Starling Direct')
          .singleOrNull?['spaceSync'];
      stdout.writeln(
          'Daily Space balances: ${spaces?["enabled"] == true} · ${spaces?["active"]?.length ?? 0} listed');
      stdout.writeln(
          'All Bills Space payments: ${w.links.values.any((l) => l["billsDebit"]?["allPayments"] == true)}');
      stdout.writeln(
          'Bills Space debit sync: ${w.links.values.any((l) => l["billsDebit"] != null)}');
      final id = activeAccount(db);
      stdout.writeln(
          'Direct feed mapped: ${w.links.values.any((l) => l['provider'] == 'Starling Direct')}');
      stdout.writeln(
          'Codex primary account active: ${id != null && w.accounts.containsKey(id)}');
      stdout.writeln(
          'Monzo Direct mapped: ${w.links.values.any((e) => e["provider"] == monzoProvider)}');
    } else if (mode == '--pair') {
      final w = db.load();
      final links = w.links.entries
          .where((e) => e.value['provider'] == 'Starling Direct');
      if (links.length != 1) throw const FormatException();
      pair(db, links.single.key);
    } else if (mode == 'setup') {
      importOne(db, await privateFetch());
    } else {
      exitCode = 64;
    }
  } on MonzoRequestError catch (e) {
    stdout.writeln(
        'Monzo HTTP ${e.status} during ${e.route}. Reauthorise and try a fresh token. No import saved.');
    exitCode = 1;
  } on StarlingAccessDenied catch (e) {
    stdout.writeln(e.message);
    exitCode = 1;
  } on StarlingRequestFailed catch (e) {
    stdout.writeln(e.message);
    stdout.writeln(
        'No import saved. Share only the HTTP code and the failed step if you need help.');
    exitCode = 1;
  } on FormatException {
    if (mode == '--monzo' || mode == '--monzo-balance') {
      stdout.writeln(
          'No Monzo import saved. Check your token, open GBP account, activity and local mapping.');
      exitCode = 1;
      return;
    }
    stdout.writeln(
        'Check the mapped Starling account, token and Windows Task Scheduler. Reload Payabo before retrying.');
    exitCode = 1;
  } on HttpException {
    stdout.writeln('The bank connection was interrupted. Retry the import.');
    exitCode = 1;
  } catch (_) {
    stderr.writeln(
        'Setup incomplete. Check the connection and reload Payabo before retrying. No credentials are printed.');
    exitCode = 1;
  } finally {
    db?.close();
    if (interactive && stdin.hasTerminal) prompt('Press Enter to close. ');
  }
}
