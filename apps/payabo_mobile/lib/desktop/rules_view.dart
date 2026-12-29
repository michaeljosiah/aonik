import 'package:flutter/material.dart';

import '../shared/theme/payabo_colors.dart';
import 'desktop_controller.dart';
import 'dialogs.dart';
import 'spending_view.dart';
import 'statement.dart';
import 'workspace.dart';

const _treatments = {
  'ordinary': 'Category',
  'transfer': 'Own account transfer',
  'refund': 'Refund',
  'held': 'Held for others',
};

String _match(CategoryRule r) =>
    '${r.credit ? "Money in" : "Money out"} · ${r.amount == null ? "Any amount" : pounds(r.amount!)} · ${r.original.isEmpty ? "No category" : r.original}';

List<Posting> _examples(Workspace w, CategoryRule rule) => w.postings.values
    .where((p) =>
        p.active &&
        !p.original.transfer &&
        !p.original.refund &&
        p.original.pence != 0 &&
        CategoryRule.forPosting(p, anyAmount: rule.amount == null) == rule.key)
    .toList()
  ..sort((a, b) => b.original.day.compareTo(a.original.day));

Future<void> editCategoryRule(BuildContext context, DesktopController c,
    [CategoryRule? current]) async {
  final w = c.data;
  final accounts = w.accounts;
  if (accounts.isEmpty) return;
  final values = await ask(
      context,
      current == null ? 'New rule' : 'Edit rule',
      [
        Field('Payee',
            initial: current?.merchant ?? '',
            check: (v) => identifiablePayee(v) ? null : 'Use a specific payee'),
        Field('Account',
            initial: accounts[current?.account ?? c.account] ??
                accounts.values.first,
            options: accounts.values.toList()),
        Field('Direction',
            initial: current?.credit == true ? 'Money in' : 'Money out',
            options: const ['Money out', 'Money in']),
        Field('Original category',
            initial: current?.original ?? 'Payments', optional: true),
        Field('Exact amount (£) · blank for any',
            amount: true,
            optional: true,
            initial: current?.amount == null ? '' : decimal(current!.amount!)),
        Field('Treatment',
            initial: _treatments[current?.treatment] ?? 'Category',
            options: _treatments.values.toList()),
        Field('New category',
            initial: current?.category ?? '',
            optional: true,
            check: (s) =>
                isPlaceholderCategory(s) ? 'Use a specific category' : null),
      ],
      note:
          'Matches the exact payee and original category, ignoring case and extra spaces. A blank original category only matches an empty bank label. Transfers and refunds can use the default category.',
      action: 'Preview');
  if (values == null || !context.mounted) return;
  final treatment =
      _treatments.keys.firstWhere((k) => _treatments[k] == values[5]);
  final rule = CategoryRule(
      accounts.entries.firstWhere((e) => e.value == values[1]).key,
      values[0],
      values[2] == 'Money in',
      values[3],
      parsePence(values[4]),
      values[6].isEmpty && treatment != 'ordinary' ? values[5] : values[6],
      treatment);
  final book = CategoryRuleBook(w);
  final next = book.save(rule, replacing: current);
  final rows = _examples(w, rule);
  final preview = rows
      .take(4)
      .map((p) => '${dateKey(p.original.day)}   ${pounds(p.original.pence)}')
      .join('\n');
  if (!await confirm(
      context,
      'Enable this rule?',
      '${rule.merchant} · ${accounts[rule.account]}\n${_match(rule)}\n${values[5]} → ${rule.category}\n\n'
          '${rows.length} historical matches for comparison only.\n$preview\n'
          '${rule.amount == null ? "This covers every amount and takes precedence over learned matches.\n" : ""}'
          '${treatment == "transfer" ? "Only confirm transfers between your own accounts. They are excluded from spending, income and recurring forecasts.\n" : ""}'
          'Only future transactions will change.',
      'Save rule')) {
    return;
  }
  c.commit(next);
}

class RulesView extends StatefulWidget {
  const RulesView(this.controller, {super.key});
  final DesktopController controller;
  @override
  State<RulesView> createState() => _RulesViewState();
}

class _RulesViewState extends State<RulesView> {
  DesktopController get c => widget.controller;
  String search = '', filter = 'All';
  String? selected;
  late Workspace data;
  late CategoryRuleBook book;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    data = c.data;
    book = CategoryRuleBook(data);
  }

  bool _conflict(CategoryRule rule) =>
      book.conflicts.contains(rule.key) &&
      !data.categoryRules.containsKey(rule.key);

  Future<void> _manageMobile() async {
    final w = c.data.copy();
    final save = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, refresh) => AlertDialog(
                    title: const Text('Mobile split rules'),
                    scrollable: true,
                    content: SizedBox(
                        width: 480,
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                  'One qualifying debit each month. The device amount is capped at the estimated balance. Extra charges go to Mobile extras. Changes apply only to future imports.'),
                              for (final r in w.mobileRules.values) ...[
                                const Divider(height: 24),
                                Text(
                                    '${r.merchant} · ${r.enabled ? "Active" : "Paused"}',
                                    style: Theme.of(ctx).textTheme.titleMedium),
                                Text(
                                    '${w.accounts[r.account]} → ${w.accounts[r.target]} · from ${dateKey(r.start)}'),
                                Text(
                                    '${pounds(r.principal)} device · ${pounds(r.airtime)} airtime · remainder extras'),
                                Wrap(children: [
                                  TextButton(
                                      onPressed: () => refresh(() => r
                                          .change(enabled: !r.enabled)
                                          .save(w, replace: true)),
                                      child:
                                          Text(r.enabled ? 'Pause' : 'Resume')),
                                  TextButton(
                                      onPressed: () async {
                                        final v = await ask(
                                            ctx, 'Edit mobile split', [
                                          Field('Device (£)',
                                              amount: true,
                                              initial: decimal(r.principal)),
                                          Field('Airtime (£)',
                                              amount: true,
                                              initial: decimal(r.airtime))
                                        ]);
                                        if (v != null && ctx.mounted) {
                                          refresh(() => r
                                              .change(
                                                  principal: parsePence(v[0]),
                                                  airtime: parsePence(v[1]))
                                              .save(w, replace: true));
                                        }
                                      },
                                      child: const Text('Edit')),
                                  TextButton(
                                      onPressed: () => refresh(
                                          () => w.mobileRules.remove(r.target)),
                                      child: const Text('Remove'))
                                ])
                              ],
                              if (w.mobileRules.isEmpty)
                                const Text(
                                    'No rules left. Saving preserves past splits.')
                            ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Cancel')),
                      FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Save rules'))
                    ])));
    if (save == true) c.commit(w);
  }

  Future<void> _toggle(CategoryRule r) async {
    if (_conflict(r)) return editCategoryRule(context, c, r);
    c.commit(book.save(r.switched(!r.enabled), replacing: r));
  }

  Future<void> _remove(CategoryRule r) async {
    if (await confirm(
        context,
        'Delete rule?',
        '${r.merchant} · ${_match(r)}\nPayabo will stop learning this match. Saved transactions and other explicit rules stay as they are. You can create a replacement in Rules.',
        'Delete rule')) {
      c.commit(book.remove(r));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!identical(data, c.data)) _load();
    final all = book.rules.values.toList()
      ..sort((a, b) {
        final n = (book.examples[b.key]?.length ?? 0)
            .compareTo(book.examples[a.key]?.length ?? 0);
        return n == 0 ? a.merchant.compareTo(b.merchant) : n;
      });
    final active = all.where((r) => r.enabled).length;
    final visible = all.where((r) {
      if (filter == 'Active' && !r.enabled ||
          filter == 'Paused' && r.enabled ||
          filter == 'Transfers' && r.treatment != 'transfer') {
        return false;
      }
      return normalise(
              '${r.merchant} ${r.category} ${data.accounts[r.account]} ${_match(r)}')
          .contains(search);
    }).toList();
    final focus = visible.where((r) => r.key == selected).firstOrNull ??
        visible.firstOrNull;
    final t = Theme.of(context).textTheme;
    final pending = c.vault.grants
        .fold<int>(0, (n, g) => n + (g['proposals'] as List? ?? []).length);
    final banner = Container(
        decoration: BoxDecoration(
            color: const Color(0xffffefe1),
            borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
        child: Row(children: [
          Expanded(
              child: Wrap(
                  spacing: 20,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                Text('$active active ${active == 1 ? "rule" : "rules"}',
                    style: t.titleLarge),
                Text('Learned from your corrections · Future transactions only',
                    style: t.bodyMedium
                        ?.copyWith(color: PayaboColors.textSecondary)),
              ])),
          TextButton(
              onPressed: () => c.select(page: 13),
              child: const Text('Learning')),
          if (data.mobileRules.isNotEmpty)
            IconButton(
                tooltip: 'Mobile split rules',
                icon: const Icon(Icons.phone_android),
                onPressed: () => c.run(context, _manageMobile)),
          if (pending > 0)
            TextButton(
                onPressed: () => c.select(page: 5),
                child: Text('$pending agent suggestions')),
          if (MediaQuery.sizeOf(context).width > 900)
            Image.asset('assets/images/illustrations/rule_receipts.png',
                width: 112,
                height: 52,
                fit: BoxFit.contain,
                excludeFromSemantics: true)
        ]));
    final filters =
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 4, children: [
        for (final label in ['All', 'Active', 'Paused', 'Transfers'])
          Semantics(
              selected: filter == label,
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      border: Border(
                          bottom: BorderSide(
                              width: 2,
                              color: filter == label
                                  ? PayaboColors.brandPrimary
                                  : Colors.transparent))),
                  child: TextButton(
                      style: TextButton.styleFrom(
                          foregroundColor: filter == label
                              ? PayaboColors.ink
                              : PayaboColors.textSecondary,
                          textStyle:
                              filter == label ? t.titleSmall : t.bodyMedium),
                      onPressed: () => setState(() => filter = label),
                      child: Text(label)))),
      ]),
      const Divider(height: 1),
      const SizedBox(height: 12),
      TextField(
          decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.all(10),
              prefixIconConstraints: BoxConstraints(minWidth: 36),
              hintText: 'Search rules',
              prefixIcon: Icon(Icons.search, size: 18)),
          onChanged: (s) => setState(() => search = normalise(s))),
      const SizedBox(height: 10),
      if (data.rules.isNotEmpty)
        TextButton(
            onPressed: () => c.select(page: 2),
            child: Text(
                'Manage ${data.rules.length} all-account merchant rules in Accounts')),
    ]);
    final empty = Padding(
        padding: const EdgeInsets.all(12),
        child: Text(all.isEmpty
            ? 'Correct a transaction in Categorise to learn a rule, or add a new rule for a known payee.'
            : 'No rules match these filters.'));
    return LayoutBuilder(builder: (_, box) {
      final compact = box.maxWidth < 820 ||
          box.maxHeight < 475 ||
          MediaQuery.textScalerOf(context).scale(14) > 18;
      if (compact) {
        return ListView(children: [
          banner,
          const SizedBox(height: 12),
          filters,
          if (visible.isEmpty) empty,
          for (final r in visible) ...[
            _row(r, selected == r.key),
            if (selected == r.key) _detail(r)
          ]
        ]);
      }
      return Column(children: [
        banner,
        const SizedBox(height: 16),
        Expanded(
            child:
                Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
              flex: 11,
              child: _panel(
                  padding: const EdgeInsets.all(14),
                  child: Column(children: [
                    filters,
                    Expanded(
                        child: visible.isEmpty
                            ? empty
                            : ListView.separated(
                                separatorBuilder: (_, __) =>
                                    const Divider(height: 1),
                                itemCount: visible.length,
                                itemBuilder: (_, i) => _row(
                                    visible[i], visible[i].key == focus?.key)))
                  ]))),
          const SizedBox(width: 16),
          Expanded(
              flex: 10,
              child: _panel(
                  child: focus == null
                      ? const Center(
                          child: Text('Select a rule to see how it works.'))
                      : SingleChildScrollView(
                          key: ValueKey(focus.key), child: _detail(focus))))
        ]))
      ]);
    });
  }

  Widget _panel(
          {required Widget child,
          EdgeInsets padding = const EdgeInsets.all(20)}) =>
      Container(
          padding: padding,
          decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: const Color(0xffe6e4e3)),
              borderRadius: BorderRadius.circular(10)),
          child: child);

  Widget _row(CategoryRule r, bool highlight) {
    final t = Theme.of(context).textTheme;
    final transfer = r.treatment == 'transfer';
    return Material(
        color:
            highlight ? PayaboColors.spendingQuickActionSurface : Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () =>
                setState(() => selected = selected == r.key ? null : r.key),
            child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Row(children: [
                  CircleAvatar(
                      radius: 16,
                      backgroundColor: transfer
                          ? const Color(0xffeae5fa)
                          : r.credit
                              ? const Color(0xffe0f2e6)
                              : const Color(0xffffe1c6),
                      child: Icon(
                          transfer
                              ? Icons.swap_horiz_rounded
                              : r.credit
                                  ? Icons.south_west
                                  : Icons.sell_outlined,
                          size: 16,
                          color: PayaboColors.textSecondary)),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(r.merchant,
                            style: t.titleSmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                        Text(
                            _conflict(r)
                                ? 'Conflicting corrections'
                                : r.category,
                            style: t.bodyMedium
                                ?.copyWith(color: PayaboColors.textSecondary),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                      ])),
                  const SizedBox(width: 6),
                  if (MediaQuery.sizeOf(context).width > 510)
                    SizedBox(
                        width: 88,
                        child: Text(
                            r.amount == null
                                ? 'Any amount'
                                : pounds(r.credit ? r.amount! : -r.amount!),
                            style: t.bodyMedium,
                            overflow: TextOverflow.ellipsis)),
                  if (!_conflict(r))
                    Tooltip(
                        message: r.enabled ? 'Pause rule' : 'Enable rule',
                        child: Switch(
                            value: r.enabled,
                            activeTrackColor: PayaboColors.brandPrimary,
                            onChanged: (_) =>
                                c.run(context, () => _toggle(r)))),
                  const Icon(Icons.chevron_right, size: 18)
                ]))));
  }

  Widget _detail(CategoryRule r) {
    final t = Theme.of(context).textTheme;
    final past = book.examples[r.key] ?? [];
    final hits = book.applied[r.key] ?? [];
    final recent = [...hits, ...past]
      ..sort((a, b) => b.original.day.compareTo(a.original.day));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(r.merchant, style: t.titleLarge)),
        const SizedBox(width: 8),
        OutlinedButton(
            style: OutlinedButton.styleFrom(
                minimumSize: const Size(88, 34),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
                foregroundColor: PayaboColors.ink,
                side: const BorderSide(color: Color(0xffd5d3d2))),
            onPressed: () =>
                c.run(context, () => editCategoryRule(context, c, r)),
            child: const Text('Edit rule')),
      ]),
      Text(
          _conflict(r)
              ? 'Needs review'
              : data.categoryRules.containsKey(r.key)
                  ? 'Saved rule'
                  : 'Learned rule',
          style: t.bodySmall),
      const SizedBox(height: 10),
      for (final (label, value) in [
        ('Account', data.accounts[r.account] ?? 'Unavailable'),
        ('Direction', r.credit ? 'Money in' : 'Money out'),
        ('Bank category', r.original.isEmpty ? 'No category' : r.original),
        ('Amount', r.amount == null ? 'Any amount' : pounds(r.amount!)),
        ('Treatment', _treatments[r.treatment]!),
        ('Category', r.category),
      ]) ...[
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(children: [
              Expanded(
                  flex: 2,
                  child: Text(label,
                      style: t.bodyMedium
                          ?.copyWith(color: PayaboColors.textSecondary))),
              Expanded(flex: 3, child: Text(value, style: t.titleSmall))
            ])),
        const Divider(height: 1)
      ],
      if (_conflict(r))
        const Text(
            'Different corrections match this amount. Edit the rule to decide what to use.'),
      if (r.treatment == 'transfer' || r.treatment == 'held')
        const Text('Excluded from spending, income and recurring forecasts.'),
      if (!r.enabled) const Text('Paused for future entries.'),
      const SizedBox(height: 14),
      Align(
          alignment: Alignment.centerRight,
          child: TextButton(
              onPressed: () => c.run(context, () => _remove(r)),
              child: const Text('Delete rule'))),
      Text('Recent matches', style: t.titleMedium),
      Text('${past.length} manual · ${hits.length} automatic'),
      for (final p in recent.take(6))
        ListTile(
            dense: true,
            titleTextStyle: t.titleSmall,
            subtitleTextStyle: t.bodySmall,
            contentPadding: EdgeInsets.zero,
            title: Text(dateKey(p.original.day)),
            subtitle: Text(
                '${p.autoRule == null ? "Manual" : "Automatic"} · ${data.view(p).category}'),
            trailing: Text(pounds(p.original.pence)),
            onTap: () =>
                c.run(context, () => c.correct(context, data.view(p)))),
      if (recent.length > 6) const Text('Showing the latest six matches.'),
      const SizedBox(height: 10),
      const Text(
          'Editing or pausing a rule leaves past transactions unchanged. Select a match to correct it.')
    ]);
  }
}
