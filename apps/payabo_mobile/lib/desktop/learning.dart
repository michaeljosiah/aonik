part of 'workspace.dart';

class LearningPolicy {
  LearningPolicy(
      this.source, this.low, this.high, this.first, this.last, this.mode);
  final CategoryRule source;
  final int low, high, first, last;
  final String mode;
  late final scope = CategoryRule._key(
      source.account, source.merchant, source.credit, source.original, null);
  late final id = sha256
      .convert(utf8.encode(jsonEncode(
          [source.key, normalise(source.category), source.treatment])))
      .toString();

  LearningPolicy edit(int min, int max, int from, int to, String setting) =>
      LearningPolicy(source, min, max, from, to, setting);
  void validate(Workspace w) {
    source.validate(w);
    if (source.amount == null ||
        low < 1 ||
        low > source.amount! ||
        high < source.amount! ||
        high > 999999999999 ||
        first < 1 ||
        last > 31 ||
        first > last ||
        !{'review', 'automatic', 'paused'}.contains(mode)) {
      throw const FormatException(
          'Use a positive range containing the reference amount and days 1 to 31 in order.');
    }
  }

  Json toJson() => {
        'source': source.toJson(),
        'low': low,
        'high': high,
        'first': first,
        'last': last,
        'mode': mode
      };
  factory LearningPolicy.read(Json j) => LearningPolicy(
      CategoryRule.read(j['source'] as Json),
      j['low'] as int,
      j['high'] as int,
      j['first'] as int,
      j['last'] as int,
      j['mode'] as String);
}

class LearningPattern {
  LearningPattern(this.policy, this.history, this.conflict, this.saved);
  final LearningPolicy policy;
  final List<Posting> history;
  final bool conflict, saved;
  late final months = history.map((p) => p.original.month).toSet().length;
  bool get blocked => conflict || months < 3;
  Json get summary => {
        'patternId': policy.id,
        ...policy.toJson(),
        'saved': saved,
        'months': months,
        'examples': history.length,
        'typical': history.isEmpty
            ? null
            : history[history.length ~/ 2].original.pence.abs(),
        'blocked': blocked,
        'conflict': conflict,
      };
}

class LearningMatch {
  LearningMatch(this.pattern, this.amountFits, this.dayFits);
  final LearningPattern pattern;
  final bool amountFits, dayFits;
  bool ambiguous = false;
  int get score =>
      40 +
      (amountFits ? 30 : 0) +
      (dayFits ? 20 : 0) +
      (pattern.months >= 6 ? 10 : 0);
  bool get automatic =>
      pattern.policy.mode == 'automatic' &&
      !pattern.blocked &&
      !ambiguous &&
      amountFits &&
      dayFits &&
      score >= 90;
  String get reason => [
        'Same payee, account, direction and bank category',
        amountFits ? 'amount in range' : 'amount outside range',
        dayFits ? 'day in window' : 'day outside window',
        '${pattern.months} months of evidence',
        if (ambiguous) 'overlapping patterns',
        if (pattern.blocked) 'insufficient or conflicting evidence'
      ].join(' · ');
}

/// Build from confirmed corrections only. Clustering by a fixed smallest
/// amount prevents a chain of small differences merging two income streams.
class LearningBook {
  LearningBook(this.book) {
    final groups = <(String, String, String), List<Posting>>{};
    final byScope = <String, List<Posting>>{};
    for (final p in w.postings.values) {
      if (!p.active ||
          w.allocated(p.id) ||
          p.autoRule != null ||
          (p.override == null && p.kind == null) ||
          p.original.transfer ||
          p.original.refund ||
          p.original.pence == 0 ||
          !identifiablePayee(p.original.merchant)) {
        continue;
      }
      final scope = CategoryRule.forPosting(p, anyAmount: true);
      (byScope[scope] ??= []).add(p);
      final rule = book.rules[CategoryRule.forPosting(p)];
      if (rule == null ||
          !rule.enabled ||
          rule.treatment != (p.kind ?? 'ordinary') ||
          normalise(rule.category) != normalise(w.view(p).category)) {
        continue;
      }
      (groups[(scope, normalise(rule.category), rule.treatment)] ??= []).add(p);
    }
    for (final group in groups.entries) {
      final sorted = group.value
        ..sort(
            (a, b) => a.original.pence.abs().compareTo(b.original.pence.abs()));
      var start = 0;
      while (start < sorted.length) {
        var end = start + 1;
        final base = sorted[start].original.pence.abs();
        while (end < sorted.length &&
            sorted[end].original.pence.abs() * 100 <= base * 105) {
          end++;
        }
        final history = sorted.sublist(start, end);
        start = end;
        if (history.map((p) => p.original.month).toSet().length < 3) continue;
        final typical = history[history.length ~/ 2].original.pence.abs();
        final source =
            book.rules[CategoryRule.forPosting(history[history.length ~/ 2])]!;
        final days = history.map((p) => p.original.day.day).toList()..sort();
        final low = typical * 97 ~/ 100, high = (typical * 103 + 99) ~/ 100;
        final top = history.last.original.pence.abs();
        final suggested = LearningPolicy(
            source,
            low < base ? (low < 1 ? 1 : low) : base,
            high > top ? high : top,
            days.first <= 2 ? 1 : days.first - 2,
            days.last >= 29 ? 31 : days.last + 2,
            'review');
        final saved = w.learningPolicies.values
            .where((p) =>
                p.scope == group.key.$1 &&
                normalise(p.source.category) == group.key.$2 &&
                p.source.treatment == group.key.$3 &&
                p.source.amount! >= base &&
                p.source.amount! <= top)
            .toList();
        for (final policy in saved.isEmpty ? [suggested] : saved) {
          final conflict = byScope[policy.scope]!.any((p) {
            final amount = p.original.pence.abs();
            return amount >= policy.low &&
                amount <= policy.high &&
                (normalise(w.view(p).category) != group.key.$2 ||
                    (p.kind ?? 'ordinary') != group.key.$3);
          });
          _add(LearningPattern(policy, history, conflict, saved.isNotEmpty));
        }
      }
    }
    for (final policy in w.learningPolicies.values) {
      if (!patterns.containsKey(policy.id)) {
        _add(LearningPattern(policy, [], false, true));
      }
    }
  }
  final CategoryRuleBook book;
  Workspace get w => book.workspace;
  final patterns = <String, LearningPattern>{};
  final _scopes = <String, List<LearningPattern>>{};
  void _add(LearningPattern p) {
    patterns[p.policy.id] = p;
    (_scopes[p.policy.scope] ??= []).add(p);
  }

  List<LearningMatch> matches(Posting p) {
    final e = p.original;
    if (!p.active ||
        w.allocated(p.id) ||
        p.autoRule != null ||
        p.override != null ||
        p.kind != null ||
        e.transfer ||
        e.refund ||
        e.pence == 0 ||
        w.skippedMatches.contains(p.id) ||
        w.rules.containsKey(normalise(e.merchant)) ||
        _scopes.isEmpty) {
      return [];
    }
    final scope = CategoryRule.forPosting(p, anyAmount: true);
    if (!_scopes.containsKey(scope)) return [];
    final exact = CategoryRule.forPosting(p);
    if (book.rules.containsKey(exact) ||
        book.rules.containsKey(scope) ||
        book.conflicts.contains(exact) ||
        w.ignoredRules.contains(exact) ||
        w.ignoredRules.contains(scope)) {
      return [];
    }
    final results = <LearningMatch>[];
    for (final pattern in _scopes[scope]!) {
      final r = pattern.policy;
      if (r.mode == 'paused' || pattern.months < 3) continue;
      final n = e.pence.abs();
      final amount = n >= r.low && n <= r.high;
      final timing = e.day.day >= r.first && e.day.day <= r.last;
      final near = n * 10 >= r.low * 9 && n * 10 <= r.high * 11;
      if (amount || (timing && near)) {
        results.add(LearningMatch(pattern, amount, timing));
      }
    }
    if (results.length > 1) {
      for (final result in results) {
        result.ambiguous = true;
      }
    }
    return results..sort((a, b) => b.score.compareTo(a.score));
  }

  void apply(Posting p) {
    final hit = matches(p).firstOrNull;
    if (hit == null || !hit.automatic) return;
    final r = hit.pattern.policy;
    p.applyPrediction(r.source, 'context:${r.id}');
  }

  Iterable<(Posting, LearningMatch)> review(Set<String> accounts) sync* {
    for (final p in w.postings.values) {
      if (!accounts.contains(p.account)) continue;
      for (final m in matches(p)) {
        yield (p, m);
      }
    }
  }
}

/// Accuracy is a correction proxy. Older imports have no reliable baseline.
class LabelAccuracy {
  LabelAccuracy(Workspace w, Set<String> accounts, DateTime today) {
    final end = calendarDay(today);
    final start = end.subtract(const Duration(days: 89));
    for (final p in w.postings.values) {
      final e = p.original;
      if (!accounts.contains(p.account) ||
          !p.active ||
          w.allocated(p.id) ||
          e.day.isBefore(start) ||
          e.day.isAfter(end) ||
          e.pence == 0 ||
          e.transfer ||
          e.refund ||
          e.held) {
        continue;
      }
      eligible++;
      if (p.prediction == null) continue;
      applied++;
      if (normalise(w.view(p).category) != normalise(p.prediction!) ||
          (p.kind ?? 'ordinary') != p.predictedKind) {
        corrected++;
        corrections.update(e.merchant, (n) => n + 1, ifAbsent: () => 1);
      }
    }
  }
  int eligible = 0, applied = 0, corrected = 0;
  final corrections = <String, int>{};
  int? get retained =>
      applied == 0 ? null : ((applied - corrected) * 100 / applied).round();
}
