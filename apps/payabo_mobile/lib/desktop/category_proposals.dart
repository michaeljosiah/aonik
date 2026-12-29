import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'tool_catalog.dart';
import 'tool_reports.dart';
import 'workspace.dart';

String _money(int value) =>
    '${value < 0 ? "-" : ""}£${value.abs() ~/ 100}.${(value.abs() % 100).toString().padLeft(2, "0")}';
String _showRule(CategoryRule r) =>
    '${r.merchant} · ${r.credit ? "Money in" : "Money out"} · ${r.original.isEmpty ? "No category" : r.original}\n'
    '${r.amount == null ? "Any amount" : _money(r.amount!)} · ${r.category} · ${r.treatment} · ${r.enabled ? "Active" : "Paused"}';

/// The MCP can prepare and enqueue a plan. Both review paths rebuild
/// the same preview against current records before a user decision can commit it.
class CategoryPlan {
  CategoryPlan(this.next, this.preview, this.count, Object evidence,
      {this.chatPreview})
      : digest = sha256
            .convert(utf8.encode(jsonEncode([preview, evidence])))
            .toString();

  final Workspace next;
  final String preview, digest;
  final String? chatPreview;
  final int count;

  // An existing single-bank proposal stays intact. Bind the optional join to
  // the complete, current statement and show it as a separate review choice.
  CategoryPlan combineNew(Workspace before, Json grant, String targetId) {
    final person = next.beneficiaries.values
        .where((b) => !before.beneficiaries.containsKey(b.id))
        .singleOrNull;
    final target = next.beneficiaries[targetId];
    final accounts = grantAccounts(grant);
    if (person == null ||
        target == null ||
        !before.beneficiaries.containsKey(targetId) ||
        grant['balances'] != true ||
        !accounts.containsAll(target.accounts) ||
        !accounts.containsAll(person.accounts)) {
      throw const FormatException();
    }
    final copy = next.copy();
    final merged = copy.beneficiaries[targetId]!
        .combine(copy, copy.beneficiaries[person.id]!);
    final statement =
        BeneficiaryStatement(copy, merged, calendarDay(DateTime.now()));
    final prefix =
        'Combine ${person.name} with ${merged.name} · ${merged.sources(copy)}\n${statement.description}\n\n';
    return CategoryPlan(copy, '$prefix$preview', count,
        [digest, merged.toJson(), statement.rows],
        chatPreview: '$prefix${chatPreview ?? preview}');
  }

  CategoryPlan includeMobile(Json grant, Json proposal, Json rule) {
    final args = proposal['args'] as Json;
    final rows = proposal['tool'] == 'payabo_propose_category_batch'
        ? (args['changes'] as List).cast<Json>()
        : [args];
    if (!rows.any((r) =>
        (r['transactionIds'] as List?)?.contains(rule['transactionId']) ==
            true &&
        r['treatment'] == 'ordinary')) {
      throw const FormatException('Select a debit from this batch.');
    }
    final extra =
        prepare(next, grant, toolsByName['payabo_propose_mobile_rule']!, rule);
    return CategoryPlan(extra.next, '$preview\n\n${extra.preview}', count + 1,
        [digest, extra.digest],
        chatPreview: '${chatPreview ?? preview}\n\n${extra.preview}');
  }

  /// Only ordinary labels can use the direct path. Validate both sides so a
  /// relabel cannot silently bring a transfer or held receipt into income.
  Json localUndo(Workspace before, Json grant, Json args) {
    final book = CategoryRuleBook(before);
    final rows = <String, dynamic>{};
    void ordinary(String id) {
      final p = before.postings[id]!;
      final e = before.view(p);
      if (before.allocated(id) ||
          e.held ||
          e.transfer ||
          e.refund ||
          p.original.transfer ||
          p.original.refund ||
          p.original.held ||
          (p.kind != null && p.kind != "ordinary")) {
        throw const FormatException(
            'Use a reviewed proposal for special treatments.');
      }
    }

    for (final item in (args['changes'] as List).cast<Json>()) {
      if (item.containsKey('categoryName')) continue;
      if (item.containsKey('budgetCategory') && grant['budgetWrite'] == true) {
        continue;
      }
      if (item['treatment'] != null && item['treatment'] != 'ordinary') {
        throw const FormatException();
      }
      if (item.containsKey('transactionIds')) {
        for (final id in (item['transactionIds'] as List).cast<String>()) {
          ordinary(id);
          final p = before.postings[id]!;
          rows[id] = [p.override, p.autoRule, p.kind];
        }
      } else if (item['action'] == 'create') {
        ordinary(item['transactionId'] as String);
      } else if (!const {'edit', 'pause', 'resume'}.contains(item['action']) ||
          book.rules[item['ruleId']]?.treatment != 'ordinary') {
        throw const FormatException('Use a reviewed proposal for this change.');
      }
    }
    final data = before.toJson();
    return {
      'preview': preview,
      'rows': rows,
      for (final key in [
        'categoryRules',
        'ignoredRules',
        'customCategories',
        'budgets'
      ])
        key: data[key]
    };
  }

  static CategoryPlan prepare(Workspace w, Json grant, ToolSpec spec, Json a) {
    final reports = ToolReports(w, grant, DateTime.now());
    if (!spec.proposes || !reports.canUse(spec)) throw const FormatException();
    spec.check(a);
    final next = w.copy();
    if (spec.code == 'propose_mobile_rule') {
      final p = w.postings[a['transactionId']];
      final target = a['targetId'] as String;
      final start = isoDay("${a['month']}-01");
      if (p == null ||
          !reports.accounts.containsAll([p.account, target]) ||
          !w.canSplit(p) ||
          !start.isAfter(p.original.day) ||
          w.balances[target]?.isNotEmpty != true) {
        throw const FormatException(
            'Check the example payment, start month and device loan.');
      }
      final rule = MobileRule(p.account, p.original.merchant, target,
          a['principal'] as int, a['airtime'] as int, start);
      rule.save(next);
      final preview = 'New automatic mobile rule · from ${dateKey(start)}\n'
          '${w.accounts[p.account]} · exact payee ${rule.merchant} · once a month\n'
          '${_money(rule.principal)} to ${w.accounts[target]} (capped at remaining principal), '
          '${_money(rule.airtime)} to Mobile airtime, remainder to Mobile extras. '
          'Only new settled bank or statement debits covering both amounts. Skip ambiguous matches and stop at payoff. No money moves.';
      return CategoryPlan(next, preview, 1,
          [spec.code, rule.toJson(), p.toJson(), w.profile(target).toJson()]);
    }
    if (spec.code == 'propose_repayments') {
      final lines = <String>[];
      final evidence = <Object>[];
      final seen = <String>{};
      for (final row in (a['repayments'] as List).cast<Json>()) {
        final target = row['targetId'] as String,
            entry = row['transactionId'] as String;
        final posted = w.postings[entry];
        if (posted == null ||
            !reports.accounts.contains(target) ||
            !reports.accounts.contains(posted.account) ||
            !seen.add(entry)) {
          throw const FormatException();
        }
        final profile = w.profile(target);
        final loan = profile.type.debt && profile.type != AccountType.card;
        if (loan &&
            !['interest', 'fees', 'allocationBasis'].every(row.containsKey)) {
          throw const FormatException();
        }
        final parts = <String, int>{
          for (final line in (row['expenseParts'] as List? ?? []).cast<Json>())
            line['category'] as String: line['pence'] as int
        };
        if (!reports.complete &&
            parts.keys.any((k) => !Workspace().expenseCategory(k))) {
          throw const FormatException();
        }
        final split = next.reconcile(target, entry,
            principal: row['principal'] as int?,
            parts: parts,
            credit: row['creditId'] as String?,
            interest: row['interest'] as int? ?? 0,
            fees: row['fees'] as int? ?? 0,
            estimated: row['allocationBasis'] == 'estimated');
        final credit = w.postings[split.credit];
        lines.add(
            '${dateKey(split.on)} · ${w.accounts[posted.account]} · ${split.payee} · ${_money(posted.original.pence)} · ${w.accounts[target]}\nPrincipal ${_money(split.principal)} · Interest ${_money(split.interest)} · Fees ${_money(split.fees)}${split.estimated ? " (estimated)" : ""}${profile.type == AccountType.card ? credit == null ? " · Missing card credit. Spending may be incomplete." : " · Credit ${dateKey(credit.original.day)} ${credit.original.merchant} (${credit.id})" : ""}');
        if (parts.isNotEmpty) {
          lines.addAll(
              parts.entries.map((e) => '${e.key} · ${_money(e.value)}'));
        }
        evidence.add([
          row,
          profile.toJson(),
          posted.toJson(),
          w.view(posted).toJson(),
          credit?.toJson(),
          w.repayments[entry]?.toJson(),
          split.toJson()
        ]);
      }
      return CategoryPlan(
          next,
          [
            lines.length == seen.length
                ? 'Review ${seen.length} repayment allocations. Only interest and fees count as spending. No money moves.'
                : 'Review ${seen.length} repayment allocations. Principal is excluded from spending. No money moves.',
            ...lines
          ].join('\n\n'),
          seen.length,
          evidence);
    }
    final book = CategoryRuleBook(w);
    final touched = <String>{};
    final rules = <String>{};
    final changes = spec.code == 'propose_category_batch'
        ? (a['changes'] as List).cast<Json>()
        : [a];
    final plans = <CategoryPlan>[];
    final categories = changes.where((e) => e.containsKey('categoryName'));
    final budgets = changes.where((e) => e.containsKey('budgetCategory'));
    final links =
        changes.where((e) => e.containsKey('beneficiaryName')).toList();
    for (final change in [
      ...categories.where((e) => !e.containsKey('parentCategory')),
      ...categories.where((e) => e.containsKey('parentCategory')),
      ...changes.where((e) =>
          !e.containsKey('beneficiaryName') &&
          !e.containsKey('categoryName') &&
          !e.containsKey('budgetCategory')),
      ...budgets,
      ...links
    ]) {
      final kind = change.containsKey('categoryName')
          ? 'payabo_propose_category'
          : change.containsKey('budgetCategory')
              ? 'payabo_propose_budget'
              : change.containsKey('transactionIds')
                  ? 'payabo_propose_transaction_categories'
                  : change.containsKey('aliasAction')
                      ? 'payabo_propose_merchant_alias'
                      : change.containsKey('patternId')
                          ? 'payabo_propose_learning_policy'
                          : change.containsKey('beneficiaryName')
                              ? 'payabo_propose_beneficiary'
                              : 'payabo_propose_category_rule';
      final item = toolsByName[kind]!;
      if (!reports.canUse(item)) throw const FormatException();
      item.check(change);
      plans.add(_item(w, next, reports, item, change, book, touched, rules));
    }
    final total = plans.fold<int>(0, (n, p) => n + p.count);
    final amounts = touched.map((id) => w.postings[id]!.original.pence);
    final incoming = amounts.where((v) => v > 0).fold<int>(0, (n, v) => n + v);
    final outgoing = amounts.where((v) => v < 0).fold<int>(0, (n, v) => n - v);
    final ruleCount = total -
        touched.length -
        links.length -
        categories.length -
        budgets.length;
    String render({bool chat = false}) => [
          '${touched.length} ${touched.length == 1 ? "transaction" : "transactions"} · $ruleCount ${ruleCount == 1 ? "rule change" : "rule changes"}${links.isEmpty ? "" : " · ${links.length} beneficiary setup"}',
          if (categories.isNotEmpty)
            '${categories.length} new category entries',
          if (budgets.isNotEmpty && !chat)
            '${budgets.length} monthly limits · Combined monthly budget after approval ${_money(next.budgets.values.fold<int>(0, (a, b) => a + b))}. Across all accounts. No money moves.',
          if (touched.isNotEmpty)
            'Money out ${_money(outgoing)} · Money in ${_money(incoming)}',
          'Transfers between your own accounts and money held for others are excluded from personal spending, income and recurring forecasts. Recorded bank balances stay unchanged. Refunds are excluded from income.',
          for (final (i, plan) in plans.indexed)
            '${i + 1}. ${chat ? plan.chatPreview ?? plan.preview : plan.preview}',
          if (touched.isNotEmpty)
            'Corrections can teach exact rules for future transactions.'
        ].join('\n\n');
    return CategoryPlan(
        next, render(), total, [spec.code, plans.map((p) => p.digest).toList()],
        chatPreview: render(chat: true));
  }

  static CategoryPlan _item(
      Workspace w,
      Workspace next,
      ToolReports reports,
      ToolSpec spec,
      Json a,
      CategoryRuleBook book,
      Set<String> touched,
      Set<String> rules) {
    if (spec.code == 'propose_category') {
      final label = next.createCategory(a['categoryName'] as String,
          parent: a['parentCategory'] as String?);
      return CategoryPlan(
          next,
          'Add category  ·  $label\nExisting transactions keep their labels.',
          1,
          [spec.code, label]);
    }
    if (spec.code == 'propose_budget') {
      final label = next.categoryNamed(a['budgetCategory'] as String);
      if (label == null ||
          !rules.add('budget/${normalise(label)}') ||
          const {'income', 'transfer in', 'transfer out', 'uncategorized'}
              .contains(normalise(categoryRoot(label)))) {
        throw const FormatException();
      }
      final limit = a['monthlyLimit'] as int;
      final old = w.budgets.entries
          .where((v) => normalise(v.key) == normalise(label))
          .firstOrNull
          ?.value;
      next.putBudget(label, limit);
      return CategoryPlan(
          next,
          '$label · Monthly budget\n${old == null ? "New limit" : _money(old)} → ${_money(limit)}${label.contains(categorySeparator) ? "" : " including subcategories"}',
          1,
          [spec.code, label, old, limit],
          chatPreview:
              '$label · Monthly limit ${_money(limit)} across all accounts');
    }
    if (spec.code == 'propose_beneficiary') {
      final account = a['accountId'] as String;
      if (!reports.accounts.contains(account)) throw const FormatException();
      final labels = (a['labels'] as List).cast<String>();
      final expenses = (a['expenseLabels'] as List? ?? []).cast<String>();
      final name = (a['beneficiaryName'] as String).trim();
      if ([name, ...labels, ...expenses].any((v) =>
          RegExp(r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]')
              .hasMatch(v))) {
        throw const FormatException();
      }
      final person =
          Beneficiary(newId(), account, name, labels, expenses: expenses);
      final target = next.beneficiaries[a['beneficiaryId']];
      if (a.containsKey('beneficiaryId') &&
          (target == null ||
              target.name != name ||
              target.start != null ||
              !reports.accounts.containsAll(target.accounts))) {
        throw const FormatException();
      }
      final current = target?.links[account];
      if (current == null) {
        person.save(next);
      } else if (current.labels.intersection(person.labels).isNotEmpty ||
          !person.labels.containsAll(person.expenses)) {
        throw const FormatException('Only add new held categories.');
      }
      final report =
          BeneficiaryStatement(next, person, calendarDay(DateTime.now()));
      final found =
          report.rows.map((r) => normalise(r['category'] as String)).toSet();
      if (!found.containsAll(person.labels)) throw const FormatException();
      final preview = 'Track held money for $name · ${w.accounts[account]}\n'
          'Link existing and future held categories: ${labels.join(", ")}\n'
          'Expense categories: ${expenses.isEmpty ? "None" : expenses.join(", ")}\n'
          '${report.rows.length} entries · received ${_money(report.received)} · paid out ${_money(report.paid)} · expenses ${_money(report.expenses)}\n'
          'Recorded movement ${_money(report.balance)}. No confirmed opening or reserve. Bank balances are unchanged.';
      if (target != null) {
        final Beneficiary merged;
        if (current == null) {
          merged = target.combine(next, person);
        } else {
          final links = target.links;
          links[account] = BeneficiaryLink(
              {...current.labels, ...person.labels},
              {...current.expenses, ...person.expenses});
          final primary = links.remove(target.account)!;
          merged = Beneficiary(
              target.id, target.account, target.name, primary.labels,
              expenses: primary.expenses,
              additional: links,
              opening: target.opening,
              start: target.start,
              reserve: target.reserve);
          merged.save(next);
        }
        final statement = BeneficiaryStatement(next, merged, report.through);
        return CategoryPlan(
            next,
            '$preview\nCombine $name across ${merged.sources(next)} · combined movement ${_money(statement.balance)}.',
            1,
            [spec.code, a, merged.toJson(), statement.rows]);
      }
      // The account is already bound in a. Keep existing single-bank reviews valid.
      final evidence = [
        for (final row in report.rows) Map.of(row)..remove('accountId')
      ];
      return CategoryPlan(next, preview, 1, [spec.code, a, evidence]);
    }
    if (spec.code == 'propose_learning_policy') {
      final pattern = book.learning.patterns[a['patternId']];
      if (pattern == null ||
          !reports.accounts.contains(pattern.policy.source.account) ||
          !rules.add(pattern.policy.id)) {
        throw const FormatException();
      }
      final old = pattern.policy;
      final mode = a['mode'] as String;
      if (mode == 'remove') {
        if (!pattern.saved || a.length != 2) throw const FormatException();
        next.learningPolicies.remove(old.id);
      } else {
        final policy = old.edit(
            a['minAmount'] as int? ?? old.low,
            a['maxAmount'] as int? ?? old.high,
            a['firstDay'] as int? ?? old.first,
            a['lastDay'] as int? ?? old.last,
            mode);
        policy.validate(w);
        next.learningPolicies[old.id] = policy;
        if (mode == 'automatic' &&
            CategoryRuleBook(next).learning.patterns[old.id]?.blocked !=
                false) {
          throw const FormatException();
        }
      }
      final policy = next.learningPolicies[old.id] ?? old;
      final preview =
          'Contextual match · $mode · ${w.accounts[old.source.account]}\n'
          '${_showRule(old.source)}\n'
          'Amount ${_money(policy.low)} to ${_money(policy.high)} · days ${policy.first}–${policy.last} · ${pattern.months} months\n'
          'Exact rules keep priority. Only automatic mode can change future matches.';
      return CategoryPlan(next, preview, 1, [
        spec.code,
        a,
        pattern.summary,
        pattern.history.map((p) => p.toJson()).toList()
      ]);
    }
    Posting find(Object? id) {
      final p = w.postings[id];
      if (p == null ||
          !p.active ||
          w.allocated(id) ||
          !reports.accounts.contains(p.account) ||
          p.original.pence == 0 ||
          p.original.transfer ||
          p.original.refund) {
        throw const FormatException();
      }
      return p;
    }

    if (spec.code == 'propose_merchant_alias') {
      final p = find(a['transactionId']);
      final original = p.original.merchant;
      final key = normalise(original);
      final alias = a['displayName'] as String?;
      final old = w.aliasFor(p);
      if ((a['aliasAction'] == 'set') != (alias != null) ||
          alias?.trim() == old ||
          !rules.add(jsonEncode([p.account, key]))) {
        throw const FormatException();
      }
      final ids = w.postings.values
          .where((e) =>
              e.active &&
              e.account == p.account &&
              normalise(e.original.merchant) == key)
          .map((e) => e.id)
          .toList()
        ..sort();
      next.nameMerchant(p.account, original, alias);
      return CategoryPlan(
          next,
          '${w.accounts[p.account]} · Original payee $original\nMerchant display name ${old ?? original} → ${alias ?? original}\n${ids.length} posted entries and future matches on this account. Statement labels and categories stay unchanged.',
          1,
          [spec.code, a, old, ids]);
    }
    final label = (a['category'] as String?)?.trim();
    final treatment = a['treatment'] as String?;
    if (label != null &&
        (isPlaceholderCategory(label) ||
            RegExp(r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]')
                .hasMatch(a['category'] as String))) {
      throw const FormatException();
    }
    if (spec.code == 'propose_transaction_categories') {
      final rows = (a['transactionIds'] as List).map(find).toList()
        ..sort((x, y) => x.id.compareTo(y.id));
      final first = rows.first;
      final credit = first.original.pence > 0;
      if ((treatment == 'refund' && !credit) ||
          (rows.length > 1 && !identifiablePayee(first.original.merchant)) ||
          rows.any((p) =>
              p.account != first.account ||
              (p.original.pence > 0) != credit ||
              normalise(p.original.merchant) !=
                  normalise(first.original.merchant))) {
        throw const FormatException();
      }
      final details = <String>[];
      for (final p in rows) {
        if (!touched.add(p.id) || touched.length > 500) {
          throw const FormatException();
        }
        final e = w.view(p);
        details.add('${dateKey(e.day)}    ${_money(e.pence)}    ${e.category}'
            '${e.transfer ? " (transfer)" : e.held ? " (held for others)" : e.refund ? " (refund)" : ""}');
        final target = next.postings[p.id]!;
        target.override = label;
        target.kind = treatment == 'ordinary' ? null : treatment;
        target.autoRule = null;
      }
      return CategoryPlan(
          next,
          '${w.accounts[first.account]} · ${first.original.merchant}\n'
          '${rows.length} selected → $label (${treatment == "held" ? "Held for others" : treatment})\n${details.join("\n")}',
          rows.length,
          [spec.code, label, treatment, rows.map((p) => p.toJson()).toList()]);
    }

    final action = a['action'];
    CategoryRule? old;
    CategoryRule? rule;
    if (action == 'create') {
      if (a.containsKey('ruleId') || label == null || treatment == null) {
        throw const FormatException();
      }
      final p = find(a['transactionId']);
      final e = p.original;
      final amount = a['matchAmount'] as int? ?? e.pence.abs();
      rule = CategoryRule(p.account, e.merchant, e.pence > 0, e.category,
          amount == 0 ? null : amount, label, treatment);
      book.save(rule, into: next);
    } else {
      old = book.rules[a['ruleId']];
      if (old == null ||
          !reports.accounts.contains(old.account) ||
          a.containsKey('transactionId') ||
          (action != 'edit' && a.length != 2)) {
        throw const FormatException();
      }
      if (action == 'delete') {
        book.remove(old, into: next);
      } else {
        final conflict = book.conflicts.contains(old.key) &&
            !w.categoryRules.containsKey(old.key);
        if (action == 'edit') {
          if (a.length == 2 ||
              (conflict && (label == null || treatment == null))) {
            throw const FormatException();
          }
          final amount = a['matchAmount'] as int? ?? old.amount;
          rule = CategoryRule(
              old.account,
              old.merchant,
              old.credit,
              old.original,
              amount == 0 ? null : amount,
              label ?? old.category,
              treatment ?? old.treatment,
              enabled: conflict || old.enabled);
        } else {
          if (conflict || (action == 'resume') == old.enabled) {
            throw const FormatException();
          }
          rule = old.switched(action == 'resume');
        }
        book.save(rule, replacing: old, into: next);
      }
    }
    final target = rule ?? old!;
    for (final key in {if (old != null) old.key, target.key}) {
      if (!rules.add(key)) throw const FormatException();
    }
    final preview = [
      '${w.accounts[target.account]} · $action rule',
      if (old != null) 'Before\n${_showRule(old)}',
      if (rule != null) 'After\n${_showRule(rule)}',
      if (target.amount == null)
        'This covers all amounts for the same payee, direction and bank category. Explicit exact rules take priority.',
      if (action == 'delete')
        'Automatic learning for this match will also stop.',
      'Applies to future transactions only.'
    ].join('\n\n');
    return CategoryPlan(next, preview, 1, [
      spec.code,
      a,
      old?.toJson(),
      rule?.toJson(),
      if (old != null) w.categoryRules.containsKey(old.key)
    ]);
  }

  static CategoryPlan review(Workspace w, Json grant, Json proposal) {
    final spec = toolsByName[proposal['tool']];
    if (spec == null || grant['id'] != proposal['grant']) {
      throw const FormatException();
    }
    final plan = prepare(w, grant, spec, proposal['args'] as Json);
    if (proposal['digest'] != plan.digest) {
      throw const FormatException('Suggestion changed.');
    }
    return plan;
  }
}
