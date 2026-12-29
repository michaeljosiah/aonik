import 'package:flutter/material.dart';

import '../shared/theme/payabo_colors.dart';
import 'desktop_controller.dart';
import 'dialogs.dart';
import 'spending_view.dart';
import 'statement.dart';
import 'workspace.dart';

const weeklyReviewPrompt =
    'Use Payabo to check coverage, learning patterns, contextual matches and outstanding suggestions for the permitted accounts. Use list_merchant_profiles, review_recurring_payments and get_recurring_evidence to check the past year. Compare current and historical patterns. Group reliable corrections, merchant names and proposed policy improvements into one payabo_propose_category_batch. Leave ambiguous cases for me, explain the evidence, never enable automatic mode without my approval and do not duplicate pending changes.';

class LearningView extends StatelessWidget {
  const LearningView(this.c, {super.key});
  final DesktopController c;

  Future<void> _edit(BuildContext context, LearningPattern pattern) async {
    final r = pattern.policy;
    String? day(String s) =>
        int.tryParse(s) != null && int.parse(s) >= 1 && int.parse(s) <= 31
            ? null
            : 'Use days 1 to 31';
    final v = await ask(
        context,
        'Review pattern',
        [
          Field('Minimum (£)', amount: true, initial: decimal(r.low)),
          Field('Maximum (£)', amount: true, initial: decimal(r.high)),
          Field('First day of month', initial: '${r.first}', check: day),
          Field('Last day of month', initial: '${r.last}', check: day),
          Field('Mode',
              options: const ['review', 'automatic', 'paused'], initial: r.mode)
        ],
        note:
            '${r.source.merchant} · ${r.source.category}\nKeep the reference amount ${pounds(r.source.amount!)} in the range. Automatic requires both conditions and consistent evidence. Exact rules keep priority.',
        action: 'Preview');
    if (v == null || !context.mounted) return;
    final next = c.data.copy();
    final policy = r.edit(parsePence(v[0])!, parsePence(v[1])!, int.parse(v[2]),
        int.parse(v[3]), v[4]);
    policy.validate(next);
    next.learningPolicies[r.id] = policy;
    final book = CategoryRuleBook(next).learning;
    final updated = book.patterns[r.id];
    if (policy.mode == 'automatic' && updated?.blocked != false) {
      throw const FormatException(
          'Conflicting or insufficient evidence. Narrow the range or choose review mode.');
    }
    final candidates = book
        .review({policy.source.account})
        .where((pair) => pair.$2.pattern.policy.id == policy.id)
        .length;
    if (await confirm(
        context,
        'Save ${policy.mode} mode?',
        '${policy.source.merchant} → ${policy.source.category} (${policy.source.treatment})\n'
            '${pounds(policy.low)} to ${pounds(policy.high)} · days ${policy.first}–${policy.last}\n'
            '${pattern.history.length} corrections · $candidates current review candidates.\n'
            'Existing transactions stay unchanged. Held payments and transfers are excluded from personal totals.',
        'Save pattern')) {
      c.commit(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = c.data, t = Theme.of(context).textTheme;
    final accounts = c.account == null ? w.accounts.keys.toSet() : {c.account!};
    final learning = CategoryRuleBook(w).learning;
    final patterns = learning.patterns.values
        .where((p) => accounts.contains(p.policy.source.account))
        .toList()
      ..sort((a, b) => b.months.compareTo(a.months));
    final candidates = learning.review(accounts).toList()
      ..sort((a, b) => b.$1.original.day.compareTo(a.$1.original.day));
    final today = calendarDay(DateTime.now());
    final stats = LabelAccuracy(w, accounts, today);
    final corrections = stats.corrections.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final due = w.lastLearningReview == null ||
        today.difference(isoDay(w.lastLearningReview)).inDays >= 7;
    return ListView.builder(
        itemCount: 1 + patterns.length + candidates.length,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                      child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Category accuracy · last 90 days',
                                    style: t.titleLarge),
                                const SizedBox(height: 8),
                                Wrap(spacing: 22, runSpacing: 8, children: [
                                  Text('${stats.eligible} transactions'),
                                  Text('${stats.applied} tracked predictions'),
                                  Text('${stats.corrected} corrected'),
                                  if (stats.retained != null)
                                    Text('${stats.retained}% unchanged',
                                        style: t.titleMedium),
                                ]),
                                if (stats.retained != null)
                                  Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 10),
                                      child: LinearProgressIndicator(
                                          value: stats.retained! / 100)),
                                const Text(
                                    'Tracks new rule matches by transaction date. An unchanged label may still need checking.'),
                                if (corrections.isNotEmpty)
                                  Text(
                                      'Most corrected · ${corrections.take(3).map((c) => "${c.key} (${c.value})").join(" · ")}'),
                                SwitchListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: const Text(
                                        'Require stronger evidence for learned labels'),
                                    subtitle: const Text(
                                        'Across all accounts, wait for three months of consistent corrections before using a learned exact match. Saved rules keep working.'),
                                    value: w.cautiousLearning,
                                    onChanged: (v) => c.run(context, () async {
                                          c.commit(
                                              w.copy()..cautiousLearning = v);
                                        })),
                              ]))),
                  Container(
                      decoration: BoxDecoration(
                          color: const Color(0xffffefe1),
                          borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.all(16),
                      child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 16,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                                '${patterns.length} patterns · ${candidates.length} possible matches',
                                style: t.titleLarge),
                            Text(due
                                ? 'Weekly review due'
                                : 'Reviewed ${w.lastLearningReview}'),
                            TextButton(
                                onPressed: () => c.run(context, () async {
                                      c.commit(w.copy()
                                        ..lastLearningReview = dateKey(today));
                                    }),
                                child: const Text('Mark reviewed'))
                          ])),
                  const SizedBox(height: 10),
                  const Text(
                      'Payabo looks for similar amounts across at least three months. Exact rules come first. Wider matches start in review mode.'),
                  ExpansionTile(
                      title: Text('How scoring and weekly agent review work',
                          style: t.titleSmall),
                      children: [
                        const Text(
                            'Fit score out of 100. Same account, payee, bank category and direction earn 40 points. Amount adds 30, timing 20 and six months of evidence 10. Automatic mode requires 90 or more with both conditions and no conflict.'),
                        const SizedBox(height: 10),
                        const Text(
                            'Use this prompt with your paired agent on a weekly schedule. No external schedule is started by Payabo.'),
                        const SelectableText(weeklyReviewPrompt),
                        if (w.skippedMatches.isNotEmpty)
                          TextButton(
                              onPressed: () => c.run(context, () async {
                                    c.commit(w.copy()..skippedMatches.clear());
                                  }),
                              child: Text(
                                  'Restore ${w.skippedMatches.length} skipped entries'))
                      ]),
                  if (patterns.isEmpty)
                    const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text(
                            'No repeated corrections across three months yet. Review exact matches in Rules.')),
                  const SizedBox(height: 10)
                ]);
          }
          if (i <= patterns.length) {
            final p = patterns[i - 1], r = p.policy, s = r.source;
            return Card(
                elevation: 0,
                color: Colors.white,
                child: ExpansionTile(
                    key: ValueKey(r.id),
                    leading: CircleAvatar(
                        radius: 17,
                        backgroundColor: const Color(0xffffede0),
                        child: Icon(
                            s.credit ? Icons.south_west : Icons.north_east,
                            size: 16,
                            color: PayaboColors.spendingInsightLabel)),
                    title: Text('${s.merchant} · ${s.category}',
                        style: t.titleMedium),
                    subtitle: Text(
                        '${w.accounts[s.account]} · ${p.months} months · ${p.history.length} examples · ${pounds(r.low)}–${pounds(r.high)} · days ${r.first}–${r.last} · ${p.blocked ? "Needs review" : r.mode}'),
                    childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          '${s.credit ? "Money in" : "Money out"} · ${s.original} → ${s.treatment} · Reference ${pounds(s.amount!)}'),
                      if (p.blocked)
                        const Text(
                            'Automation blocked. Check conflicting decisions or missing evidence.'),
                      Wrap(spacing: 8, children: [
                        TextButton(
                            onPressed: () =>
                                c.run(context, () => _edit(context, p)),
                            child: const Text('Review pattern')),
                        if (p.saved)
                          TextButton(
                              onPressed: () => c.run(context, () async {
                                    if (await confirm(
                                        context,
                                        'Remove settings?',
                                        'This pattern returns to review only. Exact rules and saved entries stay unchanged.',
                                        'Remove settings')) {
                                      c.commit(w.copy()
                                        ..learningPolicies.remove(r.id));
                                    }
                                  }),
                              child: const Text('Remove settings'))
                      ]),
                      for (final e in (p.history.toList()
                            ..sort((a, b) =>
                                b.original.day.compareTo(a.original.day)))
                          .take(6))
                        Text(
                            '${dateKey(e.original.day)}     ${pounds(e.original.pence)} · ${w.view(e).category}')
                    ]));
          }
          final (entry, match) = candidates[i - patterns.length - 1];
          final e = w.view(entry), s = match.pattern.policy.source;
          return Card(
              elevation: 0,
              color: Colors.white,
              child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            '${dateKey(e.day)} · ${e.merchant} · ${pounds(e.pence)}',
                            style: t.titleMedium),
                        Text(
                            '${match.score}/100 · ${s.category} (${s.treatment}) · ${w.accounts[entry.account]}'),
                        Text(match.reason, style: t.bodySmall),
                        Wrap(spacing: 10, children: [
                          TextButton(
                              onPressed: () => c.run(context, () async {
                                    if (!await confirm(
                                        context,
                                        'Apply this correction?',
                                        '${e.merchant} · ${pounds(e.pence)}\n${e.category} → ${s.category} (${s.treatment})\nThis also teaches an exact future match.',
                                        'Apply correction')) {
                                      return;
                                    }
                                    final next = w.copy();
                                    final target = next.postings[entry.id]!;
                                    target.override = s.category;
                                    target.kind = s.treatment == 'ordinary'
                                        ? null
                                        : s.treatment;
                                    c.commit(next);
                                  }),
                              child: const Text('Apply suggestion')),
                          TextButton(
                              onPressed: () =>
                                  c.run(context, () => c.correct(context, e)),
                              child: const Text('Correct manually')),
                          TextButton(
                              onPressed: () => c.run(context, () async {
                                    c.commit(
                                        w.copy()..skippedMatches.add(entry.id));
                                  }),
                              child: const Text('Skip entry'))
                        ])
                      ])));
        });
  }
}
