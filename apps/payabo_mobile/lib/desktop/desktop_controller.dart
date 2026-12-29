import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'dialogs.dart';
import 'spending_view.dart';
import 'split_dialog.dart';
import 'statement.dart';
import 'statement_review.dart';
import 'vault.dart';
import 'windows_statement_store.dart';
import 'workspace.dart';

typedef PickRows = Future<StatementInput?> Function();

class DesktopController extends ChangeNotifier {
  DesktopController(this.vault, this.legacy, this.pick);
  final Vault vault;
  final WindowsStatementStore? legacy;
  final PickRows pick;
  Workspace data = Workspace();
  String? account;
  String? beneficiaryId;
  String month = '';
  int tab = 0;
  bool busy = false;

  void load() {
    data = vault.load();
    vault.refreshInsights(data);
    if (!data.accounts.containsKey(account)) account = null;
    month = '';
    notifyListeners();
  }

  void select({int? page, String? period}) {
    tab = page ?? tab;
    month = period ?? month;
    notifyListeners();
  }

  void switchTo(String? id) {
    account = id;
    month = '';
    notifyListeners();
  }

  Future<void> run(BuildContext context, Future<void> Function() work) async {
    if (busy) return;
    busy = true;
    try {
      await work();
    } on FormatException catch (e) {
      if (context.mounted) notice(context, e.message);
    } catch (_) {
      if (context.mounted) {
        notice(context,
            'Unable to complete that action. Check access and try again.');
      }
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  void commit(Workspace next,
      {bool replace = false,
      Json? approval,
      String? combinedDigest,
      InsightBook? archive}) {
    vault.save(next,
        revokeAll: replace,
        approval: approval,
        combinedDigest: combinedDigest,
        restoreInsights: archive);
    data = next;
    if (!data.accounts.containsKey(account) || replace) account = null;
    if (replace) month = '';
    notifyListeners();
  }

  Future<void> migrate(BuildContext context) async {
    final old = legacy;
    if (old == null ||
        !vault.empty ||
        !await old.file.exists() ||
        !context.mounted) {
      return;
    }
    final rows = await old.read();
    if (!context.mounted ||
        !await confirm(
            context,
            'Bring your statement into Payabo?',
            'Your earlier preview has ${rows.length} transactions. Import them into a new account? The original stays on this PC until you remove it.',
            'Import previous data')) {
      return;
    }
    final w = Workspace();
    w.apply(w.preview(w.addAccount('Starling'), rows),
        source: 'Previous preview');
    commit(w);
    load();
    final actual = data.entries(null);
    if (actual.length != rows.length ||
        Spending(actual).net != Spending(rows).net) {
      throw StateError('Migration validation failed.');
    }
    if (context.mounted &&
        await confirm(
            context,
            'Import verified',
            'The new account reopened with matching totals. Remove the previous preview copy?',
            'Remove old copy')) {
      await old.clear();
    }
  }

  Future<String?> chooseAccount(BuildContext context, Workspace w,
      {bool create = false}) async {
    if (!create && account != null && w.profile(account!).type.cash) {
      return account;
    }
    final cash = w.accounts.keys.where((i) => w.profile(i).type.cash).toList();
    if (!create && cash.isEmpty && w.accounts.isNotEmpty) {
      throw const FormatException(
          'Add a cash account first. Use Accounts for card statements and other balances.');
    }
    if (!create && cash.length == 1) return cash.single;
    if (!create && cash.isNotEmpty) {
      final choice = await ask(
          context,
          'Choose account',
          [
            Field('Account',
                initial: w.accounts[cash.first]!,
                options: cash.map((k) => w.accounts[k]!).toList())
          ],
          action: 'Continue');
      return choice == null
          ? null
          : w.accounts.entries.firstWhere((e) => e.value == choice.first).key;
    }
    final name = await ask(
        context,
        'Add account',
        [
          Field('Account name', initial: w.accounts.isEmpty ? 'Starling' : ''),
          if (create)
            Field('Account type',
                initial: AccountType.current.label,
                options: AccountType.values.map((t) => t.label).toList())
        ],
        note: 'This account uses pounds sterling (GBP).',
        action: 'Continue');
    if (name == null) return null;
    final created = w.addAccount(name.first);
    if (create) {
      w.configure(
          created,
          AccountProfile(
              AccountType.values.singleWhere((t) => t.label == name.last)));
    }
    return created;
  }

  Future<void> addAccount(BuildContext context) async {
    final next = data.copy();
    final id = await chooseAccount(context, next, create: true);
    if (id != null) {
      commit(next);
      switchTo(id);
    }
  }

  Future<void> importStatement(BuildContext context) async {
    final input = await pick();
    if (input == null || !context.mounted) return;
    final statement = await prepareStatement(context, input);
    if (statement == null || !context.mounted) return;
    final rows = statement.rows;
    final next = data.copy();
    final id = await statementDestination(context, next, statement);
    if (id == null || !context.mounted) return;
    if (!next.profile(id).type.cash) {
      throw const FormatException(
          'Use Import card CSV in Accounts for a credit card.');
    }
    final link = next.links[id];
    if (link != null &&
        rows.any(
            (e) => dateKey(e.day).compareTo(link['cutover'] as String) >= 0)) {
      throw const FormatException(
          'This export overlaps an active feed. Import only dates before the cutover or disconnect the feed first.');
    }
    final review = next.preview(id, rows);
    if (review.repeat) {
      throw const FormatException('This statement is already in this account.');
    }
    final keep = <int>{};
    final overlap = review.overlap;
    if (overlap.isNotEmpty) {
      final proceed = await showDialog<bool>(
          context: context,
          builder: (c) => StatefulBuilder(
              builder: (c, refresh) => AlertDialog(
                      title: Text('${overlap.length} possible duplicates'),
                      content: SizedBox(
                          width: 500,
                          height: 360,
                          child: Column(children: [
                            const Text(
                                'These match saved dates, merchants and amounts. Tick only additional purchases you want to keep.'),
                            Expanded(
                                child: ListView.builder(
                                    itemCount: overlap.length,
                                    itemBuilder: (_, i) => CheckboxListTile(
                                        title: Text(overlap[i].merchant),
                                        subtitle: Text(
                                            '${dateKey(overlap[i].day)} · ${pounds(overlap[i].pence)}'),
                                        value: keep.contains(i),
                                        onChanged: (on) => refresh(() {
                                              if (on == true) {
                                                keep.add(i);
                                              } else {
                                                keep.remove(i);
                                              }
                                            })))),
                          ])),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(c, false),
                            child: const Text('Cancel')),
                        FilledButton(
                            onPressed: () => Navigator.pop(c, true),
                            child: Text(
                                'Continue with ${review.additions.length + keep.length}')),
                      ])));
      if (proceed != true || !context.mounted) return;
    }
    final continuity = next.statementContinuity(id, statement);
    next.applyStatement(review, statement, keep: keep);
    final batch = next.batches.last;
    final selected = next.postings.values
        .where((p) => p.batch == batch['id'])
        .map(next.view)
        .toList()
      ..sort((a, b) => b.day.compareTo(a.day));
    if (!await reviewStatement(context, statement, next.accounts[id]!, selected,
        overlap.length - keep.length,
        continuity: continuity)) {
      return;
    }
    commit(next);
    switchTo(id);
    select(page: 0);
  }

  Future<void> manual(BuildContext context) async {
    final w = data.copy();
    final id = await chooseAccount(context, w);
    if (id == null || !context.mounted) return;
    final f = await ask(
        context,
        'Add transaction',
        [
          Field('Date', initial: dateKey(DateTime.now()), check: validateDate),
          const Field('Merchant'),
          const Field('Category (optional)', optional: true),
          const Field('Amount (£)', amount: true),
          const Field('Type',
              options: [
                'Spending',
                'Money in',
                'Refund',
                'Transfer out',
                'Transfer in'
              ],
              initial: 'Spending'),
        ],
        note: 'Saved locally in ${w.accounts[id]}. No payment will be made.');
    if (f == null) return;
    if (!w.profile(id).type.cash) {
      throw const FormatException(
          'Use Accounts to record a valuation, card statement or repayment.');
    }
    final amount = parsePence(f[3])!;
    w.addManual(
        id,
        StatementEntry(
            DateTime.parse('${f[0]}T00:00:00Z'),
            f[1],
            f[2].isEmpty ? 'Uncategorised' : f[2],
            {'Spending', 'Transfer out'}.contains(f.last) ? -amount : amount,
            f.last.startsWith('Transfer'),
            refund: f.last == 'Refund'));
    commit(w);
    switchTo(id);
    select(page: 1);
  }

  Future<void> split(BuildContext context, String id, {String? loan}) async {
    final next = await editSplit(context, data, id, loan: loan);
    if (next != null) commit(next);
  }

  bool offersSplit(String id) =>
      data.purchases.containsKey(id) ||
      data.repayments[id]?.parts.isNotEmpty == true ||
      data.canSplit(data.postings[id]!);

  Future<void> correct(BuildContext context, StatementEntry e) async {
    if (data.allocated(e.id) && offersSplit(e.id)) return split(context, e.id);
    if (data.repayments.containsKey(e.id) ||
        data.profile(data.postings[e.id]!.account).type == AccountType.card &&
            e.pence > 0) {
      throw const FormatException(
          'Manage repayments in Accounts. Statement credits retain their reviewed treatment.');
    }
    final w = data.copy();
    final p = w.postings[e.id]!;
    final fields = await ask(
        context,
        e.merchant,
        [
          Field('Category', initial: e.category),
          Field('Treatment',
              options: [
                'As imported',
                'Transfer',
                'Held for others',
                'Ordinary',
                if (e.pence > 0) 'Refund'
              ],
              initial: switch (p.kind) {
                'transfer' => 'Transfer',
                'held' => 'Held for others',
                'ordinary' => 'Ordinary',
                'refund' => 'Refund',
                _ => 'As imported'
              }),
          const Field('Apply to',
              options: [
                'This transaction',
                'Merchant rule',
                'Use original or rule',
                'Remove merchant rule'
              ],
              initial: 'This transaction'),
          Field('Merchant display name (this account)',
              initial: w.aliasFor(p) ?? '', optional: true),
        ],
        note:
            '${w.accounts[p.account]} · ${p.source} · ${pounds(e.pence)}\n${e.reason}. Original category: ${p.original.category}.\nPayabo learns exact future matches from corrections. Review or pause them in Rules. Merchant rules apply across all accounts, including history. Individual corrections take priority.');
    if (fields == null) return;
    final alias = fields[3].isEmpty ? null : fields[3];
    if (alias != w.aliasFor(p)) {
      w.nameMerchant(p.account, e.merchant, alias);
      if (fields[0] == e.category &&
          fields[2] == 'This transaction' &&
          fields[1] ==
              switch (p.kind) {
                'held' => 'Held for others',
                'ordinary' => 'Ordinary',
                'refund' => 'Refund',
                'transfer' => 'Transfer',
                _ => 'As imported'
              }) {
        commit(w);
        return;
      }
    }
    p.autoRule = null;
    p.kind = switch (fields[1]) {
      'As imported' => null,
      'Held for others' => 'held',
      _ => fields[1].toLowerCase()
    };
    p.override = fields[2] == 'This transaction' ? fields.first : null;
    if (fields[2] == 'Merchant rule') {
      w.rules[normalise(e.merchant)] = fields.first;
    }
    if (fields[2] == 'Remove merchant rule') {
      w.rules.remove(normalise(e.merchant));
    }
    commit(w);
  }

  Future<void> backup(BuildContext context) async {
    final file = await FilePickerWindows().saveFile(
        fileName: 'Payabo-${dateKey(DateTime.now())}.payabo',
        type: FileType.custom,
        allowedExtensions: const ['payabo']);
    if (file == null) return;
    final target = File(file);
    if (!file.toLowerCase().endsWith('.payabo') || await target.exists()) {
      throw const FormatException(
          'Choose a new .payabo file to keep existing backups safe.');
    }
    if (vault.needsRefresh) {
      throw const FormatException('Reload before making a backup.');
    }
    final backup = await PortableBackup.create(data, insights: vault.insights);
    await target.create(exclusive: true);
    await target.writeAsBytes(backup.bytes, flush: true);
    await PortableBackup.read(await target.readAsBytes(), backup.key);
    if (!context.mounted) return;
    await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (c) => AlertDialog(
                title: const Text('Save your recovery key'),
                scrollable: true,
                content: SizedBox(
                    width: 460,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Text(
                          'Your encrypted backup was verified. Keep this key in a separate password manager. Payabo cannot recover it.'),
                      const SizedBox(height: 18),
                      SelectableText(backup.key),
                    ])),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text('I saved the key'))
                ]));
  }

  Future<void> restore(BuildContext context) async {
    final file = await FilePickerWindows()
        .pickFiles(type: FileType.custom, allowedExtensions: const ['payabo']);
    if (file == null || !context.mounted) return;
    final f = await ask(
        context, 'Unlock backup', [const Field('Recovery key', secret: true)],
        action: 'Review');
    if (f == null) return;
    InsightBook? archive;
    final restored = await PortableBackup.read(
        await File(file.files.single.path!).readAsBytes(), f.first,
        onInsights: (book) => archive = book);
    if (!context.mounted ||
        !await confirm(
            context,
            'Replace local data?',
            'Restore ${restored.accounts.length} accounts with ${restored.postings.length} entries. Current data will be replaced and agent grants revoked. Disconnect bank feeds first.',
            'Restore')) {
      return;
    }
    if (data.links.isNotEmpty) {
      throw const FormatException(
          'Disconnect active bank feeds before restoring.');
    }
    commit(restored, replace: true, archive: archive);
    load();
  }
}
