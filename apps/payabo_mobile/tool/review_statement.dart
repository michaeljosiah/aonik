import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:payabo_mobile/desktop/category_review.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/statement_pdf.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

typedef Selection = (DateTime, int);

Future<void> main(List<String> args) async {
  final paths = args.where((v) => !v.startsWith('--')).toList();
  final choices = args.where((v) => v.startsWith('--transfers=')).toList();
  final approval = args.where((v) => v.startsWith('--approve=')).toList();
  if (paths.isEmpty ||
      paths.length > 12 ||
      choices.length > 1 ||
      approval.length > choices.length ||
      args.length != paths.length + choices.length + approval.length) {
    exitCode = 64;
    return;
  }
  try {
    final inputs = <BankStatement>[];
    for (final file in paths) {
      final input = await readStatementPdf(File(file),
          reader: File('build/statement_pdf/PayaboPdf.exe').absolute.path);
      final period = input.period;
      if (period == null || input.accountKey == null) {
        throw const FormatException(
            'Expected a reconciled Barclays monthly statement.');
      }
      inputs.add(input);
      final totals = Spending(input.rows);
      stdout.writeln(
          '${dateKey(period.start)} through ${dateKey(period.end)} · ${input.rows.length} rows · ${input.note}');
      stdout.writeln(
          'In pence: ${period.opening} + ${totals.incoming} - ${totals.outgoing} = ${period.closing}');
    }
    if (choices.isEmpty) return;
    final selected = <Selection>{};
    for (final spec in choices.single.split('=').last.split(',')) {
      final m =
          RegExp(r'^(\d{4}-\d\d-\d\d):(-?[1-9]\d{0,11})$').firstMatch(spec);
      if (m == null || !selected.add((isoDay(m[1]), int.parse(m[2]!)))) {
        throw const FormatException('Use unique day:signed-pence selections.');
      }
    }
    final vault = Vault.local(create: false);
    try {
      final plan = StatementImportPlan.batch(
          vault.load(), vault.revision, inputs, selected);
      stdout.writeln(
          '${plan.newAccount ? "New" : "Existing"} local Barclays account. No sharing changes.');
      for (final id in plan._transfers) {
        final entry = plan._next.view(plan._next.postings[id]!);
        stdout
            .writeln('${dateKey(entry.day)} ${entry.pence} ${entry.category}');
      }
      stdout.writeln('Review ${plan.digest}');
      if (approval.isNotEmpty) {
        plan.commit(vault, approval.single.substring('--approve='.length));
        stdout.writeln('Verified saved statements and transfers.');
      }
    } finally {
      vault.close();
    }
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    exitCode = 1;
  } catch (_) {
    stderr.writeln('Unable to verify statement selection.');
    exitCode = 1;
  }
}

/// Private owner import. All previews and category edits go through the same
/// domain services as desktop. No account is shared by importing a statement.
class StatementImportPlan {
  StatementImportPlan._(this._next, this.digest, this.newAccount,
      this._revision, this._batches, this._transfers);
  final Workspace _next;
  final String digest;
  final bool newAccount;
  final int _revision;
  final Set<String> _batches, _transfers;

  factory StatementImportPlan.batch(Workspace current, int revision,
      List<BankStatement> inputs, Set<Selection> selected) {
    if (inputs.isEmpty || selected.isEmpty) {
      throw const FormatException('Empty review.');
    }
    final first = inputs.first;
    final key = first.accountKey;
    if (key == null ||
        first.suffix == null ||
        inputs.any((s) =>
            s.source != 'Barclays PDF' ||
            s.period == null ||
            s.accountKey != key)) {
      throw const FormatException(
          'Review statements for a single verified Barclays account.');
    }
    var w = current.copy();
    final known = w.batches
        .where((b) => b['statementAccount'] == key)
        .map((b) => b['account'] as String)
        .toSet();
    if (known.length > 1) throw const FormatException('Ambiguous mapping.');
    final account =
        known.firstOrNull ?? w.addAccount('Barclays ••${first.suffix}');
    if (w.links.containsKey(account)) {
      throw const FormatException(
          'Use the desktop to review a linked account.');
    }
    final batchIds = <String>{};
    final evidence = <Object?>[
      'statement-transfer-v2',
      revision,
      key,
      known.firstOrNull
    ];
    for (final input in inputs) {
      final period = input.period!;
      final review = w.preview(account, input.rows);
      if (review.repeat || review.overlap.isNotEmpty) {
        throw const FormatException(
            'Already imported or overlapping statement.');
      }
      w.applyStatement(review, input);
      batchIds.add(w.batches.last['id'] as String);
      evidence.add([
        review.hash,
        dateKey(period.start),
        dateKey(period.end),
        period.opening,
        period.closing
      ]);
    }
    final rows =
        w.postings.values.where((p) => batchIds.contains(p.batch)).toList();
    final ids = <String>{};
    for (final (day, amount) in selected) {
      final matched = rows
          .where((p) => p.original.day == day && p.original.pence == amount);
      if (amount == 0 || matched.length != 1) {
        throw const FormatException(
            'Expected exactly one matching transaction for each selection.');
      }
      final id = matched.single.id;
      ids.add(id);
      final label = amount > 0
          ? 'Transfer In › Own Account'
          : 'Transfer Out › Own Account';
      final currentView = w.view(w.postings[id]!);
      if (!currentView.transfer || currentView.category != label) {
        final group = categoryGroups(w, account: account)
            .where((g) => g.entries.any((e) => e.id == id))
            .singleOrNull;
        if (group == null) {
          throw const FormatException(
              'Classification conflict. Review in Payabo.');
        }
        w = applyCategoryReview(
            w, group.key, {id}, label, ReviewTreatment.transfer);
      }
      evidence.add([dateKey(day), amount, label]);
    }
    for (final row in rows) {
      final e = w.view(w.postings[row.id]!);
      if (e.transfer != ids.contains(row.id)) {
        throw const FormatException(
            'Unexpected automatic transfer. Review in Payabo.');
      }
      evidence.add(e.toJson());
    }
    final digest = sha256.convert(utf8.encode(jsonEncode(evidence))).toString();
    for (final b in w.batches.where((b) => batchIds.contains(b['id']))) {
      b.addAll({
        'reviewDigest': digest,
        'reviewedAt': stamp(),
        'transfers':
            ids.where((id) => w.postings[id]!.batch == b['id']).toList()
      });
    }
    return StatementImportPlan._(
        w, digest, known.isEmpty, revision, batchIds, ids);
  }

  void commit(Vault vault, String approval) {
    if (approval != digest ||
        vault.revision != _revision ||
        vault.needsRefresh) {
      throw const FormatException('Approval is stale or does not match.');
    }
    vault.save(_next);
    final saved = vault.load();
    for (final id in _batches) {
      final batch = saved.batches.singleWhere((b) => b['id'] == id);
      final rows = saved.postings.values.where((p) => p.batch == id).toList();
      if (rows.length != batch['count'] ||
          batch['reviewDigest'] != digest ||
          rows.any(
              (p) => saved.view(p).transfer != _transfers.contains(p.id)) ||
          !saved
              .preview(rows.first.account, rows.map((p) => p.original).toList())
              .repeat) {
        throw const FormatException(
            'Check the saved statement before retrying.');
      }
      final totals = Spending(rows.map(saved.view));
      stdout.writeln(
          '${batch["periodEnd"]}: ${rows.length} rows · ${totals.transfers} transfers · ${totals.incoming} other credits · ${totals.outgoing} other debits (pence)');
    }
  }
}
