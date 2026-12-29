import 'statement.dart';
import 'workspace.dart';

bool needsCategory(String value) => isPlaceholderCategory(value);

bool _reviewable(Posting p) =>
    p.active &&
    !p.original.transfer &&
    !p.original.refund &&
    p.kind == null &&
    p.override == null &&
    p.original.pence != 0;

typedef ReviewKey = ({String account, String name, bool credit, String single});

ReviewKey _key(Posting p) {
  final name = normalise(p.original.merchant);
  return (
    account: p.account,
    name: name,
    credit: p.original.pence > 0,
    single: const {'', 'unknown', 'none', 'n/a'}.contains(name) ? p.id : ''
  );
}

class CategoryGroup {
  CategoryGroup(this.key, this.entries, this.related, this.suggestions);
  final ReviewKey key;
  final List<StatementEntry> entries;
  final List<StatementEntry> related;
  final Map<int, String> suggestions;
  String get name => entries.first.merchant;
  late final total = entries.fold<int>(0, (v, e) => v + e.pence.abs());
  late final repeats = <int, int>{}
    ..addEntries(_amounts().entries.where((e) => e.value > 1));

  Map<int, int> _amounts() {
    final counts = <int, int>{};
    for (final e in entries) {
      counts.update(e.pence, (v) => v + 1, ifAbsent: () => 1);
    }
    return counts;
  }
}

List<CategoryGroup> categoryGroups(Workspace w, {String? account}) {
  final pending = <ReviewKey, List<StatementEntry>>{};
  final credits = <ReviewKey, List<StatementEntry>>{};
  final past = <(ReviewKey, int), Set<String>>{};
  for (final e in w.entries(account)) {
    final p = w.postings[e.id]!;
    final k = _key(p);
    if (w.allocated(p.id) || !_reviewable(p)) {
      if (p.override != null &&
          p.autoRule == null &&
          !e.transfer &&
          !e.held &&
          !e.refund &&
          !needsCategory(e.category)) {
        (past[(k, e.pence)] ??= <String>{}).add(e.category);
      }
      continue;
    }
    if (needsCategory(e.category)) {
      (pending[k] ??= []).add(e);
    } else if (k.credit &&
        k.single.isEmpty &&
        normalise(e.category) == 'income' &&
        !w.rules.containsKey(k.name)) {
      final debit =
          (account: k.account, name: k.name, credit: false, single: '');
      (credits[debit] ??= []).add(e);
    }
  }
  final result = <CategoryGroup>[];
  for (final g in pending.entries) {
    final labels = <int, String>{};
    for (final e in g.value) {
      final prior = past[(g.key, e.pence)];
      if (prior != null && prior.length == 1) labels[e.pence] = prior.single;
    }
    result.add(CategoryGroup(g.key, g.value, credits[g.key] ?? [], labels));
  }
  return result..sort((a, b) => b.total.compareTo(a.total));
}

/// Suggest a decision only if all matching evidence points to one ordinary label.
typedef ReviewHint = ({String category, String reason, bool strong});
ReviewHint? reviewHint(CategoryRuleBook book, CategoryGroup group) {
  final labels = <String>{};
  var months = 999, explicit = true, contextual = false;
  for (final entry in group.entries) {
    final p = book.workspace.postings[entry.id]!;
    final exact = CategoryRule.forPosting(p);
    final rule = book.rules[exact] ??
        book.rules[CategoryRule.forPosting(p, anyAmount: true)];
    if (rule != null) {
      if (!rule.enabled || rule.treatment != 'ordinary') return null;
      labels.add(rule.category);
      if (!book.workspace.categoryRules.containsKey(rule.key)) {
        explicit = false;
        final n = book.evidenceMonths(rule);
        if (n < months) months = n;
      }
    } else {
      final match = book.learning.matches(p).singleOrNull;
      if (match == null ||
          match.pattern.blocked ||
          !match.dayFits ||
          !match.amountFits ||
          match.pattern.policy.source.treatment != 'ordinary') {
        return null;
      }
      contextual = true;
      explicit = false;
      labels.add(match.pattern.policy.source.category);
      if (match.pattern.months < months) months = match.pattern.months;
    }
    if (labels.length > 1) return null;
  }
  if (labels.isEmpty) return null;
  return (
    category: labels.single,
    strong: explicit || months >= 3,
    reason: explicit
        ? 'Saved rule'
        : '${contextual ? "Amount and timing" : "Exact amount"} · $months ${months == 1 ? "month" : "months"} of evidence'
  );
}

enum ReviewTreatment { ordinary, transfer, refund, held }

/// Only the explicitly previewed IDs can change. Imported values stay intact.
Workspace applyCategoryReview(Workspace current, ReviewKey key, Set<String> ids,
    String category, ReviewTreatment treatment) {
  final label = category.trim();
  if (ids.isEmpty ||
      needsCategory(label) ||
      label.length > 160 ||
      (treatment == ReviewTreatment.refund && !key.credit)) {
    throw const FormatException(
        'Select transactions and enter a specific category.');
  }
  final group = categoryGroups(current, account: key.account)
      .where((g) => g.key == key)
      .firstOrNull;
  if (group == null || !group.entries.any((e) => ids.contains(e.id))) {
    throw const FormatException('Review the updated list before saving.');
  }
  final eligible = {
    for (final e in group.entries) e.id,
    if (treatment == ReviewTreatment.transfer)
      for (final e in group.related) e.id
  };
  if (!eligible.containsAll(ids)) {
    throw const FormatException('Selection changed. Please review again.');
  }
  final next = current.copy();
  for (final id in ids) {
    final p = next.postings[id]!;
    p.override = label;
    p.kind = treatment == ReviewTreatment.ordinary ? null : treatment.name;
  }
  return next;
}
