import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';

import '../shared/theme/payabo_colors.dart';
import '../shared/theme/payabo_radii.dart';
import '../shared/theme/payabo_spacing.dart';
import '../shared/theme/payabo_theme.dart';
import '../shared/widgets/payabo_button.dart';
import '../shared/widgets/payabo_card.dart';
import '../shared/widgets/payabo_wordmark.dart';
import 'accounts_view.dart';
import 'agent_view.dart';
import 'bank_view.dart';
import 'beneficiary_view.dart';
import 'category_view.dart';
import 'desktop_controller.dart';
import 'dialogs.dart';
import 'intelligence_view.dart';
import 'learning_view.dart';
import 'overview_view.dart';
import 'planning_view.dart';
import 'rules_view.dart';
import 'spending_view.dart';
import 'workspace.dart';

class PayaboDesktop extends StatelessWidget {
  const PayaboDesktop({super.key, required this.open});
  final DesktopController Function() open;
  @override
  Widget build(BuildContext context) => MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Payabo',
      theme: _desktopTheme(),
      home: _Home(open));

  ThemeData _desktopTheme() {
    final base = buildPayaboTheme(offline: true);
    final t = base.textTheme.apply(
        bodyColor: const Color(0xff182037),
        displayColor: const Color(0xff11182e));
    return base.copyWith(
        visualDensity: VisualDensity.compact,
        filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xffd94808),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)))),
        chipTheme: base.chipTheme.copyWith(
            selectedColor: const Color(0xffffe4d1),
            backgroundColor: Colors.white,
            side: const BorderSide(color: Color(0xffe6e4e2)),
            showCheckmark: false,
            labelStyle: t.titleSmall
                ?.copyWith(fontSize: 12, fontWeight: FontWeight.w600)),
        listTileTheme: ListTileThemeData(
            titleTextStyle: t.titleMedium?.copyWith(fontSize: 14),
            subtitleTextStyle: t.bodySmall
                ?.copyWith(fontSize: 12, color: const Color(0xff626b7c)),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10))),
        textTheme: t.copyWith(
            displayLarge: t.displayLarge?.copyWith(fontSize: 28),
            displayMedium: t.displayMedium?.copyWith(
                fontSize: 24, letterSpacing: -.8, fontWeight: FontWeight.w800),
            bodyMedium: t.bodyMedium?.copyWith(fontSize: 13, height: 1.45),
            bodySmall: t.bodySmall?.copyWith(fontSize: 12, height: 1.4),
            titleSmall: t.titleSmall
                ?.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
            headlineLarge: t.headlineLarge?.copyWith(fontSize: 21),
            headlineMedium: t.headlineMedium?.copyWith(fontSize: 18),
            titleLarge: t.titleLarge
                ?.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
            titleMedium: t.titleMedium?.copyWith(fontSize: 14),
            bodyLarge: t.bodyLarge?.copyWith(fontSize: 13)),
        dividerTheme:
            const DividerThemeData(color: Color(0xffebe9e7), thickness: 1),
        textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(
                foregroundColor: PayaboColors.spendingInsightLabel)));
  }
}

class _Home extends StatefulWidget {
  const _Home(this.open);
  final DesktopController Function() open;
  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  DesktopController? _controller;
  Timer? _watch;
  static const tabs = [
    'Overview',
    'Transactions',
    'Accounts',
    'Planning',
    'Bank feeds',
    'Agent access',
    'Local data',
    'Insights',
    'Bills & income',
    'Forecast',
    'Net worth',
    'Categorise',
    'Rules',
    'Learning',
    'Beneficiaries',
    'Merchants'
  ];
  static const icons = [
    Icons.space_dashboard_outlined,
    Icons.receipt_long_outlined,
    Icons.account_balance_wallet_outlined,
    Icons.track_changes,
    Icons.account_balance_outlined,
    Icons.hub_outlined,
    Icons.shield_outlined,
    Icons.insights,
    Icons.event_note_outlined,
    Icons.trending_up,
    Icons.donut_large,
    Icons.label_outline,
    Icons.tune_rounded,
    Icons.auto_awesome_outlined,
    Icons.people_outline,
    Icons.storefront_outlined
  ];

  @override
  void initState() {
    super.initState();
    _open();
  }

  void _open() {
    DesktopController? next;
    try {
      next = widget.open();
      next.load();
      _controller = next;
      final ctrl = next;
      var version = ctrl.vault.changeVersion;
      _watch?.cancel();
      _watch = Timer.periodic(const Duration(seconds: 3), (_) {
        if (!mounted || ctrl.busy) return;
        final latest = ctrl.vault.changeVersion;
        if (version != latest) {
          version = latest;
          if (ctrl.vault.needsRefresh) {
            if (ModalRoute.of(context)?.isCurrent != true) {
              version = -1;
              return;
            }
            ctrl.load();
          } else {
            ctrl.select();
          }
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ctrl.run(context, () => ctrl.migrate(context));
      });
    } catch (_) {
      next?.vault.close();
      _controller = null;
    }
  }

  @override
  void dispose() {
    _watch?.cancel();
    _controller?.vault.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    if (c == null) {
      return Scaffold(
          body: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text(
            'Payabo could not open this workspace. Your saved file is unchanged.'),
        TextButton(
            onPressed: () => setState(_open), child: const Text('Retry')),
      ])));
    }
    return ListenableBuilder(
        listenable: c,
        builder: (_, child) {
          final wide = MediaQuery.sizeOf(context).width >= 980 &&
              MediaQuery.textScalerOf(context).scale(14) < 19;
          return Scaffold(
              backgroundColor: const Color(0xfffaf9f7),
              body: SafeArea(
                  child: Row(children: [
                _sidebar(c, wide),
                Expanded(
                    child: Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1320),
                            child: Padding(
                                padding: EdgeInsets.all(wide ? 22 : 14),
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _toolbar(c),
                                      const SizedBox(height: 18),
                                      Expanded(
                                          child: KeyedSubtree(
                                              key: ValueKey(c.tab),
                                              child: switch (c.tab) {
                                                2 => _accounts(c),
                                                3 => PlanningView(c),
                                                4 => BankView(c),
                                                5 => AgentView(c),
                                                6 => _local(c),
                                                11 => CategoryView(c),
                                                12 => RulesView(c),
                                                13 => LearningView(c),
                                                14 => BeneficiaryView(c),
                                                7 ||
                                                8 ||
                                                9 ||
                                                10 ||
                                                15 =>
                                                  IntelligenceView(c),
                                                _ => _spending(c),
                                              })),
                                    ]))))),
              ])));
        });
  }

  Widget _sidebar(DesktopController c, bool wide) {
    final t = Theme.of(context).textTheme;
    return Container(
        width: wide ? 196 : 72,
        decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(right: BorderSide(color: PayaboColors.navBorder))),
        child: Column(children: [
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: PayaboWordmark(width: wide ? 114 : 54)),
          Expanded(
              child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                for (final (i, label) in [
                  0,
                  1,
                  2,
                  14,
                  15,
                  11,
                  12,
                  13,
                  7,
                  8,
                  3,
                  9,
                  10,
                  4,
                  5,
                  6
                ].map((i) => (i, tabs[i]))) ...[
                  if (wide && const [0, 15, 7, 4].contains(i))
                    Padding(
                        padding: const EdgeInsets.fromLTRB(12, 7, 0, 5),
                        child: Text(
                            const {
                              0: 'MONEY',
                              15: 'ORGANISE',
                              7: 'PLAN & ANALYSE',
                              4: 'SETTINGS'
                            }[i]!,
                            style: const TextStyle(
                                color: Color(0xff727988),
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.3))),
                  Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Tooltip(
                          message: label,
                          child: Material(
                              color: c.tab == i
                                  ? const Color(0xffffe6d5)
                                  : Colors.transparent,
                              borderRadius: PayaboRadii.radiusLg,
                              child: InkWell(
                                  borderRadius: PayaboRadii.radiusLg,
                                  onTap: () => c.select(page: i),
                                  child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 6, horizontal: 12),
                                      child: Row(children: [
                                        Icon(icons[i],
                                            size: 18,
                                            color: c.tab == i
                                                ? PayaboColors.brandPrimaryHover
                                                : PayaboColors.textSubtleWarm),
                                        if (wide) ...[
                                          const SizedBox(width: 12),
                                          Expanded(
                                              child: Text(label,
                                                  style: t.titleSmall?.copyWith(
                                                      fontWeight: c.tab == i
                                                          ? FontWeight.w600
                                                          : FontWeight.w400,
                                                      color: c.tab == i
                                                          ? PayaboColors
                                                              .spendingInsightLabel
                                                          : PayaboColors
                                                              .textSecondary)))
                                        ],
                                      ]))))))
                ],
              ])),
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child:
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(c.data.links.isEmpty ? Icons.lock_outline : Icons.sync,
                    size: 17, color: PayaboColors.textSubtleWarm),
                if (wide) ...[
                  const SizedBox(width: 8),
                  Flexible(
                      child: Text(
                          c.data.links.isEmpty
                              ? 'Local storage'
                              : 'Bank feeds linked',
                          style: t.bodyMedium))
                ],
              ])),
        ]));
  }

  Widget _toolbar(DesktopController c) {
    final pending = c.tab == 5 ? <(Json, Json)>[] : c.vault.pending;
    final show = c.tab < 2 && c.data.accounts.isNotEmpty;
    final months = {
      for (final p in c.data.postings.values) p.original.month,
      if (c.month.isNotEmpty) c.month
    }.toList()
      ..sort((a, b) => b.compareTo(a));
    return Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 14,
        runSpacing: 8,
        children: [
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(c.tab == 12 ? 'Category rules' : tabs[c.tab],
                style: Theme.of(context).textTheme.displayMedium),
            if (MediaQuery.sizeOf(context).width >= 980)
              Text(
                  [
                    'Your personal cash flow and money you manage for others',
                    'Search your statements and review individual payments',
                    'Cash, borrowing, assets and repayment schedules',
                    'Budgets, goals and next month’s commitments',
                    'Connection health and local refresh settings',
                    '${c.vault.grants.length} local grants  ·  ${c.vault.pending.length} pending approvals',
                    'Backup, recovery and workspace coverage',
                    'Where your money goes and what has changed',
                    'Compare scheduled bills with possible repeats',
                    'Explore low points and test a change in spending',
                    'Assets, liabilities and money set aside for others',
                    'Review uncertain payments together',
                    'Manage exact matches for future transactions',
                    'Review amount ranges, timing and past corrections',
                    'Separate receipts, payouts and expenses by person',
                    'Explore statement names, patterns and category suggestions'
                  ][c.tab],
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: const Color(0xff626b7c)))
          ]),
          Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (pending.isNotEmpty)
                  FilledButton.icon(
                      onPressed: () => pending.length == 1
                          ? c.run(
                              context,
                              () => AgentView(c).review(
                                  context, pending.first.$1, pending.first.$2))
                          : c.select(page: 5),
                      icon: const Icon(Icons.fact_check_outlined, size: 18),
                      label: Text(pending.length == 1
                          ? 'Review suggestion'
                          : 'Review ${pending.length} suggestions')),
                if (c.tab == 12 && c.data.accounts.isNotEmpty)
                  PayaboButton(
                      label: 'New rule',
                      size: PayaboButtonSize.sm,
                      leading: const Icon(Icons.add, size: 17),
                      expand: false,
                      onPressed: () =>
                          c.run(context, () => editCategoryRule(context, c))),
                if (c.tab == 14 && c.data.accounts.isNotEmpty)
                  PayaboButton(
                      label: 'Add beneficiary',
                      size: PayaboButtonSize.sm,
                      expand: false,
                      leading: const Icon(Icons.add, size: 17),
                      onPressed: () =>
                          c.run(context, () => editBeneficiary(context, c))),
                if (show ||
                    c.tab == 13 ||
                    c.tab == 14 ||
                    c.tab == 15 ||
                    c.tab == 11 ||
                    (c.tab >= 7 && c.tab <= 9 && c.data.accounts.isNotEmpty))
                  SizedBox(
                      width: 160,
                      child: DropdownButton<String>(
                          isExpanded: true,
                          value: c.account ?? '',
                          items: [
                            const DropdownMenuItem(
                                value: '', child: Text('All accounts')),
                            for (final a in c.data.accounts.entries)
                              DropdownMenuItem(
                                  value: a.key,
                                  child: Text(a.value,
                                      overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (s) => c.switchTo(s == '' ? null : s))),
                if (show || c.tab == 3)
                  SizedBox(
                      width: 150,
                      child: DropdownButton<String>(
                          isExpanded: true,
                          value: c.month,
                          items: [
                            DropdownMenuItem(
                                value: '',
                                child: Text(c.tab == 3
                                    ? 'Current month'
                                    : 'All months')),
                            for (final m in months)
                              DropdownMenuItem(
                                  value: m,
                                  child: Text(
                                      DateFormat.yMMMM()
                                          .format(DateTime.parse('$m-01')),
                                      overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (s) => c.select(period: s))),
                if (show || c.tab == 2 || c.tab == 11)
                  IconButton(
                      tooltip: 'Add transaction',
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: () => c.run(context, () => c.manual(context))),
                if (show) _import(c),
                if (c.tab == 1 && show)
                  TextButton.icon(
                      onPressed: () => c.select(page: 11),
                      icon: const Icon(Icons.label_outline),
                      label: const Text('Needs categorising')),
                if (c.tab == 2)
                  PayaboButton(
                      label: 'Add account',
                      expand: false,
                      onPressed: () =>
                          c.run(context, () => c.addAccount(context))),
              ]),
        ]);
  }

  Widget _import(DesktopController c) => SizedBox(
      width: 192,
      child: PayaboButton(
          label: 'Import statement',
          leading: const Icon(Icons.file_upload_outlined, size: 18),
          onPressed: () => c.run(context, () => c.importStatement(context))));

  Widget _spending(DesktopController c) {
    final entries = c.data
        .entries(c.account)
        .where((e) => c.month.isEmpty || e.month == c.month)
        .toList();
    final t = Theme.of(context).textTheme;
    if (entries.isEmpty) {
      return Center(
          child: SingleChildScrollView(
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 690),
                  child: PayaboCard(
                      padding: PayaboSpacing.cardLarge,
                      child: Column(children: [
                        SvgPicture.asset(
                            'assets/images/illustrations/spending_empty.svg',
                            height: 155),
                        const SizedBox(height: 18),
                        Text(
                            c.data.accounts.isEmpty
                                ? 'Where did your money go?'
                                : 'No transactions for this selection',
                            textAlign: TextAlign.center,
                            style: t.headlineLarge),
                        const SizedBox(height: 10),
                        const Text(
                            'Import a GBP bank statement from CSV or PDF, or add a transaction manually.',
                            textAlign: TextAlign.center),
                        const SizedBox(height: 22),
                        Wrap(
                            spacing: 14,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [
                              if (c.data.accounts.isEmpty) _import(c),
                              TextButton(
                                  onPressed: () =>
                                      c.run(context, () => c.manual(context)),
                                  child: const Text('Add transaction')),
                              if (c.data.accounts.isNotEmpty)
                                TextButton(
                                    onPressed: () {
                                      c.switchTo(null);
                                    },
                                    child: const Text('Clear filters')),
                            ]),
                        const SizedBox(height: 12),
                        const Text('Local by default. No sign-in required.'),
                      ])))));
    }
    return SpendingView(
        overview: c.tab == 0 ? OverviewView(c) : null,
        alias: (e) => c.data.aliasFor(c.data.postings[e.id]!),
        key: ValueKey((c.account, c.month)),
        entries: entries,
        subtitle: c.data.accounts[c.account] ?? 'All accounts',
        transactions: c.tab == 1,
        canSplit: (e) => c.offersSplit(e.id),
        onSplit: (e) => c.run(context, () => c.split(context, e.id)),
        onSeeAll: () => c.select(page: 1),
        onEdit: (e) => c.run(context, () => c.correct(context, e)));
  }

  Widget _accounts(DesktopController c) {
    final w = c.data;
    return ListView(children: [
      AccountsView(c),
      const SizedBox(height: 12),
      Text('Import history', style: Theme.of(context).textTheme.titleLarge),
      if (w.batches.isEmpty) const Text('No statements imported yet.'),
      for (final b in w.batches.reversed)
        ListTile(
            title: Text('${w.accounts[b['account']]} · ${b['source']}'),
            subtitle: Text(
                '${b['date'].toString().substring(0, 10)}  ·  ${b['count']} added  ·  ${b['skipped']} skipped')),
      if (w.rules.isNotEmpty)
        Text('Merchant rules', style: Theme.of(context).textTheme.titleLarge),
      for (final r in w.rules.entries)
        ListTile(
            title: Text(r.key),
            subtitle: Text(r.value),
            trailing: IconButton(
                tooltip: 'Remove rule',
                icon: const Icon(Icons.close),
                onPressed: () => c.run(context, () async {
                      if (!await confirm(
                          context,
                          'Remove this rule?',
                          'Matching transactions will use their original categories unless individually corrected.',
                          'Remove')) {
                        return;
                      }
                      final next = w.copy()..rules.remove(r.key);
                      c.commit(next);
                    }))),
    ]);
  }

  Widget _local(DesktopController c) => ListView(children: [
        PayaboCard(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Protected on this PC',
              style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 12),
          const Text(
              'Your Windows profile protects the financial records in this database. Other software running as you may read them. Imported CSV files stay where you put them. No automatic cloud backup.'),
          const SizedBox(height: 18),
          Text(
              '${c.data.accounts.length} accounts · ${c.data.postings.length} records'),
          const SizedBox(height: 12),
          const Text(
              'Portable backups include financial records, rules and plans. Reconnect bank feeds and pair agents again after restoring. Save the recovery key separately.'),
          const SizedBox(height: 18),
          Wrap(spacing: 12, runSpacing: 8, children: [
            PayaboButton(
                label: 'Create backup',
                expand: false,
                onPressed: () => c.run(context, () => c.backup(context))),
            PayaboButton(
                label: 'Restore backup',
                expand: false,
                variant: PayaboButtonVariant.secondary,
                onPressed: () => c.run(context, () => c.restore(context))),
          ]),
          const SizedBox(height: 24),
          if (c.legacy?.file.existsSync() == true) ...[
            const Text('An earlier preview snapshot remains on this PC.'),
            TextButton(
                onPressed: () => c.run(context, () async {
                      final w = c.data.copy();
                      final rows = await c.legacy!.read();
                      final id = w.addAccount('Previous preview');
                      w.apply(w.preview(id, rows), source: 'Previous preview');
                      if (mounted &&
                          await confirm(
                              context,
                              'Copy previous statement?',
                              'Add ${rows.length} entries as a new account. Review overlapping imports first.',
                              'Import')) {
                        c.commit(w);
                      }
                    }),
                child: const Text('Import previous statement')),
            TextButton(
                onPressed: () => c.run(context, () async {
                      if (await confirm(
                          context,
                          'Delete old copy?',
                          'Only the original preview snapshot will be removed.',
                          'Delete')) {
                        await c.legacy!.clear();
                      }
                    }),
                child: const Text('Remove old snapshot')),
          ],
          TextButton(
              onPressed: () => c.run(context, () async {
                    if (c.data.links.isNotEmpty) {
                      throw const FormatException(
                          'Disconnect feeds before clearing data.');
                    }
                    if (await confirm(
                        context,
                        'Clear local workspace?',
                        'Remove all accounts, transactions, plans and agent grants. Original CSVs, older preview snapshots, backups and access audit records are retained.',
                        'Clear workspace')) {
                      c.commit(Workspace(), replace: true);
                    }
                  }),
              child: const Text('Clear workspace')),
        ]))
      ]);
}
