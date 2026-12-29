import 'package:flutter/material.dart';

import '../shared/theme/payabo_colors.dart';
import 'desktop_controller.dart';
import 'dialogs.dart';
import 'spending_view.dart';
import 'statement.dart';
import 'workspace.dart';

Future<void> editBeneficiary(BuildContext context, DesktopController c,
    [Beneficiary? old]) async {
  final w = c.data;
  final today = calendarDay(DateTime.now());
  final info = await ask(
      context,
      old == null ? 'Add beneficiary' : 'Edit beneficiary',
      [
        Field('Name', initial: old?.name ?? ''),
        if (old == null)
          Field('Source account',
              options: w.accounts.values.toList(),
              initial: w.accounts[c.account] ?? w.accounts.values.first),
        Field('Opening date (optional)',
            optional: true,
            initial: old?.start == null ? '' : dateKey(old!.start!),
            check: (v) =>
                validateDate(v) ??
                (v.compareTo(dateKey(today)) > 0
                    ? 'Choose today or earlier'
                    : null)),
        Field('Amount held at start of day (£)',
            optional: true,
            signed: true,
            amount: true,
            allowZero: true,
            initial: old?.start == null ? '' : decimal(old!.opening)),
        Field('Personal net worth and forecast',
            initial:
                old?.reserve == true ? 'Deduct positive balance' : 'Track only',
            options: const ['Track only', 'Deduct positive balance'])
      ],
      note:
          'Leave both opening fields blank for recorded movement only. To deduct a reserve, confirm the opening and all activity since then. Avoid double counting a manual debt.',
      action: 'Choose categories');
  if (info == null || !context.mounted) return;
  final account = old?.account ??
      w.accounts.entries.firstWhere((a) => a.value == info[1]).key;
  final date = info[info.length - 3], amount = info[info.length - 2];
  final reserve = info.last == 'Deduct positive balance';
  if (date.isEmpty != amount.isEmpty || (reserve && date.isEmpty)) {
    throw const FormatException(
        'Enter both an opening date and amount before deducting a reserve.');
  }
  final chosen = <String, BeneficiaryLink>{};
  final choices = <(String, String), String>{};
  for (final source in {account, ...w.accounts.keys}) {
    final taken = {
      for (final b in w.beneficiaries.values)
        if (b.id != old?.id) ...?b.links[source]?.labels
    };
    for (final label in old?.links[source]?.labels ?? <String>{}) {
      choices[(source, label)] = label;
    }
    for (final e in w.entries(source)) {
      final label = normalise(e.category);
      if (e.held && !e.transfer && !taken.contains(label)) {
        choices[(source, label)] = e.category;
      }
    }
  }
  if (choices.isEmpty) {
    throw const FormatException(
        'Mark activity as Held for others first. Use Combine with to join existing beneficiaries.');
  }
  const options = ['Skip', 'Receipt or payout', 'Expense'];
  final kinds = await ask(
      context,
      'Link held categories',
      [
        for (final k in choices.keys)
          Field('${w.accounts[k.$1]} · ${choices[k]}',
              options: options,
              initial: old?.links[k.$1]?.expenses.contains(k.$2) == true
                  ? options[2]
                  : old?.links[k.$1]?.labels.contains(k.$2) == true
                      ? options[1]
                      : options[0])
      ],
      note:
          'Choose categories on ${w.accounts[account]} and any other bank. Only held entries count. Skip all categories on a secondary account to unlink it. The opening covers every linked account together.',
      action: 'Preview');
  if (kinds == null || !context.mounted) return;
  final keys = choices.keys.toList();
  for (final source in w.accounts.keys) {
    final labels = <String>[], expenses = <String>[];
    for (final (i, k) in keys.indexed) {
      if (k.$1 != source || kinds[i] == options.first) continue;
      labels.add(k.$2);
      if (kinds[i] == options.last) expenses.add(k.$2);
    }
    if (labels.isNotEmpty) chosen[source] = BeneficiaryLink(labels, expenses);
  }
  final primary = chosen.remove(account);
  if (primary == null) {
    throw FormatException(
        'Choose at least one category on ${w.accounts[account]}.');
  }
  final b = Beneficiary(old?.id ?? newId(), account, info.first, primary.labels,
      expenses: primary.expenses,
      additional: chosen,
      start: date.isEmpty ? null : isoDay(date),
      opening: parsePence(amount) ?? 0,
      reserve: reserve);
  final next = w.copy();
  b.save(next);
  final statement = BeneficiaryStatement(next, b, today);
  if (await confirm(
      context,
      'Save ${b.name}?',
      '${b.sources(w)} · ${statement.rows.length} entries through ${dateKey(today)}\n'
          'Receipts   ${pounds(statement.received)}\nPayouts   ${pounds(statement.paid)}\nExpenses   ${pounds(statement.expenses)}\n'
          '${statement.reconciled ? "Outstanding" : "Recorded movement"}   ${pounds(statement.balance)}\n'
          '${b.start == null ? "" : "Combined opening  ${pounds(b.opening)} on ${dateKey(b.start!)}. Check that this covers all linked banks.\n"}'
          'Personal reserve   ${pounds(statement.reserved)}\n\nThe bank balance stays unchanged.',
      'Save beneficiary')) {
    c.beneficiaryId = b.id;
    c.commit(next);
    if (c.account != null && c.account != account) c.switchTo(account);
  }
}

class BeneficiaryView extends StatefulWidget {
  const BeneficiaryView(this.c, {super.key});
  final DesktopController c;
  @override
  State<BeneficiaryView> createState() => _BeneficiaryViewState();
}

class _BeneficiaryViewState extends State<BeneficiaryView> {
  String? selected;
  String? month;
  String filter = 'All';
  DateTime? through;
  @override
  Widget build(BuildContext context) {
    final c = widget.c, w = c.data, t = Theme.of(context).textTheme;
    final people = w.beneficiaries.values
        .where((b) => c.account == null || b.accounts.contains(c.account))
        .toList();
    final today = calendarDay(DateTime.now());
    if (people.isEmpty) {
      return ListView(children: [
        const SizedBox(height: 38),
        const Icon(Icons.people_outline,
            size: 42, color: PayaboColors.brandPrimary),
        const SizedBox(height: 14),
        Text('Track money you manage for others',
            style: t.titleLarge, textAlign: TextAlign.center),
        const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
                'Mark receipts, payments and expenses as Held for others in Transactions. Choose Add beneficiary to link their categories to a person.',
                textAlign: TextAlign.center)),
        Center(
            child: TextButton(
                onPressed: () => c.select(page: 1),
                child: const Text('Go to transactions')))
      ]);
    }
    final b = people
            .where((p) => p.id == (selected ?? c.beneficiaryId))
            .firstOrNull ??
        people.last;
    final s = BeneficiaryStatement(w, b, through ?? today);
    final months = s.months;
    final period = months.where((m) => m['month'] == month).firstOrNull;
    final rows = s.rows.reversed
        .where((r) =>
            period == null ||
            (r['day'] as String).startsWith(period['month'] as String))
        .where((r) => filter == 'All' || r['role'] == filter.toLowerCase())
        .toList();
    final metrics = [
      ('Received', s.received),
      ('Paid out', s.paid),
      ('Expenses', s.expenses),
      (s.reconciled ? 'Outstanding' : 'Recorded movement', s.balance)
    ];
    return ListView.builder(
        key: ValueKey((b.id, filter, through, month)),
        itemCount: rows.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final p in people)
                          ChoiceChip(
                              label: Text('${p.name} · ${p.sources(w)}'),
                              selected: b.id == p.id,
                              onSelected: (_) => setState(() {
                                    selected = p.id;
                                    month = null;
                                    filter = 'All';
                                  })),
                        TextButton.icon(
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            label: const Text('Edit beneficiary'),
                            onPressed: () => c.run(
                                context, () => editBeneficiary(context, c, b))),
                        for (final other
                            in w.beneficiaries.values.where(b.canCombine))
                          TextButton.icon(
                              icon: const Icon(Icons.merge, size: 16),
                              label: Text('Combine with ${other.name}'),
                              onPressed: () => c.run(context, () async {
                                    final next = w.copy();
                                    final combined = next.beneficiaries[b.id]!
                                        .combine(next,
                                            next.beneficiaries[other.id]!);
                                    final summary = BeneficiaryStatement(
                                        next, combined, today);
                                    if (await confirm(
                                        context,
                                        'Keep one statement for ${b.name}?',
                                        '${combined.sources(next)}\n${other.name} will join ${b.name}. Both sets of held categories will follow this person. No bank entries change.\n\n${summary.description}\nCombined reserve  ${pounds(summary.reserved)}',
                                        'Combine beneficiaries')) {
                                      c.beneficiaryId = b.id;
                                      c.commit(next);
                                      if (mounted) {
                                        setState(() {
                                          selected = b.id;
                                          month = null;
                                          filter = 'All';
                                        });
                                      }
                                    }
                                  })),
                        TextButton(
                            onPressed: () => c.run(context, () async {
                                  if (await confirm(
                                      context,
                                      'Remove ${b.name}?',
                                      'This removes the category links and any reserve. Transactions stay held for others.',
                                      'Remove beneficiary')) {
                                    c.commit(
                                        w.copy()..beneficiaries.remove(b.id));
                                  }
                                }),
                            child: const Text('Remove')),
                      ]),
                  const SizedBox(height: 12),
                  Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: const Color(0xffe5e4e0)),
                          borderRadius: BorderRadius.circular(12)),
                      child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 24,
                          runSpacing: 16,
                          children: [
                            for (final (label, amount) in metrics)
                              Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(label, style: t.bodyMedium),
                                    const SizedBox(height: 5),
                                    Text(pounds(amount),
                                        style: t.headlineMedium)
                                  ])
                          ])),
                  const SizedBox(height: 12),
                  if (b.additional.isNotEmpty) ...[
                    Text('All linked banks · ${b.sources(w)}',
                        style: t.titleMedium),
                    if (c.account != null)
                      const Text(
                          'This statement includes all linked banks even when one account is selected.'),
                    const SizedBox(height: 8),
                    Wrap(spacing: 12, runSpacing: 8, children: [
                      for (final group
                          in s.breakdown(period?['month'] as String?))
                        Card(
                            elevation: 0,
                            color: Colors.white,
                            child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                          '${w.accounts[group["accountId"]]} · ${period?["month"] ?? "All activity"}',
                                          style: t.titleSmall),
                                      Text(
                                          'Received  ${pounds(group["receipt"] as int)}'),
                                      Text(
                                          'Paid out  ${pounds(group["payout"] as int)}'),
                                      Text(
                                          'Expenses  ${pounds(group["expense"] as int)}'),
                                      Text(
                                          'Net  ${pounds(group["movement"] as int)}',
                                          style: t.titleMedium)
                                    ])))
                    ]),
                  ],
                  if (months.isNotEmpty)
                    Card(
                        elevation: 0,
                        color: Colors.white,
                        child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Wrap(
                                      alignment: WrapAlignment.spaceBetween,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Text('Monthly reconciliation',
                                            style: t.titleLarge),
                                        DropdownButton<String>(
                                            value:
                                                period?['month'] as String? ??
                                                    '',
                                            items: [
                                              const DropdownMenuItem(
                                                  value: '',
                                                  child: Text('All activity')),
                                              for (final m in months)
                                                DropdownMenuItem(
                                                    value: m['month'] as String,
                                                    child: Text(
                                                        m['month'] as String))
                                            ],
                                            onChanged: (v) => setState(() {
                                                  month = v;
                                                  filter = 'All';
                                                }))
                                      ]),
                                  if (period != null) ...[
                                    Text(
                                        'Received ${pounds(period["receipt"] as int)}   −   Expenses ${pounds(period["expense"] as int)}   −   Payouts ${pounds(period["payout"] as int)}',
                                        style: t.titleSmall),
                                    Text(
                                        'Movement ${pounds(period["movement"] as int)}${s.reconciled ? " · Opening ${pounds(period["opening"] as int)} · Closing ${pounds(period["closing"] as int)}" : ""}',
                                        style: t.titleLarge),
                                    if (period['receipt'] == 0)
                                      const Text(
                                          'No receipt recorded this month. Check coverage.'),
                                  ],
                                  for (final item in (period == null
                                          ? s.rows.fold(
                                              <String, int>{},
                                              (map, r) => map
                                                ..update(
                                                    r['category'] as String,
                                                    (v) =>
                                                        v +
                                                        (r['amount'] as int),
                                                    ifAbsent: () =>
                                                        r['amount'] as int))
                                          : period['routes']
                                              as Map<String, int>)
                                      .entries)
                                    Padding(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 4),
                                        child: Row(children: [
                                          Expanded(child: Text(item.key)),
                                          Text(pounds(item.value),
                                              style: t.titleSmall?.copyWith(
                                                  color: item.value > 0
                                                      ? const Color(0xff007869)
                                                      : null))
                                        ])),
                                  Text(
                                      'Totals above cover the full statement. The month filters the breakdown and entries below.',
                                      style: t.bodySmall)
                                ]))),
                  Text(s.reconciled
                      ? 'Opening ${pounds(b.opening)} on ${dateKey(b.start!)} · Personal reserve ${pounds(s.reserved)}'
                      : b.start == null
                          ? 'Outstanding unknown. Use Edit beneficiary to set the opening date and amount across all linked banks. No reserve deducted.'
                          : 'This date is before the opening balance.'),
                  Text(
                      'Check for missing entries. Nearby receipts show timing only. The running balance includes all linked entries.',
                      style: t.bodySmall),
                  const SizedBox(height: 12),
                  Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final f in ['All', 'Receipt', 'Payout', 'Expense'])
                          ChoiceChip(
                              label: Text(f),
                              selected: filter == f,
                              onSelected: (_) => setState(() => filter = f)),
                        TextButton.icon(
                            icon: const Icon(Icons.calendar_today_outlined,
                                size: 16),
                            label: Text('Through ${dateKey(through ?? today)}'),
                            onPressed: () async {
                              final chosen = await showDatePicker(
                                  context: context,
                                  initialDate: through ?? today,
                                  firstDate: DateTime(1900),
                                  lastDate: DateTime.now());
                              if (chosen != null && mounted) {
                                setState(() => through = calendarDay(chosen));
                              }
                            })
                      ]),
                  if (rows.isEmpty)
                    const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('No entries for this selection.')),
                  const SizedBox(height: 8),
                ]);
          }
          final row = rows[i - 1], p = w.postings[row['id']]!;
          return Material(
              color: Colors.white,
              child: ListTile(
                  leading: CircleAvatar(
                      radius: 16,
                      backgroundColor: const Color(0xfff5eee6),
                      child: Icon(
                          switch (row['role']) {
                            'receipt' => Icons.south_west,
                            'expense' => Icons.receipt_long_outlined,
                            _ => Icons.north_east
                          },
                          size: 16,
                          color: PayaboColors.textSecondary)),
                  title: Text('${row["day"]} · ${row["category"]}',
                      style: t.titleSmall),
                  subtitle: Text(
                      '${w.accounts[p.account]} · ${row["merchant"]} · ${row["role"]}${row.containsKey("receiptDate") ? " · Receipt nearby on ${row["receiptDate"]}" : ""}',
                      style: t.bodySmall),
                  trailing: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(pounds(row['amount'] as int), style: t.titleSmall),
                        Text('Running ${pounds(row["balance"] as int)}',
                            style: t.bodySmall)
                      ]),
                  onTap: () =>
                      c.run(context, () => c.correct(context, w.view(p)))));
        });
  }
}
