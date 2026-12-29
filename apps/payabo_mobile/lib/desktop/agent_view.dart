import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;

import '../shared/widgets/payabo_button.dart';
import '../shared/widgets/payabo_card.dart';
import 'category_proposals.dart';
import 'desktop_controller.dart';
import 'dialogs.dart';
import 'local_agent.dart';
import 'tool_catalog.dart';
import 'tool_reports.dart';
import 'vault.dart';
import 'workspace.dart';

class AgentView extends StatelessWidget {
  const AgentView(this.controller, {super.key});
  final DesktopController controller;

  Future<void> _pair(BuildContext context) async {
    final accounts = controller.data.accounts;
    const all = 'All current accounts';
    final choices = [for (final a in accounts.values) 'Only $a', all];
    const permissions = ['Off', 'Allow'];
    final answer = await ask(
        context,
        'Pair a local agent',
        [
          const Field('Client name'),
          Field('Account', initial: choices.first, options: choices),
          for (final label in [
            'Merchants, income sources and bills',
            'Individual transaction details',
            'Balances and history',
            'Plans and valuations · all accounts required'
          ])
            Field(label, initial: 'Off', options: permissions),
        ],
        action: 'Grant read access',
        note:
            'Summaries and account names are included. Balances include ownership, borrowing terms and payoff estimates. Enable merchants and balances for forecasts. Plans include budgets and goals, plus assets and debts when balances are allowed. Newly added accounts require pairing again. Anyone running as you with this key can use it. Your agent may send responses to an online model.');
    if (answer == null || !context.mounted) return;
    final combined = answer[1] == all;
    if (!combined && answer[5] == 'Allow') {
      throw const FormatException(
          'Select all current accounts to share workspace plans.');
    }
    final id = combined
        ? accounts.keys.first
        : accounts.keys.elementAt(choices.indexOf(answer[1]));
    final key = pairClient(controller.vault, answer.first, id,
        allAccounts: combined,
        patterns: answer[2] == 'Allow',
        details: answer[3] == 'Allow',
        balances: answer[4] == 'Allow',
        planning: answer[5] == 'Allow');
    await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (c) => AlertDialog(
                title: const Text('Pairing key'),
                scrollable: true,
                content: SizedBox(
                    width: 460,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Text(
                          'Set PAYABO_MCP_KEY in the client’s private environment. Save this key now. Do not paste it into chat or a command line.'),
                      const SizedBox(height: 16),
                      SelectableText(key),
                    ])),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text('Done'))
                ]));
  }

  Future<void> review(BuildContext context, Json grant, Json proposal) async {
    final db = controller.vault;
    final live = db.grants.where((g) => g['id'] == grant['id']).firstOrNull;
    if (live == null ||
        !(live['proposals'] as List? ?? [])
            .any((p) => p['id'] == proposal['id'])) {
      throw const FormatException('Suggestion no longer pending.');
    }
    CategoryPlan? plan;
    try {
      plan = CategoryPlan.review(controller.data, live, proposal);
    } on FormatException {
      // Stale suggestions can be dismissed, never partially applied.
    }
    final original = plan;
    final combinations = <String, CategoryPlan>{};
    if (original != null &&
        original.next.beneficiaries.length ==
            controller.data.beneficiaries.length + 1) {
      for (final target in controller.data.beneficiaries.values) {
        try {
          combinations[target.id] =
              original.combineNew(controller.data, live, target.id);
        } on FormatException {
          // Incompatible openings or unavailable accounts stay separate.
        }
      }
    }
    String? selected;
    final decision = await showDialog<bool>(
        context: context,
        builder: (dialog) => StatefulBuilder(
            builder: (context, refresh) => AlertDialog(
                    title: Text('Review changes · ${grant['client']}'),
                    content: SizedBox(
                        width: 560,
                        child: SingleChildScrollView(
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                              for (final id in combinations.keys)
                                CheckboxListTile(
                                    title: Text(
                                        'Combine with ${controller.data.beneficiaries[id]!.name}'),
                                    subtitle: Text(controller
                                        .data.beneficiaries[id]!
                                        .sources(controller.data)),
                                    value: selected == id,
                                    onChanged: (v) => refresh(() {
                                          selected = v == true ? id : null;
                                          plan = combinations[selected] ??
                                              original;
                                        })),
                              Text(plan?.preview ??
                                  'These records or rules have changed. Reject this suggestion and request a new one.')
                            ]))),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialog),
                          child: const Text('Cancel')),
                      TextButton(
                          onPressed: () => Navigator.pop(dialog, false),
                          child: const Text('Reject')),
                      if (plan != null)
                        PayaboButton(
                            label: 'Approve all',
                            size: PayaboButtonSize.sm,
                            expand: false,
                            onPressed: () => Navigator.pop(dialog, true))
                    ])));
    final reviewed = plan;
    if (decision == true && reviewed != null) {
      controller.commit(reviewed.next,
          approval: proposal,
          combinedDigest: selected == null ? null : reviewed.digest);
    } else if (decision == false) {
      db.reject(proposal);
    }
  }

  @override
  Widget build(BuildContext context) {
    final db = controller.vault;
    final t = Theme.of(context).textTheme;
    final grants = db.grants;
    final pending = [
      for (final g in grants)
        for (final p in (g['proposals'] as List? ?? []).cast<Json>()) (g, p)
    ];
    return Column(children: [
      Row(children: [
        Expanded(
            child: Text('Category suggestions (${pending.length})',
                style: t.titleLarge)),
        TextButton.icon(
            onPressed: controller.select,
            icon: const Icon(Icons.refresh, size: 17),
            label: const Text('Refresh suggestions'))
      ]),
      Expanded(
          child: ListView(key: ValueKey(pending.length), children: [
        for (final (g, p) in pending)
          ListTile(
              title: Text('${g['client']} · ${p['count']} changes'),
              subtitle: Text('${p['tool']} · ${p['created']}'),
              trailing: TextButton(
                  onPressed: () =>
                      controller.run(context, () => review(context, g, p)),
                  child: const Text('Review changes'))),
        const SizedBox(height: 12),
        PayaboCard(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Local MCP · Agent permissions', style: t.titleLarge),
          const SizedBox(height: 10),
          const Text(
              'Agents can read permitted data. Enable category suggestions below for agents with both transaction and merchant access. Proposals need your approval. Direct edits require a separate permission.'),
          const SizedBox(height: 14),
          SelectableText(path.join(
              path.dirname(Platform.resolvedExecutable), 'PayaboMcp.exe')),
          const SizedBox(height: 14),
          if (controller.data.accounts.isEmpty)
            const Text('Add an account before pairing.')
          else
            PayaboButton(
                label: 'Pair agent',
                expand: false,
                onPressed: () => controller.run(context, () => _pair(context))),
        ])),
        for (final g in grants) ...[
          ListTile(
              title: Text(g['client'] as String),
              subtitle: Text([
                grantAccounts(g)
                    .map((id) => controller.data.accounts[id])
                    .join(', '),
                '${catalog.where((s) => s.code != "review_proposal").where(ToolReports(controller.data, g, DateTime.now()).canUse).length} tools',
                if (g['conversationReview'] != null)
                  'chat confirmation available',
                for (final access in Access.values)
                  if (g[access.name] == true) access.name,
                if (g['planning'] == true &&
                    grantAccounts(g).length != controller.data.accounts.length)
                  'Pair again to restore plan access'
              ].join(' · ')),
              trailing: TextButton(
                  onPressed: () => controller.run(context, () async {
                        if (await confirm(
                            context,
                            'Revoke access?',
                            'Future calls with this key will be denied.',
                            'Revoke')) {
                          db.revoke(g['id'] as String);
                        }
                      }),
                  child: const Text('Revoke'))),
          if (g['version'] == 2 &&
              g['patterns'] == true &&
              g['details'] == true &&
              g['planning'] == false)
            for (final a in controller.data.accounts.entries.where((l) =>
                (controller.data.links[l.key]?['provider'] == 'Monzo Direct' ||
                    Vault.isStatementAccount(controller.data, l.key) ||
                    controller.data.isSpace(l.key) ||
                    controller.data.profile(l.key).type ==
                        AccountType.property ||
                    controller.data.profile(l.key).type.debt) &&
                !grantAccounts(g).contains(l.key)))
              Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                      icon: const Icon(Icons.add_link),
                      label: Text(
                          'Share ${controller.data.accounts[a.key]} with ${g["client"]}'),
                      onPressed: () => controller.run(context, () async {
                            if (await confirm(
                                context,
                                'Share ${controller.data.accounts[a.key]} with ${g["client"]}?',
                                'This extends the existing pairing to this account, including individual transactions and merchants${g["balances"] == true ? ", balance history" : ""}${g["categorisation"] == true ? ", and category proposals" : ""}. The agent may send results to an online model. Planning reads stay off. Revoke the pairing to stop access.',
                                'Share account')) {
                              if (controller.data.profile(a.key).type ==
                                  AccountType.card) {
                                controller.vault.includeCreditCard(
                                    g['id'] as String, a.key);
                              } else if (controller.data.profile(a.key).type ==
                                  AccountType.property) {
                                controller.vault.includeProperties(
                                    g['id'] as String, {a.key});
                              } else if (controller.data
                                  .profile(a.key)
                                  .type
                                  .debt) {
                                controller.vault
                                    .includeLoans(g['id'] as String, {a.key});
                              } else if (controller.data.isSpace(a.key)) {
                                controller.vault
                                    .includeSpaces(g['id'] as String, {a.key});
                              } else if (Vault.isStatementAccount(
                                  controller.data, a.key)) {
                                controller.vault.includeStatementAccount(
                                    g['id'] as String, a.key);
                              } else {
                                controller.vault
                                    .includeMonzo(g['id'] as String, a.key);
                              }
                            }
                          }))),
          if (g['version'] == 2 &&
              g['patterns'] == true &&
              g['details'] == true)
            SwitchListTile(
                title: Text('Category suggestions for ${g['client']}'),
                subtitle: const Text(
                    'Share the review queue and rules. Allow proposals for transactions, merchant names, rules and, with balance access, repayment splits. With all accounts covered, agents can also propose categories and monthly limits. Budget values stay private unless planning access is granted. Turning off discards pending suggestions.'),
                value: g['categorisation'] == true,
                onChanged: (enabled) => controller.run(context, () async {
                      if (!enabled &&
                          (g['proposals'] as List? ?? []).isNotEmpty &&
                          !await confirm(
                              context,
                              'Turn off suggestions?',
                              'All pending suggestions from this agent will be discarded.',
                              'Turn off')) {
                        return;
                      }
                      db.setCategorisation(g['id'] as String, enabled);
                    })),
          if (g['version'] == 2)
            SwitchListTile(
                title: Text('Allow direct budget limits for ${g["client"]}'),
                subtitle: const Text(
                    'Allow this paired client to set stock-category monthly limits directly, without a desktop prompt for each edit. It cannot read private budget values, share accounts, alter transactions or make bank payments.'),
                value: g['budgetWrite'] == true,
                onChanged: (enabled) => controller.run(context, () async {
                      if (enabled &&
                          !await confirm(
                              context,
                              'Allow direct budget edits?',
                              'Anyone holding this paired key can set stock-category monthly limits until you turn this off. Changes are audited. No money moves and no additional account access is granted.',
                              'Allow budget edits')) {
                        return;
                      }
                      db.setBudgetWriteAccess(g['id'] as String, enabled);
                    })),
          if (g['version'] == 2)
            for (final write in [false, true])
              SwitchListTile(
                  title: Text(
                      '${write ? 'Allow goal and plan edits' : 'Share savings goal plans'} with ${g["client"]}'),
                  subtitle: Text(write
                      ? 'Create manual goals and configure dated plans on your explicit instruction. No balances or money movement.'
                      : 'Read only your local savings goal targets, recorded progress and milestone metadata. No account history is added.'),
                  value: g[write ? 'goalWrite' : 'goalRead'] == true,
                  onChanged: (enabled) => controller.run(context, () async {
                        if (enabled &&
                            !await confirm(
                                context,
                                write
                                    ? 'Allow goal plan edits?'
                                    : 'Share goal metadata?',
                                write
                                    ? 'This paired client can create named savings goals and set programme dates and contributions when asked. Existing goal targets and saved progress cannot be overwritten. Changes are audited.'
                                    : 'This paired client can read your local goal names, targets, recorded progress and plans. It does not grant access to additional accounts, transactions or bank actions.',
                                write ? 'Allow goal edits' : 'Share goals')) {
                          return;
                        }
                        db.setGoalAccess(g['id'] as String,
                            write: write, enabled: enabled);
                      })),
          if (g['version'] == 2)
            for (final write in [false, true])
              SwitchListTile(
                title: Text(write
                    ? 'Allow commitment edits'
                    : 'Share bill commitments'),
                subtitle: Text(write
                    ? 'Create or retire local bill reminders in already shared accounts. No payment or confirmation authority.'
                    : 'Read commitments and matched payment evidence for shared accounts only.'),
                value: g[write ? 'commitmentWrite' : 'commitmentRead'] == true,
                onChanged: (enabled) => controller.run(context, () async {
                  if (enabled &&
                      !await confirm(
                          context,
                          write
                              ? 'Allow commitment edits?'
                              : 'Share bill commitments?',
                          write
                              ? 'This paired agent may create or retire bill commitments for already shared accounts until revoked. No money moves.'
                              : 'This paired agent may read explicit obligations and matched evidence for its existing account scope.',
                          write ? 'Allow edits' : 'Share')) {
                    return;
                  }
                  db.setCommitmentAccess(g['id'] as String,
                      write: write, enabled: enabled);
                }),
              ),
          if (g['categorisation'] == true)
            SwitchListTile(
                title: Text('Allow direct category edits for ${g["client"]}'),
                subtitle: const Text(
                    'Apply ordinary labels, create categories and manage ordinary rules without a prompt. Budget limits also require budget access. Proposals still need review.'),
                value: g['localEdits'] == true,
                onChanged: (on) => controller.run(context, () async {
                      if (on &&
                          !await confirm(
                              context,
                              'Trust ${g["client"]} with local edits?',
                              'Anyone with this key can relabel shared transactions and create or edit rules that affect future imports. Only the latest direct batch can be undone before the next edit or sync. No money moves.',
                              'Allow direct edits')) {
                        return;
                      }
                      db.setLocalEdits(g['id'] as String, on);
                    })),
          if (g['categorisation'] == true)
            SwitchListTile(
                title: Text(
                    'Require desktop approval for proposals from ${g["client"]}'),
                subtitle: const Text(
                    'When off, a trusted chat client can confirm local edits in conversation. Other clients can still use desktop review. Bank access and sharing stay separate.'),
                value: g['conversationReview'] == null,
                onChanged: (required) => controller.run(context, () async {
                      if (required ||
                          await confirm(
                              context,
                              'Allow conversation approvals?',
                              'Trust this client to collect your confirmation for each local proposal. Anyone using its pairing with a compatible client can return a decision. This never enables bank payments.',
                              'Allow conversation approvals')) {
                        db.setConversationReview(g['id'] as String, !required);
                      }
                    })),
        ],
        const SizedBox(height: 20),
        Row(children: [
          Expanded(child: Text('Recent access', style: t.titleLarge)),
          IconButton(
              tooltip: 'Refresh audit',
              onPressed: controller.select,
              icon: const Icon(Icons.refresh))
        ]),
        if (db.lastLocalEdit case final edit?)
          ExpansionTile(
              title: Text('Latest edits by ${edit["client"]}'),
              subtitle: const Text(
                  'Undo is available until the next workspace change.'),
              children: [
                SelectableText(edit['preview'] as String),
                TextButton.icon(
                    icon: const Icon(Icons.undo),
                    label: const Text('Undo this batch'),
                    onPressed: () => controller.run(context, () async {
                          if (await confirm(
                              context,
                              'Undo this batch?',
                              'Restore the previous labels, rules and limits together.',
                              'Undo')) {
                            db.undoLocalEdit(edit['event']['id'] as String);
                            controller.load();
                          }
                        }))
              ]),
        for (final a in db.audit)
          ListTile(
              title: Text('${a["client"]} · ${a["tool"]}'),
              subtitle: Text(
                  '${a["time"]} · ${a["decision"]} · ${a["count"]} records')),
      ])),
    ]);
  }
}
