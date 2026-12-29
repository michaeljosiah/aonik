import 'package:flutter/material.dart';

import '../shared/widgets/payabo_button.dart';
import 'dialogs.dart';
import 'spending_view.dart';
import 'statement.dart';
import 'workspace.dart';

Future<BankStatement?> prepareStatement(
    BuildContext context, StatementInput input) async {
  if (input is BankStatement) return input;
  final csv = input as StatementCsv;
  if (csv.format != StatementFormat.custom) return csv.read();
  final options = [
    '—',
    for (final (i, name) in csv.headers.indexed) '${i + 1} · $name'
  ];
  Field field(String name, List<String> aliases) {
    final index = csv.headers.indexWhere((h) => aliases.contains(normalise(h)));
    return Field(name, initial: options[index + 1], options: options);
  }

  final values = await ask(
      context,
      'Match statement columns',
      [
        field('Transaction date',
            ['date', 'transaction date', 'posted date', 'booking date']),
        field('Payee or description', [
          'merchant',
          'description',
          'payee',
          'memo',
          'counter party',
          'details'
        ]),
        field('Signed amount',
            ['amount', 'amount (gbp)', 'value', 'transaction amount']),
        field('Money out',
            ['money out', 'debit', 'debit amount', 'paid out', 'withdrawal']),
        field('Money in',
            ['money in', 'credit', 'credit amount', 'paid in', 'deposit']),
        field('Category (optional)', ['category', 'spending category'])
      ],
      note:
          'GBP only · Use day/month/year or year-month-day. Select a signed amount (negative for spending) or both money columns. Leave unused fields blank.',
      action: 'Preview');
  if (values == null) return null;
  int? at(int i) =>
      values[i] == options.first ? null : options.indexOf(values[i]) - 1;
  return csv.read(StatementColumns(at(0) ?? -1, at(1) ?? -1,
      amount: at(2), debit: at(3), credit: at(4), category: at(5)));
}

Future<String?> statementDestination(
    BuildContext context, Workspace w, BankStatement statement) async {
  final key = statement.accountKey;
  final bank = statement.bank;
  final suffix = statement.suffix == null ? '' : ' ••${statement.suffix}';
  if (key != null) {
    final known = w.batches
        .where((b) => b['statementAccount'] == key)
        .map((b) => b['account'] as String)
        .toSet();
    if (known.length > 1) {
      throw const FormatException('This file matches more than one account.');
    }
    if (known.length == 1 && w.accounts.containsKey(known.single)) {
      return known.single;
    }
  }
  final eligible = w.accounts.keys.where((id) {
    if (!w.profile(id).type.cash) return false;
    final link = w.links[id];
    if (bank == 'Barclays' &&
        link != null &&
        (const {'Starling Direct', 'Monzo Direct'}.contains(link['provider']) ||
            !normalise(link['name'] as String? ?? '').contains('barclays'))) {
      return false;
    }
    if (bank == 'Starling' && link?['provider'] == 'Monzo Direct') return false;
    return !w.batches.any((b) =>
        b['account'] == id &&
        ((key != null &&
                b['statementAccount'] != null &&
                b['statementAccount'] != key) ||
            (bank == 'Starling' &&
                const {'Barclays CSV', 'Barclays PDF'}.contains(b['source'])) ||
            (bank == 'Barclays' && b['source'] == 'Starling CSV')));
  }).toList();
  if (eligible.length == 1 &&
      bank == 'Starling' &&
      w.accounts.length == 1 &&
      w.batches.any((b) =>
          b['account'] == eligible.single && b['source'] == 'Starling CSV')) {
    return eligible.single;
  }
  if (eligible.isNotEmpty) {
    final choices = [
      'Create new account',
      for (final id in eligible) 'Use · ${w.accounts[id]}'
    ];
    final result = await ask(context, 'Choose destination',
        [Field('GBP account', initial: choices.first, options: choices)],
        note:
            '${statement.source}$suffix · ${statement.rows.length} transactions. Choose the account that owns this statement.',
        action: 'Continue');
    if (result == null || !context.mounted) return null;
    final index = choices.indexOf(result.single);
    if (index > 0) return eligible[index - 1];
  }
  final label = bank == 'Bank' ? '' : '$bank$suffix';
  final name = await ask(
      context,
      'New statement account',
      [
        Field('Account name',
            initial: w.accounts.values.contains(label) ? '' : label)
      ],
      note:
          '${statement.source} · GBP · ${statement.rows.length} transactions. This account stays local unless you share it.',
      action: 'Continue');
  return name == null ? null : w.addAccount(name.single);
}

Future<bool> reviewStatement(BuildContext context, BankStatement statement,
    String destination, List<StatementEntry> rows, int skipped,
    {String? continuity}) async {
  final sums = Spending(rows);
  return await showDialog<bool>(
          context: context,
          builder: (c) {
            final theme = Theme.of(c);
            final size = MediaQuery.sizeOf(c);
            final isPdf = statement.source.endsWith('PDF');
            return AlertDialog(
                insetPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                title: Text('Review ${statement.source}'),
                content: SizedBox(
                    width: 650,
                    height: (size.height * 0.58).clamp(180, 520).toDouble(),
                    child: ListView.builder(
                        itemCount: rows.length + 1,
                        itemBuilder: (_, i) {
                          if (i == 0) {
                            return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('$destination  ·  ${period(rows)}',
                                      style: theme.textTheme.titleMedium),
                                  if (statement.period case final p?) ...[
                                    Text(
                                        'Statement  ${dateKey(p.start)} – ${dateKey(p.end)}'),
                                    Text(
                                        'Opening  ${pounds(p.opening)}     Closing  ${pounds(p.closing)}'),
                                    if (continuity != null) Text(continuity),
                                  ],
                                  const SizedBox(height: 10),
                                  Wrap(spacing: 20, runSpacing: 8, children: [
                                    Text(
                                        '${rows.length} new  ·  $skipped skipped'),
                                    Text('Money in  ${pounds(sums.incoming)}'),
                                    Text('Spending  ${pounds(sums.outgoing)}'),
                                    if (sums.transfers + sums.held > 0)
                                      Text(
                                          '${sums.transfers} transfers and ${sums.held} held excluded')
                                  ]),
                                  if (statement.bank == 'Card')
                                    Text(statement.note ?? ''),
                                  if (isPdf)
                                    Padding(
                                        padding: const EdgeInsets.only(top: 10),
                                        child: Text(
                                            'Check every row and both totals against the original PDF before saving. ${statement.note ?? ""}',
                                            style: theme.textTheme.bodyMedium
                                                ?.copyWith(
                                                    fontWeight:
                                                        FontWeight.w600))),
                                  const Divider(height: 24)
                                ]);
                          }
                          final row = rows[i - 1];
                          return ListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: Text(row.merchant),
                              subtitle: Text(
                                  '${dateKey(row.day)} · ${row.category}${row.transfer ? " · Transfer" : row.held ? " · Held" : row.refund ? " · Refund" : ""}'),
                              trailing: Text(pounds(row.pence),
                                  style: theme.textTheme.titleSmall));
                        })),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('Cancel')),
                  PayaboButton(
                      label: 'Import transactions',
                      size: PayaboButtonSize.sm,
                      expand: false,
                      onPressed: () => Navigator.pop(c, true))
                ]);
          }) ??
      false;
}
