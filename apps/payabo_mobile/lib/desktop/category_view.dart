import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../shared/theme/payabo_colors.dart';
import '../shared/widgets/payabo_button.dart';
import '../shared/widgets/payabo_card.dart';
import 'category_review.dart';
import 'desktop_controller.dart';
import 'dialogs.dart';
import 'spending_view.dart';
import 'statement.dart';
import 'workspace.dart';

final _date = DateFormat('d MMM yyyy');

class CategoryView extends StatefulWidget {
  const CategoryView(this.controller, {super.key});
  final DesktopController controller;
  @override
  State<CategoryView> createState() => _CategoryViewState();
}

class _CategoryViewState extends State<CategoryView> {
  DesktopController get c => widget.controller;
  String query = '';
  String filter = 'All';
  Workspace? before, after;
  int changed = 0;

  Future<void> _open(CategoryGroup group, ReviewHint? hint) async {
    final current = c.data;
    final edit = await showDialog<_CategoryEdit>(
        context: context,
        builder: (_) => _CategoryEditor(
            group, current.accounts[group.key.account]!, current, hint));
    if (edit == null || !mounted) return;
    if (!identical(c.data, current)) {
      throw const FormatException('Data changed. Review the group again.');
    }
    final next = applyCategoryReview(
        current, group.key, edit.ids, edit.category, edit.treatment);
    c.commit(next);
    setState(() {
      before = current;
      after = next;
      changed = edit.ids.length;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final groups = categoryGroups(c.data, account: c.account);
    final book = CategoryRuleBook(c.data);
    final hints = {for (final g in groups) g: reviewHint(book, g)};
    final count = groups.fold<int>(0, (v, g) => v + g.entries.length);
    final shown = groups.where((g) {
      if (filter == 'Strong matches' && hints[g]?.strong != true) return false;
      if (filter == 'Needs judgement' && hints[g]?.strong == true) return false;
      if (filter == 'Money in' && !g.key.credit ||
          filter == 'Money out' && g.key.credit ||
          filter == 'Repeated amounts' && g.repeats.isEmpty) {
        return false;
      }
      return g.key.name.contains(query) ||
          g.entries.any((e) => normalise(e.category).contains(query));
    }).toList();
    return ListView(children: [
      PayaboCard(
          backgroundColor: PayaboColors.spendingQuickActionSurface,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Needs categorising · $count', style: theme.titleLarge),
            const SizedBox(height: 4),
            const Text(
                'Payments and unlabelled transactions across all months. Open a payee to review individual entries or repeated amounts.'),
            TextButton.icon(
                onPressed: () => c.select(page: 12),
                icon: const Icon(Icons.tune_rounded),
                label: const Text('Manage automatic rules')),
          ])),
      if (before != null && identical(c.data, after))
        Row(children: [
          Expanded(
              child: Text(
                  'Updated $changed ${changed == 1 ? "transaction" : "transactions"}')),
          TextButton.icon(
              icon: const Icon(Icons.undo),
              label: const Text('Undo last update'),
              onPressed: () => c.run(context, () async {
                    if (!identical(c.data, after)) return;
                    c.commit(before!);
                    setState(() {
                      before = null;
                      after = null;
                    });
                  }))
        ]),
      const SizedBox(height: 14),
      TextField(
          decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search payees or categories'),
          onChanged: (s) => setState(() => query = normalise(s))),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final label in [
          'All',
          'Money out',
          'Money in',
          'Repeated amounts',
          'Strong matches',
          'Needs judgement'
        ])
          ChoiceChip(
              label: Text(label),
              selected: filter == label,
              onSelected: (_) => setState(() => filter = label))
      ]),
      const SizedBox(height: 12),
      if (shown.isEmpty)
        PayaboCard(
            child: Text(count == 0
                ? 'All caught up. No transactions need categorising.'
                : 'No matches. Try another filter or payee.')),
      for (final g in shown)
        Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: PayaboCard(
                padding: EdgeInsets.zero,
                child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                        onTap: () => c.run(context, () => _open(g, hints[g])),
                        child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(children: [
                              CircleAvatar(
                                  backgroundColor: PayaboColors
                                      .spendingMerchantIconWarmSurface,
                                  foregroundColor:
                                      PayaboColors.spendingMerchantIconWarmText,
                                  child: Icon(
                                      g.key.credit
                                          ? Icons.south_west
                                          : Icons.north_east,
                                      size: 19)),
                              const SizedBox(width: 12),
                              Expanded(
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                    Text(
                                        g.name.isEmpty
                                            ? 'Unknown payee'
                                            : g.name,
                                        style: theme.titleMedium),
                                    Text(
                                        '${c.data.accounts[g.key.account]} · ${g.key.credit ? "Money in" : "Money out"} · ${g.entries.length} ${g.entries.length == 1 ? "entry" : "entries"}',
                                        style: theme.bodyMedium),
                                    if (hints[g] case final h?)
                                      Text(
                                          '${h.strong ? "Strong match" : "Check"} · ${h.category} · ${h.reason}',
                                          style: theme.labelLarge),
                                    if (g.repeats.isNotEmpty ||
                                        g.related.isNotEmpty)
                                      Text(
                                          [
                                            if (g.repeats.isNotEmpty)
                                              'Repeated amounts',
                                            if (g.related.isNotEmpty)
                                              '${g.related.length} matching credits'
                                          ].join(' · '),
                                          style: theme.labelMedium?.copyWith(
                                              color: PayaboColors
                                                  .spendingInsightLabel))
                                  ])),
                              const SizedBox(width: 10),
                              Text(pounds(g.total), style: theme.titleMedium),
                              const Icon(Icons.chevron_right)
                            ])))))),
    ]);
  }
}

typedef _CategoryEdit = ({
  Set<String> ids,
  String category,
  ReviewTreatment treatment
});

class _CategoryEditor extends StatefulWidget {
  const _CategoryEditor(this.group, this.account, this.workspace, this.hint);
  final ReviewHint? hint;
  final Workspace workspace;
  final CategoryGroup group;
  final String account;
  @override
  State<_CategoryEditor> createState() => _CategoryEditorState();
}

class _CategoryEditorState extends State<_CategoryEditor> {
  CategoryGroup get g => widget.group;
  final category = TextEditingController();
  late Set<String> selected = {g.entries.first.id};
  ReviewTreatment treatment = ReviewTreatment.ordinary;
  bool get transfer => treatment == ReviewTreatment.transfer;
  String get label => category.text.trim().isNotEmpty
      ? category.text.trim()
      : switch (treatment) {
          ReviewTreatment.transfer => 'Own account transfer',
          ReviewTreatment.refund => 'Refund',
          ReviewTreatment.held => 'Held for others',
          _ => ''
        };

  @override
  void dispose() {
    category.dispose();
    super.dispose();
  }

  void _choose(Iterable<StatementEntry> rows) {
    setState(() => selected = rows.map((e) => e.id).toSet());
  }

  Future<void> _save() async {
    final chosen =
        [...g.entries, ...g.related].where((e) => selected.contains(e.id));
    final out =
        chosen.where((e) => e.pence < 0).fold<int>(0, (s, e) => s - e.pence);
    final incoming =
        chosen.where((e) => e.pence > 0).fold<int>(0, (s, e) => s + e.pence);
    final edit =
        (ids: Set<String>.of(selected), category: label, treatment: treatment);
    final ok = await confirm(
        context,
        'Confirm category update',
        '${widget.account} · ${g.name}\n${selected.length} selected · $label\n'
            '${out > 0 ? "Money out  ${pounds(out)}\n" : ""}${incoming > 0 ? "Money in  ${pounds(incoming)}\n" : ""}'
            '\n${transfer ? "Own-account transfers are excluded from spending, income and recurring forecasts. Confirm that these are your own accounts." : treatment == ReviewTreatment.held ? "Held for others excludes these amounts from personal income, spending and recurring forecasts. Bank balances stay unchanged." : treatment == ReviewTreatment.refund ? "Refunds are excluded from estimated income." : "Only the selected categories will change."}\n'
            'Payabo keeps the originals and learns from consistent corrections for future matches with the same account, payee, direction, original category and amount. Manage this in Rules.',
        'Apply changes');
    if (mounted && ok) Navigator.pop(context, edit);
  }

  Widget _row(StatementEntry e) => CheckboxListTile(
      key: ValueKey(e.id),
      value: selected.contains(e.id),
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: EdgeInsets.zero,
      title: Text(_date.format(e.day)),
      subtitle: Text(e.category),
      secondary:
          Text(pounds(e.pence), style: Theme.of(context).textTheme.titleSmall),
      onChanged: (yes) => setState(() {
            if (yes == true) {
              selected.add(e.id);
            } else {
              selected.remove(e.id);
            }
          }));

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final repeats = g.repeats.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final selectedMain =
        g.entries.where((e) => selected.contains(e.id)).toList();
    final prior = selectedMain.map((e) => g.suggestions[e.pence]).toSet();
    final suggestion = prior.length == 1 ? prior.single : null;
    final invalid = needsCategory(label);
    final total = selectedMain.fold<int>(0, (s, e) => s + e.pence.abs());
    return Dialog(
        insetPadding: const EdgeInsets.all(20),
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 660, maxHeight: 760),
            child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(g.name,
                          style: t.titleLarge,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis),
                      Text(
                          '${widget.account} · ${g.key.credit ? "Money in" : "Money out"} · All months'),
                      const SizedBox(height: 10),
                      Expanded(
                          child: ListView(children: [
                        Wrap(spacing: 8, children: [
                          for (final item in [
                            (ReviewTreatment.ordinary, 'Category'),
                            (ReviewTreatment.transfer, 'Own account transfer'),
                            (ReviewTreatment.held, 'Held for others'),
                            if (g.key.credit) (ReviewTreatment.refund, 'Refund')
                          ])
                            ChoiceChip(
                                label: Text(item.$2),
                                selected: treatment == item.$1,
                                onSelected: (_) => setState(() {
                                      treatment = item.$1;
                                      if (!transfer) {
                                        selected.removeAll(
                                            g.related.map((e) => e.id));
                                      }
                                    }))
                        ]),
                        const SizedBox(height: 12),
                        TextField(
                            controller: category,
                            maxLength: 160,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                                labelText: 'Category name',
                                hintText: transfer
                                    ? 'Own account transfer'
                                    : g.key.credit
                                        ? 'e.g. Salary'
                                        : 'e.g. Household bills',
                                errorText:
                                    invalid && category.text.trim().isNotEmpty
                                        ? 'Choose a more specific category'
                                        : null)),
                        Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                                icon: const Icon(Icons.list_alt),
                                label: const Text('Browse categories'),
                                onPressed: () async {
                                  final picked = await pickCategory(
                                      context, widget.workspace);
                                  if (picked != null && mounted) {
                                    setState(() => category.text = picked);
                                  }
                                })),
                        if (widget.hint case final h?)
                          if (treatment == ReviewTreatment.ordinary)
                            Align(
                                alignment: Alignment.centerLeft,
                                child: ActionChip(
                                    label: Text(
                                        'Use ${h.category} for all ${g.entries.length}'),
                                    onPressed: () => setState(() {
                                          category.text = h.category;
                                          selected = g.entries
                                              .map((e) => e.id)
                                              .toSet();
                                        }))),
                        if (suggestion != null &&
                            treatment == ReviewTreatment.ordinary)
                          Align(
                              alignment: Alignment.centerLeft,
                              child: ActionChip(
                                  label: Text('Previously used · $suggestion'),
                                  onPressed: () => setState(
                                      () => category.text = suggestion))),
                        Text('Select transactions', style: t.titleMedium),
                        if (g.entries.length > 1) ...[
                          const Text(
                              'Select one amount to replace the selection, or tick individual rows.'),
                          Wrap(spacing: 8, runSpacing: 4, children: [
                            ActionChip(
                                label: Text('All ${g.entries.length}'),
                                onPressed: () => _choose(g.entries)),
                            ActionChip(
                                label: const Text('Clear'),
                                onPressed: () => _choose([])),
                            for (final item in repeats)
                              ActionChip(
                                  label: Text(
                                      '${pounds(item.key.abs())} × ${item.value}'),
                                  onPressed: () => _choose(g.entries
                                      .where((e) => e.pence == item.key)))
                          ]),
                        ],
                        if (transfer && g.related.isNotEmpty) ...[
                          const Divider(),
                          Text('Matching credits · optional',
                              style: t.titleMedium),
                          const Text(
                              'These entries are currently income. Select only verified transfers from the same account.'),
                          for (final e in g.related) _row(e),
                        ],
                        const Divider(),
                        for (final e in g.entries) _row(e)
                      ])),
                      const Divider(),
                      Text(
                          '${selected.length} selected · ${g.key.credit ? "In" : "Out"} ${pounds(total)}'
                          '${selected.length > selectedMain.length ? " · In ${pounds(g.related.where((e) => selected.contains(e.id)).fold<int>(0, (s, e) => s + e.pence))}" : ""}',
                          style: t.titleSmall),
                      const SizedBox(height: 6),
                      Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
                        TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Cancel')),
                        PayaboButton(
                            label: 'Review changes',
                            expand: false,
                            size: PayaboButtonSize.sm,
                            onPressed:
                                selectedMain.isEmpty || invalid ? null : _save)
                      ])
                    ]))));
  }
}
