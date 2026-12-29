import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as path;
import 'package:win32/win32.dart' as win;

import '../shared/widgets/payabo_card.dart';
import 'aonik_banking.dart';
import 'bank_feeds.dart';
import 'daily_sync.dart';
import 'desktop_controller.dart';
import 'dialogs.dart';
import 'spending_view.dart';
import 'statement.dart';
import 'workspace.dart';

class BankView extends StatefulWidget {
  const BankView(this.controller, {super.key});
  final DesktopController controller;
  @override
  State<BankView> createState() => _BankViewState();
}

class _BankViewState extends State<BankView> {
  final _helper = path.join(
      File(Platform.resolvedExecutable).parent.parent.path,
      'Private',
      'StarlingSetup.exe');
  Future<void> _daily(String mode) async {
    if (mode == '--enable-daily' ||
        mode == '--monzo' ||
        mode == '--monzo-balance') {
      using((arena) {
        final code = win.ShellExecute(
            0,
            'open'.toNativeUtf16(allocator: arena),
            _helper.toNativeUtf16(allocator: arena),
            mode.toNativeUtf16(allocator: arena),
            nullptr,
            win.SW_SHOWNORMAL);
        if (code <= 32) {
          throw const FormatException('Could not open private setup.');
        }
      });
      return;
    }
    final result = await Process.run(_helper, [mode]);
    if (result.exitCode != 0) {
      throw FormatException(mode == '--daily-sync'
          ? 'Refresh failed. Check your connection and token, then retry.'
          : 'Check the daily task in Windows Task Scheduler.');
    }
    if (mode == '--daily-sync') c.load();
  }

  DesktopController get c => widget.controller;
  AonikSession? _session;
  AonikBanking? _api;
  List<Json> _accounts = [];
  String? _pending;
  bool _sandbox = false;
  bool _working = false;
  static String _config(String name, String fallback) =>
      Platform.environment[name] ?? fallback;
  final server =
      _config('PAYABO_AONIK_URL', const String.fromEnvironment('API_BASE_URL'));
  final tenant = _config(
      'PAYABO_TENANT_ID', const String.fromEnvironment('PAYABO_TENANT_ID'));
  final clientId = _config('PAYABO_AUTH_CLIENT_ID',
      const String.fromEnvironment('PAYABO_AUTH_CLIENT_ID'));

  @override
  void dispose() {
    _session?.close();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() task) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      await c.run(context, task);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _signIn() async {
    if (server.isEmpty || clientId.isEmpty || tenant.isEmpty) {
      throw const FormatException(
          'Configure PAYABO_AONIK_URL, PAYABO_TENANT_ID and PAYABO_AUTH_CLIENT_ID. See the desktop guide.');
    }
    final session = AonikSession(Uri.parse(server), tenant, clientId);
    final credentials = await ask(context, 'Sign in to AONIK',
        [const Field('Email'), const Field('Password', secret: true)],
        note:
            'Verify the server before signing in.\n$server\nTenant $tenant\n\nOnly use your Payabo credentials here. AONIK processes and retains linked bank activity for this account. Local CSVs and plans stay on this PC.',
        action: 'Sign in');
    if (credentials == null || !mounted) {
      session.close();
      return;
    }
    try {
      await session.login(credentials.first, credentials.last);
      final api = AonikBanking(session.call);
      final providers = await api.providers();
      final plaid = providers
          .where((p) => p['provider'] == 'Plaid' && p['handoff'] == 'hosted')
          .firstOrNull;
      if (plaid == null) {
        throw const FormatException(
            'Plaid Hosted Link is unavailable for this tenant.');
      }
      final accounts = await api.connections();
      if (!mounted) {
        session.close();
        return;
      }
      setState(() {
        _session = session;
        _api = api;
        _sandbox = plaid['sandbox'] == true;
        _accounts = accounts;
      });
    } catch (_) {
      session.close();
      rethrow;
    }
  }

  Future<void> _link([String? id]) async {
    if (!await confirm(
        context,
        'Continue to Plaid?',
        'Your browser will open Plaid. AONIK stores the authorised accounts and transactions and can refresh them in the background. Disconnecting stops refresh. Previously imported history remains.',
        'Continue')) {
      return;
    }
    if (!mounted) return;
    final session = await _api!.start(connection: id);
    if (!mounted) return;
    using((arena) {
      final result = win.ShellExecute(
          0,
          'open'.toNativeUtf16(allocator: arena),
          session.url.toString().toNativeUtf16(allocator: arena),
          nullptr,
          nullptr,
          win.SW_SHOWNORMAL);
      if (result <= 32) {
        throw const FormatException('Unable to open the system browser.');
      }
    });
    setState(() => _pending = session.id);
  }

  Future<void> _finish() async {
    final api = _api!;
    await api.finish(_pending!);
    if (!mounted) return;
    setState(() => _pending = null);
    final accounts = await api.connections();
    if (mounted) setState(() => _accounts = accounts);
  }

  Future<void> _owner() async {
    final selection = await FilePickerWindows().pickFiles(
        type: FileType.custom, allowedExtensions: const ['payabofeed']);
    if (selection == null) return;
    final feeds = await readOwnerFeed(File(selection.files.single.path!));
    if (!mounted || feeds.isEmpty) return;
    final choices = [
      for (final (i, f) in feeds.indexed) '${i + 1}. ${f.name} · ${f.provider}'
    ];
    final selected = await ask(context, 'Select an owner feed',
        [Field('Account', initial: choices.first, options: choices)],
        action: 'Review');
    if (selected != null && mounted) {
      await _map(feeds[choices.indexOf(selected.first)]);
    }
  }

  Future<void> _map(BankFeed feed) async {
    final w = c.data.copy();
    final existing =
        w.links.entries.where((e) => e.value['key'] == feed.key).firstOrNull;
    var account = existing?.key;
    final dates = feed.rows.map((r) => r.entry.day).toList()..sort();
    if (dates.isEmpty && feed.balance != null) dates.add(feed.asOf);
    if (dates.isEmpty && existing == null) {
      throw const FormatException(
          'No bank activity available yet. Try refresh later.');
    }
    final first = dates.isEmpty ? '' : dateKey(dates.first);
    var cutover = existing?.value['cutover'] as String? ?? first;
    if (account == null) {
      final choices = [
        'Create a new account',
        for (final a in w.accounts.entries)
          if (!w.links.containsKey(a.key) && w.profile(a.key).type.cash)
            'Use ${a.value}'
      ];
      final f = await ask(
          context,
          'Map ${feed.name}',
          [
            Field('Destination', initial: choices.first, options: choices),
            Field('Name if creating an account', initial: feed.name),
            Field('Cutover date',
                initial: first,
                check: (s) =>
                    validateDate(s) ??
                    (s.compareTo(first) < 0 ||
                            s.compareTo(dateKey(dates.last)) > 0
                        ? 'Choose a date within this feed'
                        : null)),
          ],
          note:
              '${feed.provider} · $first to ${dateKey(dates.last)}. Map the same bank account to its existing local account. Earlier activity stays. From the cutover date, only this feed and manual entries count.',
          action: 'Review');
      if (f == null || !mounted) return;
      account = f.first == choices.first
          ? w.addAccount(f[1])
          : w.accounts.entries
              .firstWhere((a) => 'Use ${a.value}' == f.first)
              .key;
      cutover = f.last;
    }
    final result =
        reviewFeed(w, account, feed, DateTime.parse('${cutover}T00:00:00Z'));
    final prior = Spending(w.entries(account));
    final next = Spending(result.next.entries(account));
    if (!await confirm(
        context,
        'Review ${feed.provider}',
        '${w.accounts[account]} · from $cutover\nAdded ${result.added} · Updated ${result.changed}\nPending ${result.pending} · Reversed ${result.reversed}\nOlder source entries excluded ${result.excluded}\n\n${feed.balance == null ? '' : 'Cleared balance ${pounds(feed.balance!.cleared)}\n'}Recorded spending changes from ${pounds(prior.outgoing)} to ${pounds(next.outgoing)}. Confirm only if the period is complete.',
        'Apply feed')) {
      return;
    }
    if (!mounted) return;
    c.commit(result.next);
    c.switchTo(account);
    notice(context, 'Feed saved on this PC.');
  }

  Future<void> _disconnect(String? connection, String? local) async {
    if (!await confirm(
        context,
        'Disconnect bank feed?',
        connection == null
            ? 'Stop the local link. Previously imported activity and agent permissions remain. Revoke bank access separately with your bank. Manage agent permissions in Agent access.'
            : 'Stop AONIK refresh for all accounts on this connection. Local and server history may remain.',
        'Disconnect')) {
      return;
    }
    if (!mounted) return;
    final w = c.data.copy();
    if (connection != null) {
      await _api!.disconnect(connection);
      w.links.removeWhere((_, v) => v['connection'] == connection);
    } else {
      if (w.links[local]?['provider'] == 'Starling Direct' &&
          DailySync.local().enabled) {
        await _daily('--disable-daily');
      }
      w.links.remove(local);
    }
    c.commit(w);
    if (mounted) {
      setState(
          () => _accounts.removeWhere((a) => a['connectionId'] == connection));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final linked = c.data.links;
    final direct =
        linked.values.where((v) => v['provider'] == 'Starling Direct');
    final daily = DailySync.local();
    return ListView(children: [
      if (_working) const LinearProgressIndicator(),
      PayaboCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Starling · Private owner feed', style: t.titleLarge),
        const SizedBox(height: 10),
        if (File(_helper).existsSync() &&
            (direct.length == 1 || daily.enabled)) ...[
          if (direct.length == 1)
            Text(
                'Last sync  ·  ${DateFormat("d MMM yyyy, HH:mm").format(DateTime.parse(direct.single["synced"] as String).toLocal())}'),
          Text('Daily at 07:00 local time  ·  ${daily.status}'),
          if (direct.length == 1 && daily.enabled)
            Builder(builder: (context) {
              final settings = direct.single['spaceSync'] as Json?;
              final enabled = settings?['enabled'] == true;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(enabled
                    ? 'Starling Spaces · ${settings!["active"].length} balances'
                    : 'Starling Space balances'),
                subtitle: Text(enabled
                    ? 'Last refreshed ${DateFormat("d MMM, HH:mm").format(DateTime.parse(settings!["asOf"] as String).toLocal())} · See Accounts for balances. Spaces are excluded from everyday cash.'
                    : 'Save each Space as a separate savings account.'),
                trailing: TextButton(
                    onPressed: _working
                        ? null
                        : () => _run(() async {
                              if (await confirm(
                                  context,
                                  enabled
                                      ? 'Pause Space balances?'
                                      : 'Sync all Starling Spaces?',
                                  enabled
                                      ? 'Keep balances and history. Daily main and Bills activity continue.'
                                      : 'Read current and new Space balances daily. No money moves. Share each new account separately.',
                                  enabled ? 'Pause' : 'Enable')) {
                                await _daily(enabled
                                    ? '--stop-spaces'
                                    : '--enable-spaces');
                              }
                            }),
                    child: Text(enabled ? 'Pause' : 'Enable')),
              );
            }),
          const Text(
              'Windows runs the update while you are signed in. Only the private helper asks for your token.'),
          Wrap(spacing: 12, children: [
            if (daily.enabled && direct.length == 1)
              FilledButton.icon(
                  onPressed: _working
                      ? null
                      : () => _run(() => _daily('--daily-sync')),
                  icon: const Icon(Icons.sync),
                  label: const Text('Sync now')),
            if (direct.length == 1)
              TextButton(
                  onPressed: _working
                      ? null
                      : () => _run(() => _daily('--enable-daily')),
                  child: Text(
                      daily.enabled ? 'Replace token' : 'Set up daily sync')),
            if (daily.enabled)
              TextButton(
                  onPressed: _working
                      ? null
                      : () => _run(() async {
                            if (await confirm(
                                context,
                                'Turn off daily sync?',
                                'Remove the local token and scheduled task. Imported history stays on this PC.',
                                'Turn off')) {
                              await _daily('--disable-daily');
                            }
                          }),
                  child: const Text('Turn off daily sync'))
          ])
        ] else
          const Text(
              'Open a protected export from your own connector. After mapping, reload here to see local updates.'),
        TextButton.icon(
            onPressed: () => _run(() async {
                  c.load();
                  notice(context, 'Reloaded saved data.');
                }),
            icon: const Icon(Icons.sync),
            label: const Text('Reload local updates')),
        TextButton.icon(
            onPressed: () => _run(_owner),
            icon: const Icon(Icons.file_open_outlined),
            label: const Text('Open owner feed')),
      ])),
      const SizedBox(height: 16),
      if (File(_helper).existsSync()) ...[
        PayaboCard(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Monzo · Private owner feed', style: t.titleLarge),
          const SizedBox(height: 8),
          const Text(
              'Use a fresh Monzo Playground token in the private setup window. Refresh includes transactions and the available main balance, excluding Pots.'),
          if (linked.values.any((l) => l['provider'] == 'Monzo Direct'))
            TextButton(
                onPressed: _working
                    ? null
                    : () => _run(() => _daily('--monzo-balance')),
                child: const Text('Refresh Monzo balance only')),
          for (final link in linked.entries
              .where((l) => l.value['provider'] == 'Monzo Direct'))
            Text(
                '${c.data.accounts[link.key]} · Last import ${DateFormat("d MMM yyyy, HH:mm").format(DateTime.parse(link.value["synced"] as String).toLocal())}'),
          Wrap(spacing: 12, children: [
            FilledButton.icon(
                onPressed:
                    _working ? null : () => _run(() => _daily('--monzo')),
                icon: const Icon(Icons.account_balance_outlined),
                label: const Text('Connect or refresh Monzo')),
            TextButton(
                onPressed: () => c.select(page: 5),
                child: const Text('Manage agent access'))
          ])
        ])),
        const SizedBox(height: 16)
      ],
      PayaboCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Plaid via AONIK${_sandbox && _api != null ? " · Sandbox" : ""}',
            style: t.titleLarge),
        const SizedBox(height: 10),
        const Text(
            'Optional online access. Your bank authorises Plaid in a browser. AONIK stores linked bank activity. Refresh here to update your local copy. Leaving this page signs out of the desktop session.'),
        if (_api == null)
          TextButton(
              onPressed: () => _run(_signIn),
              child: const Text('Sign in to AONIK'))
        else ...[
          Wrap(children: [
            if (_pending == null)
              TextButton(
                  onPressed: () => _run(_link),
                  child: const Text('Connect bank'))
            else ...[
              TextButton(
                  onPressed: () => _run(_finish),
                  child: const Text('I finished in the browser')),
              TextButton(
                  onPressed: () => setState(() => _pending = null),
                  child: const Text('Cancel')),
            ],
            TextButton(
                onPressed: () => _run(() async {
                      final list = await _api!.connections();
                      if (mounted) setState(() => _accounts = list);
                    }),
                child: const Text('Reload connections')),
            TextButton(
                onPressed: () => setState(() {
                      _session?.close();
                      _api = null;
                      _pending = null;
                      _accounts = [];
                    }),
                child: const Text('Sign out')),
          ]),
          for (final a in _accounts) ...[
            const Divider(),
            Text('${a["institutionName"]} · ${a["status"]}',
                style: t.titleMedium),
            for (final item in (a['accounts'] as List<dynamic>)
                .cast<Json>()
                .where((i) => i['currency'] == 'GBP'))
              ListTile(
                  title: Text(item['name'] as String),
                  subtitle: Text(
                      'GBP · ${item["lastSyncStatus"] ?? "Awaiting sync"}'),
                  trailing: TextButton(
                      onPressed: () => _run(() async {
                            final feed = await _api!.refresh(
                                a['connectionId'] as String,
                                item['personalAccountId'] as String,
                                item['name'] as String);
                            if (mounted) await _map(feed);
                          }),
                      child: const Text('Refresh & review'))),
            Wrap(children: [
              TextButton(
                  onPressed: () =>
                      _run(() => _link(a['connectionId'] as String)),
                  child: const Text('Reconnect')),
              TextButton(
                  onPressed: () => _run(
                      () => _disconnect(a['connectionId'] as String, null)),
                  child: const Text('Disconnect'))
            ]),
          ],
        ],
      ])),
      const SizedBox(height: 20),
      Text('Local feed history', style: t.titleLarge),
      if (linked.isEmpty) const Text('No bank feeds mapped.'),
      for (final a in linked.entries)
        ListTile(
            title: Text('${c.data.accounts[a.key]} · ${a.value["provider"]}'),
            subtitle: Text(
                'Last update ${a.value["synced"]} · From ${a.value["cutover"]}'),
            trailing: a.value['connection'] == null
                ? TextButton(
                    onPressed: () => _run(() => _disconnect(null, a.key)),
                    child: const Text('Disconnect'))
                : TextButton(
                    onPressed: () => _run(() async {
                          if (await confirm(
                              context,
                              'Forget this local mapping?',
                              'This will not stop server refresh. Sign in and use Disconnect to revoke bank access.',
                              'Forget mapping')) {
                            final next = c.data.copy()..links.remove(a.key);
                            c.commit(next);
                          }
                        }),
                    child: const Text('Forget locally'))),
    ]);
  }
}
