import 'package:flutter/material.dart';

import 'dialogs.dart';
import 'spending_view.dart';
import 'statement.dart';
import 'workspace.dart';

Future<Workspace?> editSplit(BuildContext context, Workspace w, String entry,
        {String? loan}) =>
    showDialog<Workspace>(
        context: context, builder: (_) => _SplitDialog(w, entry, loan));

class _SplitDialog extends StatefulWidget {
  const _SplitDialog(this.w, this.entry, this.loan);
  final Workspace w;
  final String entry;
  final String? loan;

  @override
  State<_SplitDialog> createState() => _SplitDialogState();
}

class _Line {
  _Line([this.label, this.value = '']);
  String? label;
  String value;
}

class _SplitDialogState extends State<_SplitDialog> {
  late final w = widget.w;
  late final id = widget.entry;
  late final p = w.postings[id]!;
  late final old = w.repayments[id] ?? w.purchases[id];
  late final loans = w.accounts.keys.where((a) {
    final profile = w.profile(a);
    return profile.type.debt &&
        profile.type != AccountType.card &&
        (profile.funding == null || profile.funding == p.account);
  }).toList();
  late String loan = w.repayments[id]?.account ?? widget.loan ?? '';
  late String principal =
      w.repayments[id] == null ? '' : decimal(w.repayments[id]!.principal);
  late final lines = old == null
      ? [_Line(), if (loan.isEmpty) _Line()]
      : [
          for (final line in old!.parts.entries)
            _Line(line.key, decimal(line.value))
        ];

  Future<void> choose(_Line line) async {
    final label = await pickCategory(context, w, expensesOnly: true);
    if (mounted && label != null) setState(() => line.label = label);
  }

  Workspace restored() => w.copy()
    ..purchases.remove(id)
    ..undoRepayment(id);

  Future<void> undo() async {
    if (await confirm(
            context,
            'Remove split?',
            'Restore the original payment and remove any linked principal from the loan estimate.',
            'Remove') &&
        mounted) {
      Navigator.pop(context, restored());
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = p.original;
    final debt = loan.isEmpty ? 0 : parsePence(principal.trim());
    final costs = [for (final line in lines) parsePence(line.value.trim())];
    final spend = costs.whereType<int>().fold<int>(0, (a, b) => a + b);
    final gap = -e.pence - spend - (debt ?? 0);
    final labels = lines.map((l) => l.label).whereType<String>().toSet();
    final stale = old != null && !old!.current(w);
    final error = stale
        ? 'Bank details changed. Remove this split and review the payment again.'
        : loan.isNotEmpty && (debt == null || debt <= 0)
            ? 'Enter the principal shown on your bill.'
            : lines.length < (loan.isEmpty ? 2 : 1)
                ? 'Add another category or select a loan.'
                : labels.length != lines.length
                    ? 'Choose a different category for each line.'
                    : costs.any((n) => n == null || n <= 0)
                        ? 'Enter a positive amount for every line or remove unused lines.'
                        : gap != 0
                            ? 'The split must equal the posted payment.'
                            : null;
    final ready = error == null;
    final theme = Theme.of(context);
    return AlertDialog(
        title: const Text('Split payment'),
        scrollable: true,
        content: SizedBox(
            width: 550,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('${e.merchant}  ·  ${pounds(-e.pence)}',
                      style: theme.textTheme.titleMedium),
                  Text('${w.accounts[p.account]}  ·  ${dateKey(e.day)}'),
                  if (w.repayments[id]?.automatic == true)
                    const Text(
                        'Automatic mobile split · Editing changes only this bill. Manage future splits in Rules.'),
                  const SizedBox(height: 18),
                  DropdownButtonFormField<String>(
                      initialValue: loan,
                      isExpanded: true,
                      decoration: const InputDecoration(
                          labelText: 'Loan or finance account'),
                      items: [
                        const DropdownMenuItem(
                            value: '', child: Text('Spending only')),
                        for (final a in loans)
                          DropdownMenuItem(
                              value: a,
                              child: Text(w.accounts[a]!,
                                  overflow: TextOverflow.ellipsis))
                      ],
                      onChanged: (a) => setState(() => loan = a ?? '')),
                  if (loan.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                        initialValue: principal,
                        decoration: const InputDecoration(
                            labelText: 'Principal (£)',
                            helperText:
                                'Only this amount reduces the estimated balance.',
                            helperMaxLines: 2),
                        onChanged: (s) => setState(() => principal = s)),
                  ],
                  const SizedBox(height: 16),
                  Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('Spending', style: theme.textTheme.titleSmall),
                        if (lines
                            .every((l) => l.label == null && l.value.isEmpty))
                          TextButton.icon(
                              icon: const Icon(Icons.smartphone),
                              label: const Text('Mobile bill'),
                              onPressed: () => setState(() {
                                    lines
                                      ..clear()
                                      ..addAll([
                                        for (final name in mobileCategories)
                                          _Line(name)
                                      ]);
                                  }))
                      ]),
                  for (final line in lines)
                    Padding(
                        key: ObjectKey(line),
                        padding: const EdgeInsets.only(top: 10),
                        child: Row(children: [
                          Expanded(
                              flex: 3,
                              child: OutlinedButton(
                                  onPressed: () => choose(line),
                                  child: Text(line.label ?? 'Choose category',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis))),
                          const SizedBox(width: 8),
                          Expanded(
                              flex: 2,
                              child: TextFormField(
                                  initialValue: line.value,
                                  decoration: const InputDecoration(
                                      labelText: 'Amount (£)'),
                                  onChanged: (s) =>
                                      setState(() => line.value = s))),
                          IconButton(
                              tooltip: 'Remove line',
                              icon: const Icon(Icons.remove_circle_outline),
                              onPressed: lines.length == 1
                                  ? null
                                  : () => setState(() => lines.remove(line)))
                        ])),
                  Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                          icon: const Icon(Icons.add),
                          label: const Text('Add category'),
                          onPressed: lines.length >= 12
                              ? null
                              : () => setState(() => lines.add(_Line())))),
                  const Divider(),
                  Text(
                      'Spending ${pounds(spend)}   ·   Principal ${pounds(debt ?? 0)}',
                      style: theme.textTheme.titleSmall),
                  Text(
                      gap == 0
                          ? 'Fully allocated'
                          : gap > 0
                              ? '${pounds(gap)} left to allocate'
                              : '${pounds(-gap)} over the payment',
                      style: theme.textTheme.titleMedium?.copyWith(
                          color: gap < 0
                              ? theme.colorScheme.error
                              : theme.colorScheme.primary)),
                  Text(error ??
                      'Applies to this payment only. The bank entry and reported balances stay unchanged.')
                ])),
        actions: [
          if (old != null)
            TextButton(onPressed: undo, child: const Text('Remove split')),
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: !ready
                  ? null
                  : () {
                      final next = restored();
                      next.splitPayment(
                          id,
                          {
                            for (final (i, line) in lines.indexed)
                              line.label!: costs[i]!
                          },
                          target: loan.isEmpty ? null : loan,
                          principal: debt!);
                      Navigator.pop(context, next);
                    },
              child: const Text('Save split'))
        ]);
  }
}
