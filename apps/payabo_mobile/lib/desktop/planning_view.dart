import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../shared/theme/payabo_colors.dart';
import '../shared/widgets/payabo_card.dart';
import 'commitment_view.dart';
import 'compass_goal.dart';
import 'compass_programme.dart';
import 'desktop_controller.dart';
import 'dialogs.dart';
import 'insights.dart';
import 'planning.dart';
import 'recurrence.dart';
import 'spending_view.dart';
import 'statement.dart';
import 'workspace.dart';

class PlanningView extends StatefulWidget {
  const PlanningView(this.controller, {super.key});
  final DesktopController controller;
  @override
  State<PlanningView> createState() => _PlanningViewState();
}

class _PlanningViewState extends State<PlanningView> {
  final now = DateTime.now();
  final opening = TextEditingController();
  final credits = TextEditingController(text: '0');
  final costs = TextEditingController(text: '0');
  final omitted = <String>{};
  @override
  void dispose() {
    opening.dispose();
    credits.dispose();
    costs.dispose();
    super.dispose();
  }

  Future<void> _catalogue() async {
    final c = widget.controller;
    final next = c.data.copy();
    final picked = await pickCategory(context, next, manage: true);
    if (picked == null || !mounted) return;
    if (picked.isNotEmpty) {
      final existing = next.budgets.keys
          .where((k) => normalise(k) == normalise(picked))
          .firstOrNull;
      await _edit(false, existing, picked);
      return;
    }
    const top = '(Top level)';
    final values = await ask(
        context,
        'New category',
        [
          const Field('Name'),
          Field('Parent category', initial: top, options: [
            top,
            ...next.categoryNames.where((v) =>
                !v.contains(categorySeparator) && !isPlaceholderCategory(v))
          ])
        ],
        note:
            'Choose a parent to add a subcategory. Existing transactions keep their labels.');
    if (values == null) return;
    next.createCategory(values.first,
        parent: values.last == top ? null : values.last);
    c.commit(next);
  }

  Future<void> _edit(bool goal, [String? name, String? suggested]) async {
    final controller = widget.controller;
    final w = controller.data.copy();
    final old = w.goals[name];
    final values = await ask(
        context,
        goal ? 'Savings goal' : 'Monthly budget',
        [
          Field(goal ? 'Goal name' : 'Spending category',
              initial: name ?? suggested ?? ''),
          Field(goal ? 'Target (£)' : 'Monthly limit (£)',
              amount: true,
              initial: name == null
                  ? ''
                  : decimal(goal ? old!.target : w.budgets[name]!)),
          if (goal)
            Field('Saved so far (£)',
                amount: true,
                allowZero: true,
                initial: decimal(old?.saved ?? 0)),
        ],
        note: goal
            ? 'Track a target manually. No money will move.'
            : 'Use a category from Spending. Limits repeat every calendar month across all accounts.');
    if (values == null) return;
    final title = values.first;
    final keys = goal ? w.goals.keys : w.budgets.keys;
    if (keys.any((k) => k != name && normalise(k) == normalise(title))) {
      throw const FormatException('That name is already used.');
    }
    if (goal) {
      w.replaceSavingsGoal(
          name, title, parsePence(values[1])!, parsePence(values[2])!);
    } else {
      w.budgets.remove(name);
      w.putBudget(title, parsePence(values[1])!);
    }
    controller.commit(w);
  }

  Future<void> _planGoal(String name) async {
    final controller = widget.controller;
    final w = controller.data.copy();
    if (w.isSplitGoal(name)) {
      throw const FormatException(
          'Space allocation goals are not manual programmes.');
    }
    final old = w.goalProgrammes[name];
    String? checkDate(String raw) {
      try {
        GoalProgramme.parseDay(raw);
        return null;
      } on FormatException {
        return 'Use a valid YYYY-MM-DD date';
      }
    }

    final values = await ask(
        context,
        'Compass plan: $name',
        [
          Field('Start date (YYYY-MM-DD)',
              initial: old == null
                  ? GoalProgramme.date(DateTime.now())
                  : GoalProgramme.date(old.start),
              check: checkDate),
          Field('Target date (YYYY-MM-DD)',
              initial: old == null ? '' : GoalProgramme.date(old.deadline),
              check: checkDate),
          Field('Monthly contribution (£)',
              amount: true,
              initial: old == null ? '' : decimal(old.monthlyContribution)),
          Field('Priority (1 highest)',
              initial: (old?.priority ?? 1).toString(),
              options: [for (var n = 1; n <= 20; n++) n.toString()]),
          Field(
              'Does the recorded saved amount reflect confirmed savings since the start date?',
              initial: old?.confirmedProgress == true ? 'Confirmed' : 'Not yet confirmed',
              options: const ['Not yet confirmed', 'Confirmed']),
        ],
        note:
            'A plan is a forecast, not proof of savings. No money moves. Saving this plan upgrades the local workspace format; use this version of Payabo and matching local tools.');
    if (values == null) return;
    w.setGoalProgramme(name,
        start: GoalProgramme.parseDay(values[0]),
        deadline: GoalProgramme.parseDay(values[1]),
        monthlyContribution: parsePence(values[2])!,
        priority: int.parse(values[3]),
        confirmedProgress: values[4] == 'Confirmed');
    controller.commit(w);
  }

  String _goalPlanText(Workspace w, String name) {
    final programme = w.goalProgrammes[name]!;
    final goal = w.goals[name]!;
    final result = programme.review(goal.target, goal.saved, DateTime.now());
    final track = switch (result.track) {
      GoalTrack.unknown => 'Actual savings not confirmed',
      GoalTrack.onTrack => 'On track against milestones',
      GoalTrack.behind => 'Behind milestone',
      GoalTrack.complete => 'Target reached',
      GoalTrack.overdue => 'Target date passed',
    };
    return 'Compass · ${pounds(programme.monthlyContribution)}/month · target ${GoalProgramme.date(programme.deadline)}\n'
        '$track · expected by today ${pounds(result.expectedByToday)}'
        '${result.requiredMonthly == null ? '' : ' · required monthly ${pounds(result.requiredMonthly!)}'}';
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final w = controller.data;
    final spaceSettings = w.links.values
        .where((l) => l['spaceSync'] != null)
        .singleOrNull?['spaceSync'];
    final split = spaceSettings?['split'];
    final entries = w.entries(null);
    final t = Theme.of(context).textTheme;
    final month = controller.month.isEmpty
        ? dateKey(now).substring(0, 7)
        : controller.month;
    final next = DateTime.utc(now.year, now.month + 1);
    final detected =
        detectSeries(Insights(w, w.accounts.keys.toSet(), calendarDay(now)));
    final bills = schedule(detected.where((s) => !s.incoming), next,
        DateTime.utc(now.year, now.month + 2, 0));
    String keyFor(Due bill) => '${bill.series.id}/${dateKey(bill.day)}';
    final input = [opening, credits, costs]
        .map((c) => parsePence(c.text.trim()))
        .toList();
    final forecast = input.contains(null) || input[1]! < 0 || input[2]! < 0
        ? null
        : Projection(input[0]!, input[1]!, input[2]!, [
            for (final b in bills)
              if (!omitted.contains(keyFor(b)))
                Commitment(b.series.last.merchant, b.series.amount, b.day.day,
                    b.series.history.length)
          ]);
    Widget targets(bool goal) {
      final names = goal ? w.goals.keys : w.budgets.keys;
      return PayaboCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            children: [
              Text(goal ? 'Savings goals' : 'Monthly budgets · $month',
                  style: t.titleLarge),
              if (!goal)
                TextButton.icon(
                    onPressed: () => controller.run(context, _catalogue),
                    icon: const Icon(Icons.folder_outlined),
                    label: const Text('Categories')),
              TextButton.icon(
                  onPressed: () => controller.run(context, () => _edit(goal)),
                  icon: const Icon(Icons.add),
                  label: Text(goal ? 'Add goal' : 'Add budget')),
            ]),
        if (!goal && names.isNotEmpty)
          Text(
              '${pounds(total(w.budgets.values))} planned · ${pounds(total(names.map((name) => spentOn(entries, name, month))))} spent in budgeted categories',
              style: t.titleMedium),
        if (names.isEmpty)
          Text(goal
              ? 'Track progress towards a purchase or emergency fund.'
              : 'Set a limit for a spending category.'),
        if (goal && split != null)
          Text(
              '${w.accounts[split["space"]]} · ${spaceSettings["enabled"] != true || split["paused"] == true ? "Allocation paused" : "Daily allocation"}\n'
              'First ${pounds(split["firstTarget"] as int)} to ${split["first"]}, then the rest to ${split["remainder"]}. Editing either goal pauses the split. These goals do not add to assets.'),
        for (final name in names)
          Builder(builder: (context) {
            final amount =
                goal ? w.goals[name]!.saved : spentOn(entries, name, month);
            final total = goal ? w.goals[name]!.target : w.budgets[name]!;
            return Column(children: [
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  onTap: () => controller.run(context, () => _edit(goal, name)),
                  title: Text(name),
                  subtitle: Text(
                      '${pounds(amount)} of ${pounds(total)} · ${amount > total ? "${pounds(amount - total)} over" : "${pounds(total - amount)} remaining"}'),
                  trailing: IconButton(
                      tooltip: 'Remove $name',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => controller.run(context, () async {
                            if (!await confirm(
                                context,
                                'Remove $name?',
                                'Your transaction history will be kept.',
                                'Remove')) {
                              return;
                            }
                            final updated = w.copy();
                            if (goal) {
                              updated.removeSavingsGoal(name);
                            } else {
                              updated.budgets.remove(name);
                            }
                            controller.commit(updated);
                          }))),
              if (goal && !w.isSplitGoal(name))
                Row(children: [
                  if (w.goalProgrammes.containsKey(name))
                    Expanded(
                        child:
                            Text(_goalPlanText(w, name), style: t.bodySmall)),
                  TextButton.icon(
                      onPressed: () =>
                          controller.run(context, () => _planGoal(name)),
                      icon: const Icon(Icons.flag_outlined),
                      label: Text(w.goalProgrammes.containsKey(name)
                          ? 'Edit plan'
                          : 'Plan goal')),
                ]),
              LinearProgressIndicator(
                  value: (amount / total).clamp(0, 1),
                  minHeight: 7,
                  color: !goal && amount > total
                      ? PayaboColors.statusDanger
                      : PayaboColors.primary,
                  backgroundColor: PayaboColors.surfaceWarmAccent),
            ]);
          }),
      ]));
    }

    return ListView(children: [
      const Text(
          'All accounts · Budgets use your selected month, or this month by default.'),
      const SizedBox(height: 14),
      CommitmentView(controller),
      const SizedBox(height: 16),
      targets(false),
      const SizedBox(height: 16),
      targets(true),
      const SizedBox(height: 16),
      PayaboCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Cash flow · ${DateFormat.yMMMM().format(next)}',
            style: t.titleLarge),
        const SizedBox(height: 10),
        const Text(
            'Scenario only. Set the balance at the start of next month and your expected totals. Exclude selected bills from other costs.'),
        const SizedBox(height: 18),
        Wrap(spacing: 12, runSpacing: 14, children: [
          for (final item in [
            (opening, 'Opening balance'),
            (credits, 'Expected credits'),
            (costs, 'Other costs')
          ])
            SizedBox(
                width: 195,
                child: TextField(
                    controller: item.$1,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                        labelText: item.$2,
                        prefixText: '£ ',
                        floatingLabelBehavior: FloatingLabelBehavior.always)))
        ]),
        const SizedBox(height: 20),
        Text('Likely recurring payments', style: t.titleMedium),
        const Text(
            'Based on at least three recent matching payments. Check estimates against your actual bills. Incomplete imports may miss costs.'),
        if (bills.isEmpty)
          const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('No matching patterns in your history.')),
        for (final b in bills)
          CheckboxListTile(
              title: Text(
                  '${b.series.last.merchant} · ${pounds(b.series.amount)}'),
              subtitle: Text(
                  'Around ${dateKey(b.day)} · ${b.series.history.length} ${b.series.frequency.name} matches · ${w.accounts[b.series.account]}'),
              value: !omitted.contains(keyFor(b)),
              onChanged: (v) => setState(() {
                    if (v == true) {
                      omitted.remove(keyFor(b));
                    } else {
                      omitted.add(keyFor(b));
                    }
                  })),
        const Divider(),
        const SizedBox(height: 12),
        Text(
            forecast == null
                ? 'Enter a starting balance and valid amounts for a projection.'
                : 'Projected closing balance   ${pounds(forecast.closing)}   ·   Includes ${pounds(forecast.recurring)} of recurring costs',
            style: t.titleMedium),
      ])),
    ]);
  }
}
