import 'dart:math';

import 'category_review.dart';
import 'compass_goal.dart';
import 'forecast.dart';
import 'insights.dart';
import 'merchant_review.dart';
import 'planning.dart';
import 'portfolio.dart';
import 'position.dart';
import 'recurrence.dart';
import 'statement.dart';
import 'tool_catalog.dart';
import 'workspace.dart';

Set<String> grantAccounts(Json grant) => grant['accounts'] == null
    ? {grant['account'] as String}
    : (grant['accounts'] as List).cast<String>().toSet();

class ToolReports {
  ToolReports(this.workspace, this.grant, this.today);
  final Workspace workspace;
  final Json grant;
  final DateTime today;
  late final accounts = grantAccounts(grant);
  bool get valid =>
      accounts.isNotEmpty && accounts.every(workspace.accounts.containsKey);
  bool get complete => valid && accounts.length == workspace.accounts.length;
  bool canUse(ToolSpec spec) =>
      valid && spec.permitted(grant, complete: complete);
  int count = 0;

  Json run(ToolSpec spec, Json args) {
    if (!canUse(spec)) throw const FormatException();
    spec.check(args);
    if (spec.code == 'calculate_goal_plan') {
      // Only the explicit hypothetical inputs are used in this result.
      final date = isoDay(args['reviewDate']);
      final plan = MonthlyGoalPlan(
        target: args['goalTarget'] as int,
        contribution: args['monthlyContribution'] as int,
        start: isoDay(args['goalStart']),
        deadline: isoDay(args['goalDeadline']),
      );
      final status = plan.review(
          asOf: date, confirmedSaved: args['confirmedSaved'] as int?);
      final due = plan.milestones.where((m) => m.due.isAfter(date)).toList();
      count = 0;
      return {
        'currency': 'GBP',
        'unit': 'pence',
        'hypothetical': true,
        'basis':
            'Explicit inputs only; not a workspace or affordability report.',
        'expectedByReviewDate': status.expectedByToday,
        'confirmedSaved': status.confirmedSaved,
        'remainingPayments': status.remainingPayments,
        'remainingTarget': status.remainingTarget,
        'requiredMonthly': status.requiredMonthly,
        'projectedAtDeadline': status.projectedAtDeadline,
        'track': status.track.name,
        'nextMilestones': [
          for (final m in due.take(12))
            {'due': dateKey(m.due), 'expectedSaved': m.expectedSaved}
        ],
        'moreMilestones': due.length > 12,
      };
    }
    if (spec.code == 'get_goal_programmes') {
      final cursor = args['cursor'] as int? ?? 0;
      final limit = args['limit'] as int? ?? 25;
      final names = workspace.goals.keys.toList()..sort();
      final selected = names.skip(cursor).take(limit).toList();
      count = selected.length;
      return {
        'currency': 'GBP',
        'unit': 'pence',
        'asOf': dateKey(today),
        'basis':
            'Owner-shared goal metadata only. Recorded saved amounts do not establish bank balances.',
        'goals': [for (final name in selected) _goalProgrammeRecord(name)],
        if (cursor + selected.length < names.length)
          'nextCursor': cursor + selected.length,
      };
    }
    final account = args['accountId'] as String?;
    if (account != null && !accounts.contains(account)) {
      throw const FormatException();
    }
    final selected = account == null ? accounts : {account};
    if (spec.code == 'list_commitments' ||
        spec.code == 'get_commitment_occurrences') {
      final cursor = args['cursor'] as int? ?? 0;
      final limit = args['limit'] as int? ?? 25;
      final rows = spec.code == 'list_commitments'
          ? [
              for (final c in workspace.billCommitments.values
                  .where((c) => selected.contains(c.account)))
                c.toJson()
            ]
          : workspace
              .commitmentOccurrences(
                  selected, isoDay(args['from']), isoDay(args['to']), today)
              .map((o) => o.report(today))
              .toList();
      final page = rows.skip(cursor).take(limit).toList();
      count = page.length;
      return {
        'asOf': dateKey(today),
        'unit': 'pence',
        'currency': 'GBP',
        'coverage':
            'Local recorded payment evidence. Absence is not proof of nonpayment.',
        'records': page,
        'nextCursor':
            cursor + page.length < rows.length ? cursor + page.length : null
      };
    }
    final window = args.containsKey('from');
    final data = Insights(workspace, selected, today,
        start: window ? isoDay(args['from']) : null,
        end: window ? isoDay(args['to']) : null);
    final rows = window ? data.rows : data.all;
    count = rows.length;
    final result = _compute(data, spec.code, args);
    return {
      'currency': 'GBP',
      'unit': 'pence',
      'asOf': dateKey(today),
      'accountCount': selected.length,
      'lastSaved': workspace.updated,
      'lastSync': selected.length == 1
          ? (workspace.links[selected.first]?['synced'])
          : null,
      'firstRecorded': data.all.isEmpty ? null : dateKey(data.all.last.day),
      'lastRecorded': data.all.isEmpty ? null : dateKey(data.all.first.day),
      'coverage': 'Recorded entries only. Imports may be incomplete.',
      if (window) ...{
        'from': args['from'],
        'to': args['to'],
        'excludedTransfers': data.spend.transfers,
        'excludedHeldForOthers': data.spend.held
      },
      ...result
    };
  }

  Json _goalProgrammeRecord(String name) {
    final goal = workspace.goals[name]!;
    final programme = workspace.goalProgrammes[name];
    final review = programme?.review(goal.target, goal.saved, today);
    return {
      'goal': name,
      'target': goal.target,
      'recordedSaved': goal.saved,
      'programme': programme?.toJson(),
      'confirmedSaved': review?.confirmedSaved,
      'track': review?.track.name ?? 'unplanned',
      'expectedByToday': review?.expectedByToday,
      'requiredMonthly': review?.requiredMonthly,
      'remainingTarget': review?.remainingTarget,
    };
  }

  Json _compute(Insights data, String tool, Json a) {
    final ids = data.accounts;
    final position = Position(data);
    final days = a['days'] as int? ?? 30;
    late final series = detectSeries(data);
    late final bills = series.where((s) => !s.incoming);
    late final debits = Portfolio(data).upcoming(
        today.add(Duration(days: days - 1)),
        includeDebt: grant['balances'] == true);
    late final spend = data.spend;
    Json page(Iterable<Json> source, [String field = 'records']) {
      final cursor = a['cursor'] as int? ?? 0, limit = a['limit'] as int? ?? 25;
      final items = source.skip(cursor).take(limit + 1).toList();
      count = min(items.length, limit);
      return {
        field: items.take(limit).toList(),
        'nextCursor': items.length > limit ? cursor + limit : null
      };
    }

    Json recurring(Iterable<Series> matches) =>
        {'estimated': true, ...page(matches.map((s) => s.report()))};
    late final book = Portfolio(data);
    switch (tool) {
      case 'get_investment_overview':
        return page(
            ids.where((id) => workspace.latestMoneybox(id) != null).map((id) {
              final s = workspace.latestMoneybox(id)!;
              return {
                'accountId': id,
                'label': workspace.accounts[id],
                'kind': s.kind,
                'from': s.from,
                'to': s.to,
                'totals': s.totals,
                'source': 'Moneybox statement',
                'liquidity': 'Not instant-access cash',
                'coverage':
                    'Latest statement only; overlapping periods not summed',
                'transactionCount': s.transactions.length,
                'holdingCount': s.holdings.length
              };
            }),
            'investments');
      case 'get_investment_holdings':
      case 'get_investment_transactions':
        final s = workspace.latestMoneybox(a['accountId'] as String);
        if (s == null) {
          throw const FormatException(
              'No Moneybox statement for this shared account.');
        }
        return {
          'source': 'Moneybox statement',
          'from': s.from,
          'to': s.to,
          'descriptionReviewRequired': true,
          ...page(
              tool == 'get_investment_holdings' ? s.holdings : s.transactions,
              tool == 'get_investment_holdings' ? 'holdings' : 'transactions')
        };

      case 'get_account_profiles':
        return page(ids.map(book.details), 'profiles');
      case 'get_net_worth_history':
        return {
          'history': book.history(),
          'basis':
              'Reconstructed from dated observations and current ownership and beneficiary settings.'
        };
      case 'get_debt_commitments':
        return page(
            book.commitments(today.add(Duration(days: days))), 'payments');
      case 'simulate_debt_payoff':
        final result = book.simulate(a['targetId'] as String,
            payment: a['payment'] as int?, extra: a['extra'] as int? ?? 0);
        (result['baseline'] as Json).remove('schedule');
        final payments =
            (result['scenario'] as Json).remove('schedule') as List<Json>;
        return {...result, ...page(payments, 'schedule')};
      case 'list_mobile_rules':
        return page(workspace.mobileRules.values
            .where((r) => ids.contains(r.target) && ids.contains(r.account))
            .map((r) => r.toJson()));
      case 'list_repayments':
        return page(workspace.repayments.values
            .where((r) =>
                ids.contains(r.account) &&
                ids.contains(workspace.postings[r.entry]?.account))
            .map((r) => <String, dynamic>{
                  ...r.toJson(),
                  'principal': r.principal,
                  'current': r.current(workspace),
                  'missingCredit':
                      workspace.profile(r.account).type == AccountType.card &&
                          r.credit == null
                }));
      case 'find_repayment_matches':
        final id = a['targetId'] as String;
        if (!ids.contains(id)) throw const FormatException();
        final q = normalise(a['query'] as String? ?? '');
        final candidates = workspace
            .paymentCandidates(id, scope: ids)
            .where((e) => normalise(e.merchant).contains(q));
        return page(candidates.map((e) {
          final credits = workspace.cardMatches(id, e);
          return <String, dynamic>{
            ...data.transaction(e),
            'matchCount': credits.length,
            'creditIds': credits.take(50).map((p) => p.id).toList()
          };
        }));
      case 'find_transfer_matches':
        final source = a['sourceAccountId'] as String;
        final destination = a['destinationAccountId'] as String;
        if (source == destination ||
            !ids.contains(source) ||
            !ids.contains(destination)) {
          throw const FormatException();
        }
        final query = normalise(a['query'] as String? ?? '');
        final index = groupBy(
            data.all.where((e) =>
                !e.refund &&
                !e.day.isAfter(today) &&
                ((e.pence > 0 && data.accountOf(e) == destination) ||
                    (e.pence < 0 && data.accountOf(e) == source))),
            (e) => (e.pence, e.day));
        Iterable<StatementEntry> nearby(StatementEntry row) sync* {
          for (final offset in [0, 1, -1, 2, -2]) {
            yield* index[(-row.pence, row.day.add(Duration(days: offset)))] ??
                const <StatementEntry>[];
          }
        }
        Iterable<Json> pairs() sync* {
          for (final debit in data.rows.where((e) =>
              data.accountOf(e) == source &&
              e.pence < 0 &&
              !e.refund &&
              !e.day.isAfter(today) &&
              matchesEntry(e, {'query': query}, alias: data.alias(e)))) {
            final credits = nearby(debit).toList();
            for (final credit in credits) {
              final count = nearby(credit).length;
              yield {
                'debit': data.transaction(debit),
                'credit': data.transaction(credit),
                'lagDays': credit.day.difference(debit.day).inDays,
                'creditCandidates': credits.length,
                'debitCandidates': count,
                'ambiguous': count > 1 || credits.length > 1
              };
            }
          }
        }
        return {
          'basis':
              'Equal GBP amounts within two calendar days. Confirm ownership and purpose. Review subsequent purchases separately. Do not count both legs as spending.',
          ...page(pairs())
        };
      case 'list_categories':
        final all = (complete ? workspace : Workspace()).categoryNames.toList();
        final search = normalise(a['query'] as String? ?? '');
        return page(all
            .where((label) => normalise(label).contains(search))
            .map((label) => {
                  'category': label,
                  'parent': label.contains(categorySeparator)
                      ? categoryRoot(label)
                      : null,
                  'source':
                      complete && workspace.customCategories.contains(label)
                          ? 'custom'
                          : 'stock',
                  'placeholder': isPlaceholderCategory(label)
                }));
      case 'list_merchant_profiles':
        return page(MerchantReview(data).profiles(a['query'] as String? ?? ''));
      case 'review_recurring_payments':
        final review = MerchantReview(data);
        final query = normalise(a['query'] as String? ?? '');
        return {
          'estimated': true,
          'basis':
              'Potential repeats in posted personal spending. Check evidence before treating them as bills. Forecasts use a separate active schedule.',
          ...page(review.candidates.map(review.describe).where((r) =>
              normalise('${r["merchant"]} ${r["statementLabels"]}')
                  .contains(query)))
        };
      case 'get_recurring_evidence':
        final review = MerchantReview(data);
        final s =
            review.candidates.where((s) => s.id == a['seriesId']).firstOrNull;
        if (s == null) throw const FormatException();
        return {
          ...review.describe(s),
          ...page(s.history.map(data.transaction))
        };
      case 'list_learning_patterns':
        final learning = CategoryRuleBook(workspace).learning;
        return {
          'reviewDue': workspace.lastLearningReview == null ||
              today.difference(isoDay(workspace.lastLearningReview)).inDays >=
                  7,
          ...page(learning.patterns.values
              .where((p) => ids.contains(p.policy.source.account))
              .map((p) => {
                    ...p.summary,
                    'evidenceIds': p.history.take(12).map((e) => e.id).toList()
                  }))
        };
      case 'list_category_matches':
        final learning = CategoryRuleBook(workspace).learning;
        return page(learning.review(ids).map((pair) {
          final (p, m) = pair;
          final r = m.pattern.policy;
          return {
            ...data.transaction(workspace.view(p)),
            'patternId': r.id,
            'suggestedCategory': r.source.category,
            'treatment': r.source.treatment,
            'score': m.score,
            'reason': m.reason,
            'ambiguous': m.ambiguous,
            'blocked': m.pattern.blocked
          };
        }));
      case 'list_beneficiaries':
        return page(workspace.beneficiaries.values
            .where((b) => ids.containsAll(b.accounts))
            .map((b) => {
                  ...BeneficiaryStatement(workspace, b, today).summary,
                  'links': b.links.map((k, v) => MapEntry(k, v.toJson())),
                  'labels': b.labels.toList(),
                  'expenseLabels': b.expenses.toList()
                }));
      case 'get_beneficiary_activity':
        final b = workspace.beneficiaries[a['beneficiaryId']];
        if (b == null || !ids.containsAll(b.accounts)) {
          throw const FormatException();
        }
        final report = BeneficiaryStatement(workspace, b, today);
        return {
          ...report.summary,
          'recentMonths': report.months.take(12).toList(),
          ...page(report.rows)
        };
      case 'list_uncategorised_transactions':
        final query = normalise(a['query'] as String? ?? '');
        return page([
          for (final account in ids)
            for (final group in categoryGroups(workspace, account: account))
              if (normalise(group.name).contains(query))
                for (final e in group.entries)
                  {
                    ...data.transaction(e),
                    'sameAmountCount': group.repeats[e.pence] ?? 1,
                    'bankCategory': workspace.postings[e.id]!.original.category,
                    'suggestedCategory': group.suggestions[e.pence]
                  }
        ]);
      case 'list_category_rules':
        final book = CategoryRuleBook(workspace);
        final query = normalise(a['query'] as String? ?? '');
        return page([
          for (final r in book.rules.values)
            if (ids.contains(r.account) &&
                normalise('${r.merchant} ${r.category}').contains(query))
              {
                ...r.toJson(),
                'ruleId': r.key,
                'saved': workspace.categoryRules.containsKey(r.key),
                'needsReview': book.conflicts.contains(r.key) &&
                    !workspace.categoryRules.containsKey(r.key),
                'manual': book.examples[r.key]?.length ?? 0,
                'automatic': book.applied[r.key]?.length ?? 0
              }
        ]);
      case 'list_category_proposals':
        return page([
          for (final p in grant['proposals'] as List? ?? [])
            {
              'proposalId': p['id'],
              'tool': p['tool'],
              'arguments': p['args'],
              'created': p['created'],
              'status': 'pending'
            }
        ]);
      case 'get_spending_summary':
        return {
          'moneyIn': spend.incoming,
          'refunds': spend.refunds,
          'spending': spend.outgoing,
          'net': spend.net,
          'records': data.rows.length
        };
      case 'get_category_breakdown':
        final grouped = spend.categories.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        final counts = groupBy(
            data.debits.expand((e) => e.categoryRows), (e) => e.category);
        return {
          'categories': [
            for (final g in grouped)
              {
                'category': g.key,
                'spending': g.value,
                'records': counts[g.key]!.length
              }
          ]
        };
      case 'compare_periods':
        final baseline = Spending(
                data.range(isoDay(a['baselineFrom']), isoDay(a['baselineTo'])))
            .outgoing;
        final delta = spend.outgoing - baseline;
        return {
          'baselineFrom': a['baselineFrom'],
          'baselineTo': a['baselineTo'],
          'spending': spend.outgoing,
          'baseline': baseline,
          'change': delta,
          'percent': baseline == 0 ? null : delta * 100 / baseline
        };
      case 'list_accounts':
        return page(
            ids.map((id) => {'accountId': id, 'label': workspace.accounts[id]}),
            'accounts');
      case 'get_data_coverage':
        return page(ids.map(data.coverage), 'accounts');
      case 'get_account_balance':
        return page(ids.map(position.balance), 'balances');
      case 'get_balance_history':
        final points = <Json>[
          for (final id in ids)
            for (final point in position.history(id))
              if (!calendarDay(point.at).isBefore(data.from) &&
                  !calendarDay(point.at).isAfter(data.to))
                {'accountId': id, ...point.toJson()}
        ];
        points.sort((a, b) => (b['at'] as String).compareTo(a['at'] as String));
        return page(points);
      case 'get_financial_position':
        return position.report(includeItems: false);
      case 'get_net_worth':
        return position.report(includeItems: true);
      case 'get_transaction':
        final e = data.all.where((e) => e.id == a['id']).firstOrNull;
        if (e == null) throw const FormatException();
        count = 1;
        return data.transaction(e);
      case 'search_transactions':
        return page(data.rows
            .where((e) => matchesEntry(e, a, alias: data.alias(e)))
            .map((e) {
          final record = data.transaction(e);
          if (grant['version'] != 2) {
            record.remove('id');
            record.remove('accountId');
          }
          return record;
        }));
      case 'get_merchant_summary':
        return data.merchant(a['merchant'] as String);
      case 'get_top_merchants':
        return page(data.merchants);
      case 'get_spending_trends':
        return page(data.trends);
      case 'detect_unusual_spending':
        return page(data.unusual);
      case 'detect_duplicate_transactions':
        return page(data.duplicates);
      case 'get_spending_patterns':
        return data.patterns;
      case 'get_income_summary':
        return data.incomeReport;
      case 'get_income_sources':
        return page(data.sources);
      case 'detect_recurring_income':
        return recurring(series.where((s) => s.incoming));
      case 'forecast_income':
        final credits = schedule(
            series.where((s) => s.incoming),
            today.add(const Duration(days: 1)),
            today.add(Duration(days: days)));
        return {
          'estimated': true,
          'income': total(credits.map((d) => d.series.amount)),
          ...page(credits.map((d) => d.report()))
        };
      case 'get_income_stability':
        return data.stability;
      case 'get_recurring_payments':
        return recurring(bills);
      case 'get_subscriptions':
        return recurring(bills.where((s) => s.subscription));
      case 'get_upcoming_bills':
        return {
          'estimated': true,
          'bills': total(debits.map((d) => d['amount'] as int)),
          ...page(debits)
        };
      case 'get_bill_calendar':
        final amounts = <String, int>{}, counts = <String, int>{};
        for (final d in debits) {
          final day = d['day'] as String;
          amounts[day] = (amounts[day] ?? 0) + (d['amount'] as int);
          counts[day] = (counts[day] ?? 0) + 1;
        }
        return {
          'estimated': true,
          ...page(amounts.entries.map(
              (e) => {'day': e.key, 'bills': e.value, 'count': counts[e.key]}))
        };
      case 'detect_bill_changes':
        return recurring(bills.where((s) => s.amount != s.previous));
      case 'get_payment_history':
        final s = series.where((s) => s.id == a['seriesId']).firstOrNull;
        if (s == null) throw const FormatException();
        return page(s.history.map(data.transaction));
      case 'forecast_cashflow':
      case 'forecast_balance':
      case 'get_safe_to_spend':
      case 'simulate_scenario':
        Json project(bool scenario) => Forecast(data,
                days: days,
                includeDebt: grant['balances'] == true,
                cashOnly: tool == 'forecast_cashflow',
                openingOverride: a['opening'] as int?,
                dailyOverride: a['dailyCost'] as int?,
                expense: scenario ? a['expense'] as int : 0,
                expenseDay: scenario ? isoDay(a['expenseDate']) : null,
                reserve: a['reserve'] as int? ?? 0)
            .report;
        final scenario = tool == 'simulate_scenario';
        final result = project(scenario);
        final daily = result.remove('timeline') as List<Json>;
        if (scenario) {
          final base = project(false);
          result['baseline'] = {
            for (final k in ['minimum', 'closing', 'safeToSpend', 'shortfall'])
              k: base[k]
          };
        }
        return {
          'estimated': true,
          ...result,
          if (tool != 'get_safe_to_spend') ...page(daily, 'timeline')
        };
      case 'get_budget_status':
        final month = a['month'] as String;
        return {
          'month': month,
          ...page(workspace.budgets.entries.map((e) {
            final used = spentOn(data.all, e.key, month);
            return {
              'category': e.key,
              'limit': e.value,
              'spent': used,
              'remaining': e.value - used
            };
          }))
        };
      case 'get_savings_goals':
        return page(workspace.goals.entries.map((e) => {
              'goal': e.key,
              'target': e.value.target,
              'saved': e.value.saved,
              'gap': max(0, e.value.target - e.value.saved)
            }));
      case 'get_savings_rate':
        return data.savings;
      case 'identify_savings_opportunities':
        return page(data.opportunities);
      default:
        throw const FormatException();
    }
  }
}
