import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

import 'compass_programme.dart';
import 'moneybox_statement.dart';
import 'statement.dart';

part 'category_rules.dart';
part 'category_catalogue.dart';
part 'beneficiaries.dart';
part 'learning.dart';
part 'account_profile.dart';
part 'repayment.dart';
part 'mobile_rule.dart';
part 'commitments.dart';

typedef Json = Map<String, dynamic>;
String newId() => const Uuid().v4();
String normalise(String s) =>
    s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
String dateKey(DateTime d) => d.toIso8601String().substring(0, 10);
String stamp() => DateTime.now().toUtc().toIso8601String();
DateTime calendarDay(DateTime d) => DateTime.utc(d.year, d.month, d.day);
DateTime isoDay(Object? value) {
  if (value is String && RegExp(r'^\d{4}-\d\d-\d\d$').hasMatch(value)) {
    final date = DateTime.tryParse('${value}T00:00:00Z');
    if (date != null &&
        dateKey(date) == value &&
        date.year >= 1900 &&
        date.year <= 9998) {
      return date;
    }
  }
  throw const FormatException('Use a valid YYYY-MM-DD date.');
}

class BalancePoint {
  const BalancePoint(this.at, this.cleared, this.available, this.source);
  final DateTime at;
  final int cleared;
  final int? available;
  final String source;
  Json toJson() => {
        'at': at.toUtc().toIso8601String(),
        'cleared': cleared,
        'available': available,
        'source': source
      };
  factory BalancePoint.read(Json j) => BalancePoint(
      DateTime.parse(j['at'] as String).toUtc(),
      j['cleared'] as int,
      j['available'] as int?,
      j['source'] as String);
}

class Valuation {
  const Valuation(this.label, this.amount, this.debt, this.day);
  final String label;
  final int amount;
  final bool debt;
  final DateTime day;
  Json toJson() =>
      {'label': label, 'amount': amount, 'debt': debt, 'day': dateKey(day)};
  factory Valuation.read(Json j) => Valuation(j['label'] as String,
      j['amount'] as int, j['debt'] as bool, isoDay(j['day']));
}

class Posting {
  Posting(this.account, this.source, this.original,
      {String? id,
      this.batch,
      this.remote,
      this.status = 'settled',
      this.override,
      this.kind,
      this.autoRule,
      this.prediction,
      this.predictedKind,
      this.excluded = false})
      : id = id ?? newId();
  final String id;
  final String account;
  final String source;
  final String? batch;
  final String? remote;
  StatementEntry original;
  String status;
  String? override;
  String? kind;
  String? autoRule;
  String? prediction, predictedKind;
  void applyPrediction(CategoryRule rule, String key) {
    autoRule = key;
    prediction = override = rule.category;
    predictedKind = rule.treatment;
    kind = rule.treatment == 'ordinary' ? null : rule.treatment;
  }

  bool excluded;
  bool get active => status == 'settled' && !excluded;
  Json toJson() => {
        'id': id,
        'account': account,
        'source': source,
        'original': original.toJson(),
        'batch': batch,
        'remote': remote,
        'status': status,
        'override': override,
        'kind': kind,
        if (autoRule != null) 'autoRule': autoRule,
        if (prediction != null) 'prediction': prediction,
        if (predictedKind != null) 'predictedKind': predictedKind,
        'excluded': excluded
      };
  factory Posting.read(Json j) => Posting(
      j['account'] as String,
      j['source'] as String,
      StatementEntry.fromJson(j['original'] as List<dynamic>),
      id: j['id'] as String,
      batch: j['batch'] as String?,
      remote: j['remote'] as String?,
      status: j['status'] as String,
      override: j['override'] as String?,
      kind: j['kind'] as String?,
      autoRule: j['autoRule'] as String?,
      prediction: j['prediction'] as String?,
      predictedKind: j['predictedKind'] as String?,
      excluded: j['excluded'] as bool);
}

class ImportReview {
  ImportReview(
      this.account, this.hash, this.additions, this.overlap, this.repeat);
  final String account;
  final String hash;
  final List<StatementEntry> additions;
  final List<StatementEntry> overlap;
  final bool repeat;
}

class Workspace {
  bool cautiousLearning = false;
  Workspace();
  final accounts = <String, String>{};
  final profiles = <String, AccountProfile>{};
  final repayments = <String, Repayment>{};
  final purchases = <String, ExpenseSplit>{};
  final mobileRules = <String, MobileRule>{};
  bool allocated(Object? id) =>
      repayments.containsKey(id) || purchases.containsKey(id);
  final postings = <String, Posting>{};
  final batches = <Json>[];
  final rules = <String, String>{};
  final categoryRules = <String, CategoryRule>{};
  final ignoredRules = <String>{};
  final merchantAliases = <String, Map<String, String>>{};
  String? aliasFor(Posting p) =>
      merchantAliases[p.account]?[normalise(p.original.merchant)];
  void nameMerchant(String account, String original, String? alias) {
    final name = normalise(original);
    if (!accounts.containsKey(account) ||
        !identifiablePayee(name) ||
        (alias != null &&
            (!identifiablePayee(alias) ||
                alias.length > 100 ||
                RegExp(r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]')
                    .hasMatch(alias)))) {
      throw const FormatException(
          'Use an identifiable merchant and a display name up to 100 characters.');
    }
    if (alias == null) {
      merchantAliases[account]?.remove(name);
      if (merchantAliases[account]?.isEmpty == true) {
        merchantAliases.remove(account);
      }
    } else {
      (merchantAliases[account] ??= {})[name] = alias.trim();
    }
  }

  final beneficiaries = <String, Beneficiary>{};
  final learningPolicies = <String, LearningPolicy>{};
  final skippedMatches = <String>{};
  String? lastLearningReview;
  final budgets = <String, int>{};
  final customCategories = <String>{};
  final goals = <String, ({int target, int saved})>{};
  // Programmes share the existing manual target/saved records. A workspace
  // upgrades only when a programme is explicitly added, never on read.
  final goalProgrammes = <String, GoalProgramme>{};
  final billCommitments = <String, BillCommitment>{};
  final commitmentConfirmations = <String, Json>{};
  final commitmentAlertAcknowledgements = <String>{};

  bool isSplitGoal(String name) => links.values.any((link) {
        final split = (link['spaceSync'] as Json?)?['split'];
        return split is Json &&
            (split['first'] == name || split['remainder'] == name);
      });
  void setGoalProgramme(String name,
      {required DateTime start,
      required DateTime deadline,
      required int monthlyContribution,
      required int priority,
      required bool confirmedProgress}) {
    final goal = goals[name];
    if (goal == null || isSplitGoal(name)) {
      throw const FormatException(
          'Use an independent manual savings goal, not a Space allocation.');
    }
    final next = GoalProgramme(
        id: goalProgrammes[name]?.id ?? newId(),
        start: start,
        deadline: deadline,
        monthlyContribution: monthlyContribution,
        priority: priority,
        confirmedProgress: confirmedProgress);
    next.plan(goal.target);
    goalProgrammes[name] = next;
  }

  void replaceSavingsGoal(
      String? previous, String name, int target, int saved) {
    if (name.trim().isEmpty ||
        target <= 0 ||
        saved < 0 ||
        (previous != null && !goals.containsKey(previous)) ||
        goals.keys
            .any((k) => k != previous && normalise(k) == normalise(name))) {
      throw const FormatException('Check goal name, target and saved amount.');
    }
    final programme = previous == null ? null : goalProgrammes[previous];
    final old = previous == null ? null : goals[previous];
    programme?.plan(target);
    if (previous != null) {
      goals.remove(previous);
      goalProgrammes.remove(previous);
    }
    goals[name] = (target: target, saved: saved);
    if (programme != null) {
      // Editing saved progress requires a fresh explicit confirmation.
      goalProgrammes[name] = GoalProgramme(
          id: programme.id,
          start: programme.start,
          deadline: programme.deadline,
          monthlyContribution: programme.monthlyContribution,
          priority: programme.priority,
          confirmedProgress:
              programme.confirmedProgress && old?.saved == saved);
    }
  }

  void removeSavingsGoal(String name) {
    goals.remove(name);
    goalProgrammes.remove(name);
  }

  final links = <String, Json>{};
  final balances = <String, List<BalancePoint>>{};
  // Original provider periods are preserved separately from bank ledger entries.
  // Access through the account grant only, never aggregate overlapping periods.
  final moneyboxStatements = <String, List<MoneyboxStatement>>{};

  String importMoneybox(MoneyboxStatement statement) {
    if (!const {
          'Stocks & Shares ISA',
          'Lifetime ISA',
          'Personal Pension',
          '95 Day Notice'
        }.contains(statement.kind) ||
        statement.raw['coverReconciled'] != true ||
        statement.raw['cashReconciled'] != true ||
        statement.to.compareTo(dateKey(DateTime.now())) > 0) {
      throw const FormatException(
          'Choose a reconciled Moneybox statement ending today or earlier.');
    }
    final matches = moneyboxStatements.entries
        .where((e) => e.value.any((s) => s.key == statement.key))
        .toList();
    if (matches.length > 1) {
      throw const FormatException('Ambiguous Moneybox account.');
    }
    late final String id;
    if (matches.isEmpty) {
      if (accounts.entries.any((e) =>
              !moneyboxStatements.containsKey(e.key) &&
              (normalise(e.value).contains('moneybox') ||
                  normalise(profile(e.key).provider) == 'moneybox')) ||
          valuations.values
              .any((v) => normalise(v.label).contains('moneybox'))) {
        throw const FormatException(
            'An existing manual Moneybox asset may overlap. Reconcile it before importing to avoid double counting.');
      }
      final base = 'Moneybox · ${statement.kind}';
      final label = accounts.values.any((v) => normalise(v) == normalise(base))
          ? '$base · ${statement.key.substring(0, 8)}'
          : base;
      id = addAccount(label);
      configure(
          id,
          AccountProfile(
              statement.kind == 'Personal Pension'
                  ? AccountType.pension
                  : AccountType.investment,
              provider: 'Moneybox'));
    } else {
      id = matches.single.key;
    }
    final periods = moneyboxStatements.putIfAbsent(id, () => []);
    final existing = periods
        .where((s) => s.from == statement.from && s.to == statement.to)
        .firstOrNull;
    if (existing != null) {
      if (jsonEncode(existing.raw) != jsonEncode(statement.raw)) {
        throw const FormatException(
            'Conflicting statement for this period. Review before replacing.');
      }
      return id;
    }
    for (final s in periods) {
      if (s.to == statement.to && s.closing != statement.closing ||
          s.from == statement.from && s.opening != statement.opening ||
          s.to == statement.from && s.closing != statement.opening ||
          s.from == statement.to && s.opening != statement.closing) {
        throw const FormatException(
            'Conflicting Moneybox valuation. Review source statements.');
      }
    }
    for (final (day, value) in [
      (statement.from, statement.opening),
      (statement.to, statement.closing)
    ]) {
      final date = isoDay(day);
      final same =
          balances[id]?.where((p) => calendarDay(p.at) == date).toList() ?? [];
      if (same.any((p) => p.cleared != value)) {
        throw const FormatException(
            'Existing valuation conflicts with Moneybox statement.');
      }
      recordValue(id, date, value, source: 'Moneybox statement');
    }
    periods.add(statement);
    return id;
  }

  MoneyboxStatement? latestMoneybox(String id) {
    final periods = [...?moneyboxStatements[id]]..sort((a, b) =>
        b.to.compareTo(a.to) != 0
            ? b.to.compareTo(a.to)
            : a.from.compareTo(b.from));
    return periods.firstOrNull;
  }

  final valuations = <String, Valuation>{};
  String updated = stamp();

  void observe(String account, BalancePoint point) {
    if (!accounts.containsKey(account)) {
      throw const FormatException('Unknown account.');
    }
    final series = balances.putIfAbsent(account, () => []);
    series.removeWhere((p) => p.at.isAtSameMomentAs(point.at));
    series.add(point);
    series.sort((a, b) => b.at.compareTo(a.at));
  }

  void valueItem(String id, Valuation item) {
    if (item.amount < 0 ||
        item.label.trim().isEmpty ||
        valuations.entries.any((e) =>
            e.key != id && normalise(e.value.label) == normalise(item.label))) {
      throw const FormatException('Use a unique name and non-negative amount.');
    }
    valuations[id] = item;
  }

  String addAccount(String name) {
    final label = name.trim();
    if (label.isEmpty ||
        accounts.values.any((v) => normalise(v) == normalise(label))) {
      throw const FormatException('Choose a unique account name.');
    }
    final id = newId();
    accounts[id] = label;
    return id;
  }

  void addManual(String account, StatementEntry e) {
    if (!accounts.containsKey(account)) throw StateError('Unknown account');
    final post = Posting(account, 'Manual', e);
    if (isPlaceholderCategory(e.category)) CategoryRuleBook(this).apply(post);
    postings[post.id] = post;
  }

  StatementEntry view(Posting p) {
    final split = repayments[p.id] ?? purchases[p.id];
    if (split != null && split.current(this)) return split.analyse(p);
    if (profile(p.account).type == AccountType.card && p.original.pence > 0) {
      final credit = p.original;
      return StatementEntry(credit.day, credit.merchant, credit.category,
          credit.pence, credit.transfer,
          id: p.id, refund: credit.refund, reason: 'Card statement credit');
    }
    final e = p.original;
    final rule = rules[normalise(e.merchant)];
    final label = p.override ?? rule ?? e.category;
    final reason = p.autoRule != null
        ? p.autoRule!.startsWith('context:')
            ? 'Contextual match for ${e.merchant}'
            : 'Automatic rule for ${e.merchant}'
        : p.override != null
            ? 'Your correction'
            : rule != null
                ? 'Merchant rule for ${e.merchant}'
                : p.source;
    return StatementEntry(e.day, e.merchant, label, e.pence,
        p.kind == null ? e.transfer : p.kind == 'transfer',
        id: p.id,
        reason: reason,
        held: p.kind == null ? e.held : p.kind == 'held',
        refund: p.kind == null ? e.refund : p.kind == 'refund');
  }

  List<StatementEntry> entries(String? account) {
    final result = postings.values
        .where((p) => p.active && (account == null || p.account == account))
        .map(view)
        .toList();
    result.sort((a, b) =>
        a.day == b.day ? a.id.compareTo(b.id) : b.day.compareTo(a.day));
    return result;
  }

  ImportReview preview(String account, List<StatementEntry> input) {
    // Category edits never turn an old purchase into a new one.
    String identity(StatementEntry e) =>
        jsonEncode([dateKey(e.day), normalise(e.merchant), e.pence]);
    final keys = input.map(identity).toList()..sort();
    final hash = sha256.convert(utf8.encode(jsonEncode(keys))).toString();
    final repeat =
        batches.any((b) => b['account'] == account && b['hash'] == hash);
    final counts = <String, int>{};
    for (final p
        in postings.values.where((p) => p.account == account && p.active)) {
      counts.update(identity(p.original), (n) => n + 1, ifAbsent: () => 1);
    }
    final additions = <StatementEntry>[];
    final overlap = <StatementEntry>[];
    for (final e in input) {
      final key = identity(e);
      if ((counts[key] ?? 0) > 0) {
        overlap.add(e);
        counts[key] = counts[key]! - 1;
      } else {
        additions.add(e);
      }
    }
    return ImportReview(account, hash, additions, overlap, repeat);
  }

  /// Compare adjacent statements in either order, including historical backfill.
  /// Never infer a starting balance from an incomplete month.
  String? statementContinuity(String account, BankStatement input) {
    final period = input.period;
    if (period == null || input.accountKey == null) return null;
    final months = batches.where((b) =>
        b['account'] == account &&
        b['statementAccount'] == input.accountKey &&
        b['periodStart'] != null);
    var adjacent = 0;
    for (final b in months) {
      final from = isoDay(b['periodStart']);
      final to = isoDay(b['periodEnd']);
      final before = period.start.difference(to).inDays;
      final after = from.difference(period.end).inDays;
      if (before <= 0 && after <= 0) {
        throw const FormatException(
            'This statement overlaps an imported monthly statement. Check its dates.');
      }
      if ((before == 1 && b['closingPence'] != period.opening) ||
          (after == 1 && b['openingPence'] != period.closing)) {
        throw const FormatException(
            'The balances of consecutive statements do not match. Check the account and statement dates.');
      }
      if (before == 1 || after == 1) adjacent++;
    }
    if (months.isEmpty) return 'First monthly statement for this account.';
    return adjacent == 0
        ? 'There is a gap in the statement dates. You can add the missing statements later.'
        : 'Balances agree with the adjacent statement${adjacent == 1 ? "" : "s"}.';
  }

  void applyStatement(ImportReview review, BankStatement input,
      {Set<int> keep = const {}}) {
    statementContinuity(review.account, input);
    apply(review, keep: keep, source: input.source);
    final batch = batches.last;
    if (input.accountKey != null) batch['statementAccount'] = input.accountKey;
    if (input.period case final period?) {
      batch.addAll({
        'periodStart': dateKey(period.start),
        'periodEnd': dateKey(period.end),
        'openingPence': period.opening,
        'closingPence': period.closing,
      });
    }
  }

  void apply(ImportReview review,
      {Set<int> keep = const {}, String source = 'Starling CSV'}) {
    if (!accounts.containsKey(review.account) ||
        review.repeat ||
        batches.any((b) =>
            b['account'] == review.account && b['hash'] == review.hash)) {
      throw const FormatException('This statement has already been imported.');
    }
    final entries = [
      ...review.additions,
      for (final i in keep) review.overlap[i]
    ];
    if (entries.isEmpty) {
      throw const FormatException('No new transactions selected.');
    }
    final batch = newId();
    final book = CategoryRuleBook(this);
    final settled = <Posting>[];
    for (final e in entries) {
      final p = Posting(review.account, source, e, batch: batch);
      book.apply(p);
      postings[p.id] = p;
      settled.add(p);
    }
    applyMobileRules(settled);
    batches.add({
      'id': batch,
      'account': review.account,
      'hash': review.hash,
      'source': source,
      'date': stamp(),
      'count': entries.length,
      'skipped': review.overlap.length - keep.length
    });
  }

  Json toJson() => {
        // v7 readers still see a debt even before they know about tax liabilities.
        'profiles': profiles.map((id, p) => MapEntry(
            id,
            p.type == AccountType.tax
                ? {...p.toJson(), 'type': 'loan', 'liabilityKind': 'tax'}
                : p.toJson())),
        'repayments': repayments.values.map((r) => r.toJson()).toList(),
        if (purchases.isNotEmpty)
          'purchases': purchases.values.map((s) => s.toJson()).toList(),
        if (mobileRules.isNotEmpty)
          'mobileRules': mobileRules.values.map((r) => r.toJson()).toList(),
        'version': billCommitments.isNotEmpty
            ? 13
            : moneyboxStatements.isNotEmpty
                ? 12
                : cautiousLearning ||
                        postings.values.any((p) => p.prediction != null)
                    ? 11
                    : goalProgrammes.isNotEmpty
                        ? 10
                        : mobileRules.isNotEmpty ||
                                repayments.values.any((r) => r.automatic)
                            ? 9
                            : purchases.isNotEmpty ||
                                    repayments.values
                                        .any((r) => r.parts.isNotEmpty)
                                ? 8
                                : profiles.isNotEmpty || repayments.isNotEmpty
                                    ? 7
                                    : beneficiaries.values
                                            .any((b) => b.additional.isNotEmpty)
                                        ? 6
                                        : customCategories.isNotEmpty ||
                                                merchantAliases.isNotEmpty ||
                                                beneficiaries.isNotEmpty ||
                                                learningPolicies.isNotEmpty ||
                                                skippedMatches.isNotEmpty ||
                                                lastLearningReview != null
                                            ? 5
                                            : categoryRules.isNotEmpty ||
                                                    ignoredRules.isNotEmpty ||
                                                    postings.values.any((p) =>
                                                        p.autoRule != null ||
                                                        p.kind == 'held')
                                                ? 4
                                                : 3,
        if (billCommitments.isNotEmpty) ...{
          'billCommitments':
              billCommitments.values.map((c) => c.toJson()).toList(),
          'commitmentConfirmations': commitmentConfirmations,
          'commitmentAlertAcknowledgements':
              commitmentAlertAcknowledgements.toList(),
        },
        'merchantAliases': merchantAliases,
        if (cautiousLearning) 'cautiousLearning': true,
        'customCategories': customCategories.toList(),
        'beneficiaries': beneficiaries.values.map((b) => b.toJson()).toList(),
        'learningPolicies':
            learningPolicies.values.map((p) => p.toJson()).toList(),
        'skippedMatches': skippedMatches.toList(),
        'lastLearningReview': lastLearningReview,
        'categoryRules': categoryRules.values.map((r) => r.toJson()).toList(),
        'ignoredRules': ignoredRules.toList(),
        if (moneyboxStatements.isNotEmpty)
          'moneyboxStatements': moneyboxStatements.map((id, items) =>
              MapEntry(id, items.map((s) => s.toJson()).toList())),
        'balances': balances.map((id, points) =>
            MapEntry(id, points.map((p) => p.toJson()).toList())),
        'valuations': valuations.map((id, item) => MapEntry(id, item.toJson())),
        'accounts': accounts,
        'postings': postings.values.map((p) => p.toJson()).toList(),
        'batches': batches,
        'rules': rules,
        'budgets': budgets,
        'goals': goals.map((k, v) => MapEntry(k, [v.target, v.saved])),
        if (goalProgrammes.isNotEmpty)
          'goalProgrammes': goalProgrammes
              .map((name, programme) => MapEntry(name, programme.toJson())),
        'links': links,
        'updated': updated
      };

  Workspace copy() => Workspace.read(jsonDecode(jsonEncode(toJson())) as Json);

  factory Workspace.read(Json data) {
    if (!const {2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13}
        .contains(data['version'])) {
      throw const FormatException('Unsupported workspace version.');
    }
    final w = Workspace();
    w.updated = data['updated'] as String;
    w.cautiousLearning = data['cautiousLearning'] == true;
    w.accounts.addAll((data['accounts'] as Json).cast<String, String>());
    if ((data['version'] as int) >= 5) {
      for (final name
          in (data['customCategories'] as List? ?? []).cast<String>()) {
        final parts = name.split(categorySeparator);
        if (parts.length > 2) throw const FormatException();
        // Preserve previously created custom mobile labels in older backups.
        if (mobileCategories.any((v) => normalise(v) == normalise(name))) {
          w.customCategories.add(name);
          continue;
        }
        w.createCategory(parts.last,
            parent: parts.length == 2 ? parts.first : null);
      }
      for (final account in (data['merchantAliases'] as Json? ?? {}).entries) {
        for (final entry in (account.value as Json).entries) {
          w.nameMerchant(account.key, entry.key, entry.value as String);
        }
      }
      for (final item in (data['beneficiaries'] as List).cast<Json>()) {
        final b = Beneficiary.read(item);
        if (w.beneficiaries.containsKey(b.id)) {
          throw const FormatException('Duplicate beneficiary.');
        }
        b.save(w);
      }
      for (final item in (data['learningPolicies'] as List).cast<Json>()) {
        final policy = LearningPolicy.read(item);
        policy.validate(w);
        if (w.learningPolicies.containsKey(policy.id)) {
          throw const FormatException('Duplicate policy.');
        }
        w.learningPolicies[policy.id] = policy;
      }
      w.skippedMatches.addAll((data['skippedMatches'] as List).cast<String>());
      w.lastLearningReview = data['lastLearningReview'] as String?;
      if (w.lastLearningReview != null) isoDay(w.lastLearningReview);
    }
    if ((data['version'] as int) >= 4) {
      for (final item in (data['categoryRules'] as List).cast<Json>()) {
        final rule = CategoryRule.read(item);
        rule.validate(w);
        if (w.categoryRules.containsKey(rule.key)) {
          throw const FormatException('Duplicate rule.');
        }
        w.categoryRules[rule.key] = rule;
      }
      w.ignoredRules.addAll((data['ignoredRules'] as List).cast<String>());
    }
    if (data['version'] != 2) {
      for (final e in (data['balances'] as Json).entries) {
        if (!w.accounts.containsKey(e.key)) {
          throw const FormatException('Unknown balance account.');
        }
        final history = (e.value as List<dynamic>)
            .cast<Json>()
            .map(BalancePoint.read)
            .toList()
          ..sort((a, b) => b.at.compareTo(a.at));
        w.balances[e.key] = history;
      }
      for (final e in (data['valuations'] as Json).entries) {
        w.valueItem(e.key, Valuation.read(e.value as Json));
      }
    }
    for (final row in (data['postings'] as List<dynamic>).cast<Json>()) {
      final p = Posting.read(row);
      if (!w.accounts.containsKey(p.account) ||
          w.postings.containsKey(p.id) ||
          !{'pending', 'reversed', 'settled'}.contains(p.status)) {
        throw const FormatException('Invalid account history.');
      }
      w.postings[p.id] = p;
    }
    w.batches.addAll((data['batches'] as List<dynamic>).cast<Json>());
    w.rules.addAll((data['rules'] as Json).cast<String, String>());
    w.budgets.addAll((data['budgets'] as Json).cast<String, int>());
    for (final g in (data['goals'] as Json).entries) {
      final pair = (g.value as List<dynamic>).cast<int>();
      w.goals[g.key] = (target: pair.first, saved: pair.last);
    }
    if (data['version'] == 10 ||
        (data['version'] as int) >= 11 && data.containsKey('goalProgrammes')) {
      final stored = data['goalProgrammes'];
      if (stored is! Json || stored.isEmpty) {
        throw const FormatException('Missing goal programme records.');
      }
      final ids = <String>{};
      for (final e in stored.entries) {
        if (!w.goals.containsKey(e.key) || e.value is! Json) {
          throw const FormatException('Goal programme has no savings goal.');
        }
        final programme = GoalProgramme.read(e.value as Json);
        if (!ids.add(programme.id)) {
          throw const FormatException('Duplicate programme identity.');
        }
        programme.plan(w.goals[e.key]!.target);
        w.goalProgrammes[e.key] = programme;
      }
    } else if (data.containsKey('goalProgrammes')) {
      throw const FormatException('Unsupported goal programme version.');
    }
    if (data.containsKey('moneyboxStatements')) {
      if ((data['version'] as int) < 12) {
        throw const FormatException(
            'Unsupported investment statement version.');
      }
      for (final e in (data['moneyboxStatements'] as Json).entries) {
        if (!w.accounts.containsKey(e.key)) {
          throw const FormatException('Unknown investment account.');
        }
        final list =
            (e.value as List).cast<Json>().map(MoneyboxStatement.new).toList();
        if (list.isEmpty || list.any((s) => s.key != list.first.key)) {
          throw const FormatException('Invalid investment history.');
        }
        w.moneyboxStatements[e.key] = list;
      }
    }
    w.links.addAll((data['links'] as Json).cast<String, Json>());
    if (data['version'] == 13) {
      for (final row in (data['billCommitments'] as List).cast<Json>()) {
        final c = BillCommitment.read(row);
        if (!w.accounts.containsKey(c.account) ||
            w.billCommitments.containsKey(c.id)) {
          throw const FormatException('Invalid commitment account or ID.');
        }
        w.billCommitments[c.id] = c;
      }
      w.commitmentConfirmations.addAll(
          (data['commitmentConfirmations'] as Json).cast<String, Json>());
      w.commitmentAlertAcknowledgements.addAll(
          (data['commitmentAlertAcknowledgements'] as List).cast<String>());
    } else if (data.containsKey('billCommitments')) {
      throw const FormatException('Unsupported commitment version.');
    }
    if (w.goalProgrammes.keys.any(w.isSplitGoal)) {
      throw const FormatException(
          'A Space allocation cannot also be a manual programme.');
    }
    if ((data['version'] as int) >= 7) {
      for (final e in (data['profiles'] as Json).entries) {
        w.profiles[e.key] = AccountProfile.read(e.value as Json);
      }
      for (final e in w.profiles.entries) {
        e.value.validate(w, e.key);
      }
      final used = <String>{};
      for (final item in (data['repayments'] as List).cast<Json>()) {
        final r = Repayment.read(item);
        if (r.automatic && (r.parts.isEmpty || (data['version'] as int) < 9)) {
          throw const FormatException('Invalid automatic split.');
        }
        final type = w.profile(r.account).type;
        if (r.parts.isNotEmpty) {
          if ((data['version'] as int) < 8 ||
              !w.accounts.containsKey(r.account) ||
              (w.profile(r.account).funding != null &&
                  w.profile(r.account).funding !=
                      w.postings[r.entry]?.account) ||
              r.interest != 0 ||
              r.fees != 0 ||
              r.estimated ||
              r.principal <= 0 ||
              item['principal'] is! int ||
              item['principal'] != r.principal) {
            throw const FormatException('Invalid itemised repayment.');
          }
          w.validateParts(r.parts, r.amount, r.principal);
        }
        if (!w.postings.containsKey(r.entry) ||
            (!type.debt && type != AccountType.receivable) ||
            !w.profile(w.postings[r.entry]!.account).type.cash ||
            r.amount <= 0 ||
            r.principal < 0 ||
            r.interest < 0 ||
            r.fees < 0 ||
            w.repayments.containsKey(r.entry) ||
            ((type == AccountType.card || type == AccountType.receivable) &&
                r.amount != r.principal) ||
            (r.credit != null &&
                (type != AccountType.card ||
                    w.postings[r.credit]?.account != r.account ||
                    !used.add(r.credit!)))) {
          throw const FormatException('Invalid repayment link.');
        }
        w.repayments[r.entry] = r;
      }
      if ((data['version'] as int) >= 9) {
        for (final j in (data['mobileRules'] as List? ?? []).cast<Json>()) {
          MobileRule.read(j).save(w);
        }
      }
      if ((data['version'] as int) >= 8) {
        for (final item in (data['purchases'] as List? ?? []).cast<Json>()) {
          final s = ExpenseSplit.read(item);
          final p = w.postings[s.entry];
          if (p == null ||
              w.allocated(s.entry) ||
              !w.profile(p.account).type.cash) {
            throw const FormatException('Invalid split payment.');
          }
          w.validateParts(s.parts, s.amount, 0);
          w.purchases[s.entry] = s;
        }
      }
    }
    return w;
  }
}
