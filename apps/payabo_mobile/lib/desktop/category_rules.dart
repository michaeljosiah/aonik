part of 'workspace.dart';

bool isPlaceholderCategory(String value) => const {
      '',
      'payments',
      'payment',
      'none',
      'unknown',
      'uncategorised',
      'uncategorized',
      'unclassified',
      'unassigned',
      'no category'
    }.contains(normalise(value));

bool identifiablePayee(String value) => !const {
      '',
      'unknown',
      'none',
      'n/a',
      'unknown payee',
      'unidentified'
    }.contains(normalise(value));

/// A null amount is possible only when the user explicitly saves a variable rule.
class CategoryRule {
  CategoryRule(this.account, this.merchant, this.credit, this.original,
      this.amount, this.category, this.treatment,
      {this.enabled = true});
  final String account, merchant, original, category, treatment;
  final int? amount;
  final bool credit, enabled;

  static String _key(String account, String name, bool credit, String original,
          int? amount) =>
      sha256
          .convert(utf8.encode(jsonEncode(
              [account, normalise(name), credit, normalise(original), amount])))
          .toString();
  late final key = _key(account, merchant, credit, original, amount);

  static bool sameInputs(StatementEntry a, StatementEntry b) =>
      a.pence == b.pence &&
      normalise(a.merchant) == normalise(b.merchant) &&
      normalise(a.category) == normalise(b.category) &&
      a.transfer == b.transfer &&
      a.refund == b.refund;

  static String forPosting(Posting p, {bool anyAmount = false}) {
    final e = p.original;
    return _key(p.account, e.merchant, e.pence > 0, e.category,
        anyAmount ? null : e.pence.abs());
  }

  CategoryRule switched(bool on) => CategoryRule(
      account, merchant, credit, original, amount, category, treatment,
      enabled: on);
  void validate(Workspace w) {
    if (!w.accounts.containsKey(account) ||
        !identifiablePayee(merchant) ||
        isPlaceholderCategory(category) ||
        category.length > 160 ||
        (amount != null && amount! <= 0) ||
        !{'ordinary', 'transfer', 'refund', 'held'}.contains(treatment) ||
        (!credit && treatment == 'refund')) {
      throw const FormatException(
          'Check the account, payee, category and treatment.');
    }
  }

  Json toJson() => {
        'account': account,
        'merchant': merchant,
        'credit': credit,
        'original': original,
        'amount': amount,
        'category': category,
        'treatment': treatment,
        'enabled': enabled
      };
  factory CategoryRule.read(Json j) => CategoryRule(
      j['account'] as String,
      j['merchant'] as String,
      j['credit'] as bool,
      j['original'] as String,
      j['amount'] as int?,
      j['category'] as String,
      j['treatment'] as String,
      enabled: j['enabled'] as bool);
}

/// Build once per import. Never treat the engine's own output as new evidence.
class CategoryRuleBook {
  CategoryRuleBook(this.workspace) {
    final learned = <String, CategoryRule>{};
    for (final p in workspace.postings.values) {
      if (!p.active || workspace.allocated(p.id)) continue;
      final e = p.original;
      if (p.autoRule != null) {
        (applied[p.autoRule!] ??= []).add(p);
        continue;
      }
      if (e.transfer ||
          e.refund ||
          e.pence == 0 ||
          !identifiablePayee(e.merchant) ||
          (p.kind == null && p.override == null)) {
        continue;
      }
      final treatment = p.kind ?? 'ordinary';
      var label = (p.override ?? e.category).trim();
      if (isPlaceholderCategory(label)) {
        if (treatment == 'transfer') label = 'Own account transfer';
        if (treatment == 'refund') label = 'Refund';
        if (treatment == 'held') label = 'Held for others';
      }
      final r = CategoryRule(p.account, e.merchant, e.pence > 0, e.category,
          e.pence.abs(), label, treatment);
      final prior = learned[r.key];
      (examples[r.key] ??= []).add(p);
      if (isPlaceholderCategory(label) ||
          label.length > 160 ||
          (prior != null &&
              (prior.treatment != treatment ||
                  normalise(prior.category) != normalise(label)))) {
        conflicts.add(r.key);
      }
      learned[r.key] = r;
    }
    for (final r in learned.values) {
      if (workspace.categoryRules.containsKey(r.key)) continue;
      final broad =
          CategoryRule._key(r.account, r.merchant, r.credit, r.original, null);
      if (workspace.categoryRules.containsKey(broad)) {
        (examples[broad] ??= []).addAll(examples[r.key]!);
        continue;
      }
      if (workspace.ignoredRules.contains(r.key) ||
          workspace.ignoredRules.contains(broad)) {
        continue;
      }
      if (isPlaceholderCategory(r.category) || r.category.length > 160) {
        continue;
      }
      rules[r.key] = conflicts.contains(r.key) ? r.switched(false) : r;
    }
    rules.addAll(workspace.categoryRules);
  }
  final Workspace workspace;
  late final learning = LearningBook(this);
  final rules = <String, CategoryRule>{};
  final examples = <String, List<Posting>>{};
  final applied = <String, List<Posting>>{};
  final conflicts = <String>{};

  int evidenceMonths(CategoryRule rule) => (examples[rule.key] ?? <Posting>[])
      .map((p) => dateKey(p.original.day).substring(0, 7))
      .toSet()
      .length;

  void apply(Posting p) {
    if (rules.isEmpty && workspace.learningPolicies.isEmpty) return;
    final e = p.original;
    if (!p.active ||
        workspace.allocated(p.id) ||
        p.override != null ||
        p.kind != null ||
        p.autoRule != null ||
        e.pence == 0 ||
        e.transfer ||
        e.refund ||
        !identifiablePayee(e.merchant)) {
      return;
    }
    final exact = CategoryRule.forPosting(p);
    final rule =
        rules[exact] ?? rules[CategoryRule.forPosting(p, anyAmount: true)];
    if (rule == null) {
      if (workspace.learningPolicies.isNotEmpty) learning.apply(p);
      return;
    }
    if (!rule.enabled) return;
    if (workspace.cautiousLearning &&
        !workspace.categoryRules.containsKey(rule.key) &&
        evidenceMonths(rule) < 3) {
      return;
    }
    p.applyPrediction(rule, rule.key);
  }

  Workspace save(CategoryRule rule,
      {CategoryRule? replacing, Workspace? into}) {
    rule.validate(workspace);
    if (rule.key != replacing?.key && rules.containsKey(rule.key)) {
      throw const FormatException(
          'This match already exists. Edit its rule instead.');
    }
    final next = into ?? workspace.copy();
    if (replacing != null && replacing.key != rule.key) {
      next.categoryRules.remove(replacing.key);
      next.ignoredRules.add(replacing.key);
    }
    next.ignoredRules.remove(rule.key);
    next.categoryRules[rule.key] = rule;
    return next;
  }

  Workspace remove(CategoryRule rule, {Workspace? into}) {
    final next = into ?? workspace.copy();
    next.categoryRules.remove(rule.key);
    next.ignoredRules.add(rule.key);
    return next;
  }
}
