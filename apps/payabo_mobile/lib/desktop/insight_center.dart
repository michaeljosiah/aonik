import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'ask_payabo.dart';
import 'desktop_controller.dart';
import 'dialogs.dart';
import 'insight_snapshot.dart';
import 'insight_tools.dart';
import 'spending_view.dart';
import 'statement.dart';
import 'tool_reports.dart';
import 'vault.dart';
import 'workspace.dart';

const _orange = Color(0xffdc5108),
    _teal = Color(0xff006d61),
    _purple = Color(0xff8252b5);
const _gap = SizedBox(height: 14);
const _tabs = [
  'Overview',
  'Health',
  'Reports',
  'History',
  'Commentary',
  'Settings',
  'Ask Payabo'
];
String _label(String key) =>
    key[0].toUpperCase() +
    key
        .substring(1)
        .replaceAllMapped(RegExp('[A-Z]'), (m) => ' ${m[0]!.toLowerCase()}');
String _cash(dynamic n) => n == null ? 'Unavailable' : pounds(n as int);
String _date(String value) =>
    DateFormat('d MMM yyyy').format(DateTime.parse(value));
String _period(String month) =>
    DateFormat('MMMM yyyy').format(isoDay('$month-01'));
String _text(Json d, Json f) => (d['body'] as String)
    .replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) => _cash(f['metrics'][m[1]]));
String _metric(Json f) => _cash(f['metrics'][f['primary']]);

class InsightCenter extends StatefulWidget {
  const InsightCenter(this.controller, {super.key, required this.analysis});
  final DesktopController controller;
  final List<Widget> Function() analysis;
  @override
  State<InsightCenter> createState() => _CenterState();
}

class _CenterState extends State<InsightCenter> {
  DesktopController get c => widget.controller;
  DateTime get today => calendarDay(DateTime.now());
  String month = monthOf(DateTime.now()),
      query = '',
      filter = 'All statuses',
      topic = 'All topics';
  int tab = 0;
  bool failed = false, all = false;
  String? detail, edition, historyId, historyKey;
  Json? prefs;
  late InsightBook book;
  late Json s;
  List<Json> get findings => records(s['findings']);
  List<Json> get warnings => [
        for (final v in s['warnings'] as List) {'message': v}
      ];
  List<Json> get drafts => book.drafts.reversed
      .where((d) => d['snapshot'] == s['id'] && d['status'] != 'Dismissed')
      .toList();
  Json? kept([Json? f]) => drafts
      .where(
          (d) => d['status'] == 'Kept' && (f == null || d['key'] == f['key']))
      .firstOrNull;
  Json? finding(dynamic key) => findingFor(s, key);
  bool get dark => MediaQuery.platformBrightnessOf(context) == Brightness.dark;
  Color get accent => dark ? const Color(0xff72e2cc) : _teal;
  Color get tint => dark ? const Color(0xff513226) : const Color(0xffffefe1);
  Color get ink => dark ? Colors.white : const Color(0xff311b1a);

  @override
  void initState() {
    super.initState();
    if (c.data.accounts.isNotEmpty &&
        c.vault.insights.latest(c.account, month) == null) {
      refresh();
    }
  }

  void refresh() {
    failed = !c.vault
        .refreshInsights(c.data, scope: c.account, month: month, manual: true);
    edition = null;
  }

  void go(int i) => setState(() {
        tab = i;
        detail = null;
        edition = null;
        prefs = null;
      });
  void open(Json f, {Json? from}) => setState(() {
        detail = f['key'] as String;
        edition = (from ?? s)['id'] as String;
      });
  void act(void Function() change) {
    try {
      change();
      setState(() {});
    } on FormatException catch (e) {
      notice(context, e.message);
      setState(() {});
    }
  }

  Widget heading(String t, {double size = 17, Color? color}) => Text(t,
      style: TextStyle(
          fontSize: size,
          fontWeight: FontWeight.w700,
          color: color ?? ink,
          letterSpacing: -.4));
  Widget button(String t, VoidCallback fn, {bool primary = false}) => primary
      ? FilledButton(onPressed: fn, child: Text(t))
      : TextButton(
          onPressed: fn,
          style: TextButton.styleFrom(foregroundColor: accent),
          child: Text(t));
  Widget row(String name, String amount, {VoidCallback? tap, String? note}) {
    final child = Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, children: [
            Text(name),
            heading(amount, size: 14, color: tap == null ? ink : accent)
          ]),
          if (note != null) Text(note, style: const TextStyle(fontSize: 12))
        ]));
    return tap == null ? child : InkWell(onTap: tap, child: child);
  }

  Widget panel(String title, List<Widget> body,
          {IconData? icon, Color? background, Color? color}) =>
      Container(
          padding: const EdgeInsets.all(19),
          margin: const EdgeInsets.only(bottom: 16),
          decoration: BoxDecoration(
              color:
                  background ?? (dark ? const Color(0xff24232a) : Colors.white),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                  color: dark ? Colors.white24 : const Color(0xffe7e2e0))),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (title.isNotEmpty) ...[
              Row(children: [
                if (icon != null) ...[
                  Icon(icon, color: color ?? accent, size: 21),
                  const SizedBox(width: 9)
                ],
                Expanded(child: heading(title))
              ]),
              _gap
            ],
            ...body
          ]));
  Widget pair(Widget left, Widget right, {int ratio = 6}) => LayoutBuilder(
      builder: (ctx, b) =>
          b.maxWidth < 740 * MediaQuery.textScalerOf(ctx).scale(1)
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [left, right])
              : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(flex: ratio, child: left),
                  const SizedBox(width: 16),
                  Expanded(flex: 10 - ratio, child: right)
                ]));
  Widget choice(
          String selected, List<String> values, ValueChanged<String> change,
          {String Function(String)? display}) =>
      DropdownButton<String>(
          value: selected,
          isExpanded: true,
          items: [
            for (final v in values)
              DropdownMenuItem(
                  value: v,
                  child: Text(display?.call(v) ?? v,
                      overflow: TextOverflow.ellipsis))
          ],
          onChanged: (v) => change(v!));
  @override
  Widget build(BuildContext context) {
    book = c.vault.insights;
    final snapshots =
        book.snapshots.where((e) => e['scope'] == c.account).toList();
    final selected = snapshots.where((v) => v['id'] == edition).firstOrNull ??
        book.latest(c.account, month);
    final months = {
      month,
      ...snapshots.map((e) => e['month'] as String),
      for (var i = 0; i < 24; i++)
        monthOf(DateTime.utc(today.year, today.month - i)),
      for (final e in c.data.postings.values)
        if (!e.original.day.isAfter(today)) e.original.month
    }.toList()
      ..sort((a, b) => b.compareTo(a));
    if (selected != null) s = selected;
    final f = selected == null ? null : finding(detail);
    final theme = dark ? ThemeData.dark(useMaterial3: true) : Theme.of(context);
    return Theme(
        data: theme,
        child: Material(
            color: dark ? const Color(0xff17171b) : Colors.transparent,
            child: SingleChildScrollView(
                key: PageStorageKey(
                    'insights-${c.account}-$tab-$detail-${edition ?? month}'),
                padding: const EdgeInsets.all(4),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Wrap(children: [
                              for (var i = 0; i < _tabs.length; i++)
                                Container(
                                    decoration: BoxDecoration(
                                        border: Border(
                                            bottom: BorderSide(
                                                color: i == tab
                                                    ? _orange
                                                    : Colors.transparent,
                                                width: 3))),
                                    child: TextButton(
                                        onPressed: () => go(i),
                                        style: TextButton.styleFrom(
                                            foregroundColor: ink),
                                        child: Text(_tabs[i],
                                            style: TextStyle(
                                                fontWeight: i == tab
                                                    ? FontWeight.bold
                                                    : FontWeight.normal))))
                            ]),
                            if (tab != 5 && f == null)
                              Wrap(
                                  spacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    SizedBox(
                                        width: 162,
                                        child: choice(
                                            month,
                                            months,
                                            (m) => setState(() {
                                                  month = m;
                                                  refresh();
                                                }),
                                            display: _period)),
                                    FilledButton.icon(
                                        onPressed: () => setState(refresh),
                                        icon:
                                            const Icon(Icons.refresh, size: 16),
                                        label: const Text('Refresh'))
                                  ])
                          ]),
                      _gap,
                      if (tab != 6 &&
                          selected != null &&
                          edition == null &&
                          (selected['verifiedRevision'] != c.vault.revision ||
                              selected['verifiedDate'] != dateKey(today)))
                        panel('Saved report', [
                          const Text(
                              'This report has not been checked against the latest data. Choose Refresh to recalculate.')
                        ]),
                      if (failed)
                        panel('Refresh failed', [
                          const Text(
                              'The last saved report is shown if available. Reload the workspace and retry.')
                        ]),
                      if (tab == 6)
                        AskPayabo(c.data, c.account, month, today,
                            key: ValueKey((c.data, c.account, month)))
                      else if (tab == 5)
                        settings()
                      else if (selected == null)
                        panel('No saved report', [
                          const Text(
                              'Add an account or choose Refresh to calculate a report locally.')
                        ])
                      else ...[
                        if (f != null)
                          detailPage(f)
                        else
                          switch (tab) {
                            1 => health(),
                            2 => report(),
                            3 => history(snapshots),
                            4 => commentary(),
                            _ => home()
                          },
                        _gap,
                        Text(
                            'Calculated locally · ${_date(s['through'] as String)} · Saved ${_date(s['at'] as String)} · ${s['partial'] == true ? "Month to date" : "Month end"} · GBP'),
                        if (s['prior'] != null)
                          const Text(
                              'Revised calculation · Earlier figures are in History.'),
                        if (!book.current(s))
                          const Text(
                              'Earlier version · Commentary belongs to this calculation only.'),
                        if (warnings.isNotEmpty)
                          ExpansionTile(
                              key: const PageStorageKey('coverage'),
                              title: Text(
                                  'Check coverage · ${warnings.length} notices'),
                              children: [
                                for (final w in warnings)
                                  row(w['message'] as String, ''),
                                button('View accounts', () => c.select(page: 2))
                              ]),
                        if (tab == 0 && f == null)
                          ExpansionTile(
                              key: const PageStorageKey('explore'),
                              title: const Text(
                                  'Explore spending, merchants and payment patterns'),
                              children: widget.analysis())
                      ]
                    ]))));
  }

  Widget progress(Json f) {
    final m = f['metrics'], target = m['target'] as int;
    final fraction =
        target == 0 ? 1.0 : ((m['reserved'] as int) / target).clamp(0.0, 1.0);
    return Column(children: [
      _gap,
      LinearProgressIndicator(
          value: fraction,
          minHeight: 8,
          color: accent,
          borderRadius: BorderRadius.circular(8),
          semanticsLabel: 'Reserve funded',
          semanticsValue: '${(fraction * 100).round()}%'),
      row('${_cash(m['reserved'])} reserved', '${(fraction * 100).round()}%')
    ]);
  }

  Widget findingRow(Json f) => InkWell(
      onTap: () => open(f),
      child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Row(children: [
            CircleAvatar(
                backgroundColor: accent.withValues(alpha: .1),
                foregroundColor: accent,
                child: Icon(switch (f['primary']) {
                  'gap' => Icons.savings_outlined,
                  'each' => Icons.copy_all,
                  'increase' => Icons.trending_up,
                  _ => Icons.insights
                })),
            const SizedBox(width: 14),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  heading(f['title'] as String, size: 15),
                  const SizedBox(height: 5),
                  Text(
                      '${_metric(f)}  ${switch (f['primary']) {
                        'gap' => 'still to cover',
                        'increase' => 'above usual',
                        'over' => 'over budget',
                        'net' => 'net flow',
                        _ => f['primary']
                      }}',
                      style: TextStyle(
                          fontSize: 16,
                          color: accent,
                          fontWeight: FontWeight.w600)),
                  if (f['primary'] == 'gap') progress(f),
                  if (book.status(s, f) == 'Reviewed') const Text('Reviewed')
                ])),
            const Icon(Icons.chevron_right)
          ])));
  Widget home() {
    final action = findings.where((f) => book.status(s, f) == 'Open').toList();
    final visible = all ? findings : action.take(3).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      panel(
          '',
          [
            Row(children: [
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    heading(
                        'Your ${DateFormat('MMMM').format(isoDay(s['through']))} briefing',
                        size: 22),
                    Text(
                        '${action.length} to review · ${warnings.length} coverage notices')
                  ])),
              const Icon(Icons.account_balance_wallet_outlined,
                  color: _orange, size: 44)
            ])
          ],
          background: tint),
      pair(
          panel('Worth your attention', [
            if (action.isEmpty && !all)
              const Text(
                  'No open findings. Check coverage before drawing conclusions.'),
            for (final f in visible) ...[findingRow(f), const Divider()],
            if (findings.isNotEmpty)
              button(
                  all
                      ? 'Show priorities'
                      : 'View all findings (${findings.length})',
                  () => setState(() => all = !all)),
            if (finding('flow') != null && !all)
              button('Inspect personal cash flow', () => open(finding('flow')!))
          ]),
          agentPanel(null)),
      if (warnings.isNotEmpty)
        panel(
            'Coverage',
            [
              Text(warnings.first['message'] as String),
              button('Check coverage', () => go(1))
            ],
            icon: Icons.info_outline,
            color: _orange)
    ]);
  }

  Widget agentPanel(Json? f) {
    final d = kept(f);
    final pending = drafts
        .where((d) =>
            d['status'] == 'Draft' && (f == null || d['key'] == f['key']))
        .length;
    final agent = c.vault.grants
        .where((g) => g['id'] == book.settings['agent'])
        .firstOrNull;
    return panel(
        'AI commentary',
        [
          if (d != null) ...[
            Text("${d['author']} · ${_date(d['at'] as String)}"),
            _gap,
            SelectableText(_text(d, finding(d['key'])!),
                style: const TextStyle(fontSize: 16, height: 1.5)),
            _gap,
            if (f == null)
              button('View evidence', () => open(finding(d['key'])!))
          ] else
            const Text(
                'No kept commentary for this calculation. You can use the report offline.'),
          if (pending > 0) button('Review drafts ($pending)', () => go(4)),
          if (agent == null)
            button('Set up commentary', () => go(5))
          else if (f != null && book.current(s)) ...[
            button('Share with ${agent['client']}', () => share(agent, f)),
            if (book.shares.any(
                (i) => i['snapshot'] == s['id'] && i['key'] == f['key'])) ...[
              button('Ask a follow-up', () => follow(f)),
              button(
                  'Stop sharing',
                  () => act(() {
                        book.shares.removeWhere((i) =>
                            i['snapshot'] == s['id'] && i['key'] == f['key']);
                        c.vault.storeInsights(book, 'Stopped sharing');
                      }))
            ]
          ],
          if (f == null) ...[
            const Divider(),
            button('Monthly report', () => go(2))
          ]
        ],
        icon: Icons.auto_awesome_outlined,
        color: _purple);
  }

  Future<void> share(Json grant, Json f) async {
    final reports = ToolReports(c.data, grant, today);
    if (!eligibleFinding(reports, f, settings: book.settings)) {
      notice(context,
          'This finding needs additional account or planning access. Choose a narrower scope or check Agent access.');
      return;
    }
    final snapshot = s, source = book;
    final details = f['key'] != reportKey &&
        eligibleFinding(reports, f) &&
        source.settings['details'] == true &&
        grant['details'] == true;
    final description = f['key'] == reportKey ? "${f['basis']}\n" : '';
    if (!await confirm(
            context,
            'Share this finding for 24 hours?',
            "${grant['client']} can read ${f['title']}, its date, basis and these figures.\n$description${(f['metrics'] as Json).entries.map((e) => '${e.key}  ${_cash(e.value)}').join('\n')}\n${details ? 'Also includes dates, amounts, merchant names and categories for ${(f['refs'] as List).length} entries.' : 'No individual transaction details.'}\nThe agent may send shared data to its provider.",
            'Share finding') ||
        !mounted) {
      return;
    }
    act(() {
      source.share(c.vault, reports, snapshot, f, DateTime.now());
      notice(context,
          'Shared for up to 24 hours. Ask the agent to list shared findings.');
    });
  }

  Future<void> follow(Json f) async {
    final question = await ask(
        context, 'Prepare a question', [const Field('Question')],
        action: 'Copy request');
    if (question == null || !mounted) return;
    final item = book.shares
        .where((i) =>
            i['snapshot'] == s['id'] &&
            i['key'] == f['key'] &&
            i['revision'] == c.vault.revision &&
            DateTime.parse(i['until'] as String).isAfter(DateTime.now()))
        .firstOrNull;
    if (item == null) {
      notice(context, 'Share the current finding first.');
      return;
    }
    await Clipboard.setData(ClipboardData(
        text:
            'Use payabo_get_insight_snapshot for shareId ${item['id']}. ${question.first}'));
    if (mounted) {
      notice(context, 'Request copied. Paste it into your paired agent.');
    }
  }

  Widget detailPage(Json f) {
    final refs = (f['refs'] as List).cast<String>();
    final status = book.status(s, f);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(alignment: WrapAlignment.spaceBetween, children: [
        button(
            '← Back',
            () => setState(() {
                  edition = null;
                  detail = null;
                })),
        if (book.current(s) && status != 'Reviewed')
          button(
              'Mark reviewed',
              () => act(() {
                    book.event(s, f, 'Reviewed');
                    c.vault.storeInsights(book, 'Reviewed');
                  }),
              primary: true)
        else
          Text(status)
      ]),
      heading(f['title'] as String, size: 23),
      Text(_date(s['through'] as String)),
      _gap,
      pair(
          panel(
              'Calculated by Payabo',
              [
                heading(
                    "${_metric(f)} · ${f['primary'] == 'gap' ? 'still to cover' : f['primary']}",
                    size: 22,
                    color: accent),
                if (f['primary'] == 'gap') progress(f),
                _gap,
                heading('How this was calculated', size: 15),
                for (final e in (f['metrics'] as Json).entries)
                  row(
                      e.key == 'target' && f['title'] == 'Tax reserve'
                          ? 'Tax estimate'
                          : _label(e.key),
                      _cash(e.value)),
                Text(f['basis'] as String),
                _gap,
                const Divider(),
                heading('Evidence', size: 15),
                if (f['balances'] == true)
                  for (final b in records(s['position']['balances']).where(
                      (b) => (f['accounts'] as List).contains(b['accountId'])))
                    row(c.data.accounts[b['accountId']] ?? 'Account',
                        _cash(b['cleared']),
                        note: b['observedAt'] == null
                            ? 'Missing'
                            : _date(b['observedAt'] as String),
                        tap: () => c.select(page: 2)),
                if ((f['key'] as String).startsWith('beneficiary:'))
                  button('Beneficiary statement', () {
                    c.beneficiaryId = (f['key'] as String).substring(12);
                    c.select(page: 14);
                  }),
                if (refs.isNotEmpty)
                  button('View ${refs.length} source entries',
                      () => evidence(refs)),
                if (f['primary'] == 'shortfall')
                  button('Open forecast', () => c.select(page: 9))
              ],
              icon: Icons.calculate_outlined),
          agentPanel(f))
    ]);
  }

  Future<void> evidence(List<String> refs) async {
    final source = s['sources'] as Json;
    final sorted = refs.toList()
      ..sort(
          (a, b) => (source[b][0] as String).compareTo(source[a][0] as String));
    await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Recorded evidence'),
                content: SizedBox(
                    width: 560,
                    height: 430,
                    child: ListView.builder(
                        itemCount: sorted.length,
                        itemBuilder: (_, i) {
                          final id = sorted[i], record = source[id] as List;
                          final entry = c.data.postings[id];
                          final label = entry != null &&
                                  digestOf(entry.original.merchant) == record[5]
                              ? entry.original.merchant
                              : 'Source changed or unavailable';
                          return ListTile(
                              title: Text('$label · ${_cash(record[1])}'),
                              subtitle: Text(
                                  '${record[0]} · ${record[3]} · ${record[4]}'));
                        })),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close'))
                ]));
  }

  Widget health() {
    final pos = s['position'] as Json;
    final outlook = s['forecast'] as Json?;
    final reserves = findings.where((f) => f['primary'] == 'gap');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      panel('Recorded position', [
        pair(
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              heading(_cash(pos['recordedNet']), size: 28),
              Text(
                  "${(pos['missingAccounts'] as List).length} missing · ${(pos['staleAccounts'] as List).length} stale"),
              row('Assets', _cash(pos['assets'])),
              row('Liabilities', _cash(pos['liabilities'])),
              if (c.account == null) ...[
                row('Held reserve', _cash(pos['heldReserve'])),
                row('Personal net worth', _cash(pos['netWorth']))
              ],
              button('Net worth and accounts', () => c.select(page: 10))
            ]),
            c.account == null
                ? trend(records(s['history']), true)
                : const Text(
                    'Select All accounts for personal net worth history.'),
            ratio: 5)
      ]),
      pair(
          panel('Everyday cash', [
            heading(_cash(pos['personalAvailable']), size: 24, color: accent),
            Text(c.account == null
                ? 'Excludes Spaces and enabled beneficiary reserves.'
                : 'Selected account only. Shared commitments may be missing.'),
            if (pos['personalAvailable'] == null)
              const Text(
                  'Recent available balances are required for all everyday accounts.'),
            button('View accounts', () => c.select(page: 2))
          ]),
          panel('Reserves', [
            if (reserves.isEmpty)
              const Text('No verified reserve allocation in this view.'),
            for (final f in reserves) findingRow(f),
            button('Review goals', () => c.select(page: 3))
          ]),
          ratio: 5),
      if (outlook != null)
        panel('30-day outlook', [
          row('Estimated bills', _cash(outlook['bills'])),
          row('Projected closing cash', _cash(outlook['closing'])),
          for (final t in outlook['assumptions'] as List) Text(t as String),
          button('Explore forecast', () => c.select(page: 9))
        ]),
      if (warnings.isNotEmpty)
        panel('Check coverage',
            [for (final w in warnings) row(w['message'] as String, '')],
            icon: Icons.warning_amber, color: _orange),
      panel('Accounts and observation dates', [
        for (final id in (s['ids'] as List).cast<String>())
          if (c.data.links[id] case final Json link)
            for (final field in {
              'Feed': link['synced'],
              'Bills': link['billsDebit']?['synced'],
              'Spaces': link['spaceSync']?['asOf']
            }.entries)
              if (field.value != null)
                row("${c.data.accounts[id]} · last ${field.key} sync",
                    _date(field.value as String)),
        for (final b in records(pos['balances']))
          row(c.data.accounts[b['accountId']] ?? 'Account', _cash(b['cleared']),
              note: b['observedAt'] == null
                  ? 'No balance'
                  : '${_date(b['observedAt'] as String)} · ${b['source']}')
      ])
    ]);
  }

  Widget trend(List<Json> values, bool worth) {
    final entries = [
      for (final v in values)
        (
          worth ? (v['day'] as String).substring(0, 7) : v['month'] as String,
          worth
              ? v['value'] as int?
              : v['count'] == 0
                  ? null
                  : v['income'] as int,
          worth || v['count'] == 0 ? null : v['outflows'] as int
        )
    ];
    final peak = [
      1,
      for (final m in entries) ...[(m.$2 ?? 0).abs(), (m.$3 ?? 0).abs()]
    ].reduce(max);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      heading(worth ? 'Personal net worth' : 'Income and outflows', size: 15),
      _gap,
      if (!worth)
        Wrap(spacing: 15, children: [
          heading('● Income', size: 13, color: accent),
          heading('● Outflows', size: 13, color: _orange)
        ]),
      if (worth)
        SizedBox(
            height: 116,
            child: CustomPaint(
                painter:
                    _TrendPainter(entries.map((m) => m.$2).toList(), accent)))
      else
        Row(children: [
          for (final m in entries)
            Expanded(
                child: SizedBox(
                    height: 120,
                    child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (m.$2 == null)
                            const Text('—')
                          else ...[
                            for (final v in [
                              (m.$2!, accent),
                              (m.$3!, const Color(0xffffa665))
                            ])
                              Flexible(
                                  child: Container(
                                      width: 18,
                                      height: 110 * v.$1.abs() / peak,
                                      color: v.$2,
                                      margin: const EdgeInsets.symmetric(
                                          horizontal: 1)))
                          ]
                        ])))
        ]),
      Row(children: [
        for (final m in entries)
          Expanded(
              child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(DateFormat('MMM').format(isoDay('${m.$1}-01')))))
      ]),
      ExpansionTile(
          key: const PageStorageKey('chart-values'),
          tilePadding: EdgeInsets.zero,
          title: const Text('Chart values'),
          children: [
            for (final m in entries)
              row(
                  m.$1,
                  m.$2 == null
                      ? 'No reliable observation'
                      : worth
                          ? _cash(m.$2)
                          : '${_cash(m.$2)} / ${_cash(m.$3)}')
          ])
    ]);
  }

  Widget report() {
    final flow = s['flow'] as Json;
    final aggregate = reportFinding(s);
    final agent = c.vault.grants
        .where((g) => g['id'] == book.settings['agent'])
        .firstOrNull;
    final changes = findings.where((f) => (f['rank'] as int) <= 2);
    final comment = kept();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      panel('', [
        Wrap(alignment: WrapAlignment.spaceBetween, children: [
          heading('${_period(month)} in review', size: 22),
          button('Print preview', preview)
        ]),
        if (s['partial'] == true)
          const Text('Month to date · still in progress'),
        if (flow['count'] == 0)
          const Text('No posted activity recorded. Totals are unavailable.')
        else
          Wrap(spacing: 36, runSpacing: 12, children: [
            for (final key in ['income', 'outflows', 'net'])
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(key == 'net' ? 'Net flow' : _label(key)),
                heading(_cash(flow[key]),
                    size: 21, color: key == 'net' ? accent : ink)
              ])
          ]),
        const Divider(height: 32),
        pair(
            trend(records(s['trend']), false),
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              heading('What changed'),
              if (changes.isEmpty)
                const Text(
                    'No flagged changes. Comparisons require three complete previous months.'),
              for (final f in changes.take(4))
                row(f['title'] as String, _metric(f),
                    note: f['basis'] as String, tap: () => open(f)),
              if (finding('flow') != null)
                button('See transactions', () => open(finding('flow')!))
            ])),
        if (aggregate != null && agent != null)
          button('Share monthly summary with ${agent['client']}',
              () => share(agent, aggregate)),
        if (drafts.any((d) => d['key'] == reportKey && d['status'] == 'Draft'))
          button('Review monthly commentary draft', () => go(4)),
        if (comment != null)
          panel('AI commentary · ${comment['author']}',
              [Text(_text(comment, finding(comment['key'])!))],
              icon: Icons.auto_awesome, color: _purple),
        const Text(
            'Based on posted transactions. Missing statements may understate activity.'),
        button('View coverage', () => go(1))
      ]),
      if (flow['count'] != 0)
        panel('From posted activity to personal cash flow', [
          row('Posted net', _cash(flow['posted'])),
          for (final e in (flow['excluded'] as Json).entries)
            row('Remove · ${e.key}', _cash(-(e.value as int))),
          const Divider(),
          row('Personal net including refunds', _cash(flow['net'])),
          row('Identified refunds', _cash(flow['refunds'])),
          for (final e in (flow['categories'] as Json).entries)
            row(e.key, _cash(e.value))
        ]),
      if (records(s['budgets']).isNotEmpty)
        panel('Current monthly budgets', [
          for (final b in records(s['budgets']))
            row(b['name'] as String,
                "${_cash(b['spent'])} / ${_cash(b['limit'])}")
        ])
    ]);
  }

  Future<void> preview() async {
    final snapshot = s, comment = kept();
    final flow = snapshot['flow'];
    final lines = [
      'Payabo · ${_period(month)}',
      'Posted through ${snapshot['through']} · ${warnings.length} coverage notices',
      if (flow['count'] == 0)
        'No activity recorded'
      else
        for (final k in ['income', 'refunds', 'outflows', 'net'])
          '${_label(k)}   ${_cash(flow[k])}',
      for (final f in findings.where((f) => (f['rank'] as int) <= 2))
        '${f['title']}   ${_metric(f)}',
      'Recorded figures only. Check coverage in Payabo.'
    ];
    final extra = comment == null
        ? ''
        : 'AI commentary · ${_text(comment, finding(comment['key'])!)}';
    var include = false;
    final save = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, redraw) => AlertDialog(
                    title: const Text('Print preview'),
                    scrollable: true,
                    content: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectableText(lines.join('\n')),
                          if (extra.isNotEmpty) ...[
                            CheckboxListTile(
                                value: include,
                                onChanged: (v) => redraw(() => include = v!),
                                title: const Text('Include kept commentary')),
                            if (include) Text(extra)
                          ],
                          _gap,
                          const Text(
                              'Save an unencrypted local copy, open it in your browser and use Ctrl+P to print.')
                        ]),
                    actions: [
                      button('Cancel', () => Navigator.pop(ctx)),
                      button(
                          'Save printable copy', () => Navigator.pop(ctx, true))
                    ])));
    if (save != true || !mounted) return;
    await c.run(context, () async {
      final path = await FilePickerWindows().saveFile(
          fileName: 'Payabo-$month.html',
          type: FileType.custom,
          allowedExtensions: ['html']);
      if (path == null) return;
      if (!path.toLowerCase().endsWith('.html')) {
        throw const FormatException('Choose a new HTML file.');
      }
      final file = File(path);
      await file.create(exclusive: true);
      final content =
          const HtmlEscape().convert([...lines, if (include) extra].join('\n'));
      await file.writeAsString(
          '<!doctype html><meta charset="utf-8"><title>Payabo</title><style>body{font:18px/1.9 sans-serif;white-space:pre-wrap;margin:8%}body:first-line{font-weight:bold;color:#006d61;font-size:26px}</style><body>$content</body>');
    });
  }

  Widget history(List<Json> snapshots) {
    final rows = [
      for (final snap in snapshots.reversed)
        for (final f in records(snap['findings'])) (snap, f)
    ];
    final topics =
        {'All topics', for (final p in rows) p.$2['title'] as String}.toList();
    final shown = rows
        .where((p) =>
            (topic == 'All topics' || p.$2['title'] == topic) &&
            (filter == 'All statuses' || book.status(p.$1, p.$2) == filter) &&
            normalise("${p.$2['title']} ${p.$1['month']}").contains(query))
        .toList();
    final selected = shown
            .where((p) => p.$1['id'] == historyId && p.$2['key'] == historyKey)
            .firstOrNull ??
        shown.firstOrNull;
    final prior = selected == null
        ? null
        : rows
            .skip(rows.indexOf(selected) + 1)
            .where((p) =>
                p.$2['key'] == selected.$2['key'] &&
                p.$1['version'] == selected.$1['version'] &&
                p.$1['through']
                        .toString()
                        .compareTo(selected.$1['through'] as String) <=
                    0 &&
                digestOf(p.$2['accounts'] as List) ==
                    digestOf(selected.$2['accounts'] as List))
            .firstOrNull;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      heading('Insight history', size: 21),
      _gap,
      Wrap(spacing: 18, runSpacing: 10, children: [
        SizedBox(
            width: 250,
            child: TextFormField(
                initialValue: query,
                decoration: const InputDecoration(labelText: 'Search insights'),
                onChanged: (v) => setState(() => query = normalise(v)))),
        SizedBox(
            width: 190,
            child: choice(topics.contains(topic) ? topic : topics.first, topics,
                (v) => setState(() => topic = v))),
        SizedBox(
            width: 175,
            child: choice(
                filter,
                [
                  'All statuses',
                  'Open',
                  'Recorded',
                  'Reviewed',
                  'Resolved',
                  'Earlier version'
                ],
                (v) => setState(() => filter = v)))
      ]),
      _gap,
      if (selected == null)
        const Text('No matching findings.')
      else
        pair(
            panel('Saved calculations', [
              for (final p in shown)
                Container(
                    color: p == selected ? tint : null,
                    padding: const EdgeInsets.all(6),
                    child: row(p.$2['title'] as String, book.status(p.$1, p.$2),
                        note:
                            "${_date(p.$1['through'] as String)} · ${_metric(p.$2)}",
                        tap: () => setState(() {
                              historyId = p.$1['id'] as String;
                              historyKey = p.$2['key'] as String;
                            })))
            ]),
            panel(selected.$2['title'] as String, [
              if (prior != null)
                Text("${prior.$1['through']} → ${selected.$1['through']}"),
              for (final e in (selected.$2['metrics'] as Json).entries)
                row(
                    _label(e.key),
                    prior == null
                        ? _cash(e.value)
                        : "${_cash(prior.$2['metrics'][e.key])} → ${_cash(e.value)}"),
              const Divider(),
              heading('Activity'),
              row('Calculated', _date(selected.$1['at'] as String)),
              for (final e in book.events.where((e) =>
                  e['id'] == selected.$1['id'] &&
                  e['key'] == selected.$2['key']))
                row(e['action'] as String, _date(e['at'] as String),
                    note: e['actor'] as String),
              button(
                  'Open snapshot', () => open(selected.$2, from: selected.$1))
            ]),
            ratio: 5)
    ]);
  }

  Widget commentary() =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        heading('AI commentary', size: 22),
        _gap,
        if (drafts.isEmpty)
          panel(
              'No commentary for this month',
              [
                const Text(
                    'Select a paired agent in Settings. Open a finding, preview its data and share it. Ask your agent to read the shared finding and submit a draft.'),
                button('Insight settings', () => go(5)),
                button('Browse findings', () {
                  go(0);
                  all = true;
                })
              ],
              icon: Icons.auto_awesome_outlined,
              color: _purple),
        for (final d in drafts)
          if (finding(d['key']) case final f?)
            pair(
                panel(
                    "${d['author']} · ${d['status']}",
                    [
                      Text(_date(d['at'] as String)),
                      _gap,
                      heading(f['title'] as String, size: 21),
                      _gap,
                      SelectableText(_text(d, f),
                          style: const TextStyle(fontSize: 16, height: 1.55)),
                      _gap,
                      if (d['status'] == 'Draft')
                        Wrap(children: [
                          if (d['revision'] == c.vault.revision)
                            button('Keep commentary',
                                () => act(() => book.decide(c.vault, d, true)),
                                primary: true)
                          else
                            const Text(
                                'Workspace changed. Request a fresh draft.'),
                          button('Dismiss',
                              () => act(() => book.decide(c.vault, d, false)))
                        ]),
                      button('Ask a follow-up', () => follow(f)),
                      const Divider(),
                      const Text('Suggestions do not move money.')
                    ],
                    icon: Icons.auto_awesome,
                    color: _purple),
                panel(
                    'Linked evidence',
                    [
                      const Text('Calculated by Payabo'),
                      if (f['key'] == reportKey) Text(f['basis'] as String),
                      for (final k in (d['keys'] as List).cast<String>())
                        row(_label(k), _cash(f['metrics'][k])),
                      button('View calculation', () => open(f)),
                      const Divider(),
                      Text("Shared with ${d['author']} · Selected finding only")
                    ],
                    icon: Icons.calculate_outlined))
      ]);

  Widget settings() {
    final grants = c.vault.grants
        .where((g) => g['patterns'] == true && g['version'] == 2)
        .toList();
    final p = prefs ??= {
      'auto': true,
      'monthly': true,
      'minimum': 2500,
      'percent': 20,
      ...book.settings
    };
    final ids = ['', for (final g in grants) g['id'] as String];
    final selected = grants.where((g) => g['id'] == p['agent']).firstOrNull;
    Widget toggle(String label, String key, {bool enabled = true}) =>
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(label),
            value: enabled && p[key] == true,
            activeThumbColor: _orange,
            onChanged: enabled ? (v) => setState(() => p[key] = v) : null);
    return pair(
        panel('Local calculations', [
          toggle('Refresh after sync', 'auto'),
          toggle('Monthly report', 'monthly'),
          const Divider(),
          _gap,
          heading('Commentary'),
          _gap,
          choice(
              selected?['id'] as String? ?? '',
              ids,
              (v) => setState(() {
                    p['agent'] = v.isEmpty ? null : v;
                    p.remove('summaryScope');
                    p['details'] = false;
                    p['drafts'] = false;
                  }),
              display: (id) => id.isEmpty
                  ? 'No agent'
                  : grants.singleWhere((g) => g['id'] == id)['client']
                      as String),
          toggle('Allow agent drafts', 'drafts', enabled: selected != null),
          if (selected != null)
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                    'Allow insight summaries across ${c.data.accounts.length} accounts'),
                subtitle: const Text(
                    'Includes selected balance, budget and reserve figures. No additional transaction access. New accounts need separate approval.'),
                value: summaryAllowed(ToolReports(c.data, selected, today), p),
                onChanged: (v) => setState(() {
                      if (v) {
                        p['summaryScope'] = summaryScope(selected, c.data);
                      } else {
                        p.remove('summaryScope');
                      }
                    })),
          toggle('Include transaction details', 'details',
              enabled: selected?['details'] == true),
          button('Manage agent access', () => c.select(page: 5)),
          const Divider(),
          _gap,
          heading('Review thresholds'),
          _gap,
          TextFormField(
              initialValue: p['percent'].toString(),
              decoration:
                  const InputDecoration(labelText: 'Spending increase (%)'),
              onChanged: (v) => p['percent'] = int.tryParse(v)),
          _gap,
          TextFormField(
              initialValue:
                  ((p['minimum'] as int? ?? 0) / 100).toStringAsFixed(2),
              decoration:
                  const InputDecoration(labelText: 'Minimum change (£)'),
              onChanged: (v) => p['minimum'] = parsePence(v)),
          _gap,
          Wrap(alignment: WrapAlignment.end, children: [
            button('Cancel', () => go(0)),
            button(
                'Save settings',
                () => act(() {
                      book.configure({
                        ...p,
                        if (selected == null) ...{
                          'summaryScope': null,
                          'agent': null,
                          'details': false,
                          'drafts': false
                        }
                      });
                      c.vault.storeInsights(book, 'Settings updated');
                      failed = !c.vault.refreshInsights(c.data);
                      go(0);
                    }),
                primary: true)
          ])
        ]),
        panel(
            'You control what leaves this PC',
            [
              const Text(
                  'Calculations stay local. An agent may send shared data to its provider. Each finding requires a separate share. Saving settings ends active shares.'),
              _gap,
              heading('Active shares', size: 15),
              for (final i in book.shares.where((i) =>
                  i['revision'] == c.vault.revision &&
                  DateTime.parse(i['until'] as String)
                      .isAfter(DateTime.now()) &&
                  grants.any((g) => g['id'] == i['grant'])))
                row("${i['key']} · until ${_date(i['until'] as String)}",
                    'Revoke',
                    tap: () => act(() {
                          book.shares.remove(i);
                          c.vault.storeInsights(book, 'Stopped sharing');
                        }))
            ],
            background: tint,
            icon: Icons.shield_outlined,
            color: _orange));
  }
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter(this.values, this.color);
  final List<int?> values;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final observed = values.whereType<int>().toList();
    if (observed.isEmpty) return;
    final low = observed.reduce(min), high = observed.reduce(max);
    final brush = Paint()
      ..color = color
      ..strokeWidth = 2;
    Offset? previous;
    for (var i = 0; i < values.length; i++) {
      final v = values[i];
      if (v == null) {
        previous = null;
        continue;
      }
      final p = Offset(
          (i + .5) * size.width / values.length,
          high == low
              ? size.height / 2
              : 8 + (size.height - 16) * (high - v) / (high - low));
      if (previous != null) canvas.drawLine(previous, p, brush);
      canvas.drawCircle(p, 3.5, brush);
      previous = p;
    }
  }

  @override
  bool shouldRepaint(_TrendPainter old) =>
      old.values != values || old.color != color;
}
