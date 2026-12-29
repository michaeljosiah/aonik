import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/bank_feeds.dart';
import 'package:payabo_mobile/desktop/category_review.dart';
import 'package:payabo_mobile/desktop/forecast.dart';
import 'package:payabo_mobile/desktop/insights.dart';
import 'package:payabo_mobile/desktop/position.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  late Workspace w;
  late String account, other;
  final today = DateTime.utc(2026, 9, 30);
  Posting row(int month, int day, int amount,
      {String? who, String? label, String? source, String? name}) {
    final p = Posting(
        who ?? account,
        'Synthetic',
        StatementEntry(DateTime.utc(2026, month, day), name ?? 'Letting',
            source ?? 'Income', amount, false));
    w.postings[p.id] = p;
    if (label != null) {
      p.override = label;
      p.kind = 'held';
    }
    return p;
  }

  LearningBook learning() => CategoryRuleBook(w).learning;
  LearningPolicy train({int months = 6}) {
    for (var i = 1; i <= months; i++) {
      row(i, 15, 250000, label: 'Rent');
    }
    final r = learning().patterns.values.single.policy;
    final saved = r.edit(245000, 255000, 12, 18, 'automatic');
    w.learningPolicies[saved.id] = saved;
    return saved;
  }

  setUp(() {
    w = Workspace();
    account = w.addAccount('Primary');
    other = w.addAccount('Private');
  });
  test('Cautious labels, evidence and correction counts survive a round trip',
      () {
    w.cautiousLearning = true;
    Posting example(int month) =>
        row(month, 4, -800, source: 'Payments')..override = 'Dining';
    example(4);
    final candidate = row(9, 10, -800, source: 'Payments');
    CategoryRuleBook(w).apply(candidate);
    expect(candidate.override, isNull);
    final g = categoryGroups(w).single;
    expect(reviewHint(CategoryRuleBook(w), g)!.strong, isFalse);
    example(5);
    example(6);
    final book = CategoryRuleBook(w);
    expect(reviewHint(book, g)!.strong, isTrue);
    book.apply(candidate);
    expect(candidate.override, 'Dining');
    final copy = w.copy();
    expect(copy.cautiousLearning, isTrue);
    expect(LabelAccuracy(copy, {account}, today).retained, 100);
    expect(LabelAccuracy(copy, {other}, today).retained, isNull);
    copy.postings[candidate.id]!
      ..override = 'Lunch'
      ..autoRule = null;
    final accuracy = LabelAccuracy(copy.copy(), {account}, today);
    expect(accuracy.retained, 0);
    expect(accuracy.corrections, {'Letting': 1});
    expect(
        LabelAccuracy(copy, {account}, today.add(const Duration(days: 90)))
            .applied,
        0);
  });
  test('Conflicting labels never suggest a group decision', () {
    for (final s in ['First', 'Second']) {
      row(4, 2, -900, source: 'Payments').override = s;
    }
    row(9, 7, -900, source: 'Payments');
    expect(reviewHint(CategoryRuleBook(w), categoryGroups(w).single), isNull);
  });
  test(
      'Timing and amount are inclusive, review near misses, ignore other streams and preserve manual choices',
      () {
    train();
    final engine = CategoryRuleBook(w);
    final near = row(7, 11, 254000);
    final changed = row(7, 14, 256000);
    final hit = row(7, 18, 255000);
    final low = row(7, 12, 245000);
    final off = [
      near,
      changed,
      row(7, 15, 85000),
      row(7, 15, 251000, who: other),
      row(7, 15, -251000),
      row(7, 15, 251000, source: 'Other'),
      row(7, 15, 251000, name: 'Unknown')
    ];
    expect(engine.learning.matches(near).single.score, 80);
    expect(engine.learning.matches(changed).single.score, 70);
    expect(engine.learning.matches(hit).single.score, 100);
    for (final p in [...off, hit, low]) {
      engine.apply(p);
    }
    expect(off.every((p) => p.autoRule == null), isTrue);
    expect(hit.kind, 'held');
    expect(low.autoRule, startsWith('context:'));
    expect(learning().patterns.values.single.months, 6);
    final manual = row(7, 15, 251000, label: 'Other');
    engine.apply(manual);
    expect(manual.override, 'Other');
    expect(learning().patterns.values.single.blocked, isTrue);
    final later = row(8, 14, 251500);
    CategoryRuleBook(w).apply(later);
    expect(later.kind, isNull);
  });
  test('Automatic requires approval, exact decisions, pause and deletion win',
      () {
    final r = train(months: 3);
    w.learningPolicies.clear();
    final candidate = row(4, 14, 251000);
    expect(learning().matches(candidate).single.score, 90);
    CategoryRuleBook(w).apply(candidate);
    expect(candidate.kind, isNull);
    w.learningPolicies[r.id] = r;
    w.skippedMatches.add(candidate.id);
    CategoryRuleBook(w).apply(candidate);
    expect(candidate.kind, isNull);
    final exact = CategoryRule(
        account, 'Letting', true, 'Income', 251000, 'Fixed', 'ordinary',
        enabled: false);
    w.categoryRules[exact.key] = exact;
    final p = row(5, 15, 251000);
    CategoryRuleBook(w).apply(p);
    expect(p.override, isNull);
    w.categoryRules[exact.key] = exact.switched(true);
    CategoryRuleBook(w).apply(p);
    expect(p.override, 'Fixed');
    w = CategoryRuleBook(w).remove(exact);
    final deleted = row(6, 15, 251000);
    CategoryRuleBook(w).apply(deleted);
    expect(deleted.override, isNull);
    w.learningPolicies[r.id] = r.edit(r.low, r.high, 1, 31, 'paused');
    expect(learning().matches(row(7, 15, 252000)), isEmpty);
  });
  test('Distinct months required and overlapping patterns cannot auto-apply',
      () {
    for (var i = 1; i < 5; i++) {
      row(1, i, 250000, label: 'Rent');
    }
    expect(learning().patterns, isEmpty);
    train();
    for (var i = 1; i <= 6; i++) {
      row(i, 15, 275000, label: 'Rent');
    }
    final r = learning().patterns.values.singleWhere((p) => !p.saved).policy;
    w.learningPolicies[r.id] = r.edit(251000, 280000, 10, 20, 'automatic');
    final p = row(7, 15, 253000);
    final matches = learning().matches(p);
    expect(matches, hasLength(2));
    expect(matches.every((m) => m.ambiguous && !m.automatic), isTrue);
    CategoryRuleBook(w).apply(p);
    expect(p.kind, isNull);
  });
  test(
      'Settlement, changed booking day, replay and reversal respect contextual decisions',
      () {
    train();
    void sync(int day, String status) {
      final e = StatementEntry(
          DateTime.utc(2026, 7, day), 'Letting', 'Income', 253000, false);
      w = reviewFeed(
              w,
              account,
              BankFeed('Starling Direct', 'demo', 'Test',
                  [FeedRow('same', e, status)], today),
              DateTime.utc(2026, 7))
          .next;
    }

    sync(15, 'pending');
    expect(w.postings.values.last.kind, isNull);
    sync(15, 'settled');
    expect(w.postings.values.last.kind, 'held');
    sync(15, 'settled');
    expect(w.postings, hasLength(7));
    sync(20, 'settled');
    expect(w.postings.values.last.autoRule, isNull);
    sync(20, 'reversed');
    expect(w.entries(account), hasLength(6));
  });
  test(
      'Recorded movement, costs, nearby receipts, separate accounts and dated reserve reconcile',
      () async {
    final b = Beneficiary(
        'one', account, 'A', ['Rent', 'Paid', 'Indirect', 'Repair'],
        expenses: ['Repair']);
    b.save(w);
    row(1, 1, 251000, label: 'Rent');
    row(1, 2, 85000);
    row(1, 3, -95000, label: 'Paid');
    row(2, 1, 252000, label: 'Rent');
    row(2, 1, -95000, label: 'Indirect');
    row(2, 2, -7500, label: 'Repair');
    row(2, 3, 10000, label: 'Rent', who: other);
    row(2, 3, 55000, label: 'Rent').status = 'reversed';
    row(2, 4, -20000, label: 'Rent').status = 'pending';
    final first = BeneficiaryStatement(w, b, today);
    expect(first.summary['outstanding'], isNull);
    expect(first.balance, 305500);
    expect(first.rows, hasLength(5));
    expect(first.rows.last['daysAfterReceipt'], 1);
    expect(first.rows.last['role'], 'expense');
    expect(() => Beneficiary('two', account, 'Another', [' rent ']).save(w),
        throwsFormatException);
    expect(
        () => Beneficiary('two', account, 'Another', ['Out'], reserve: true)
            .save(w),
        throwsFormatException);
    final reconciled = Beneficiary(b.id, account, b.name, b.labels,
        expenses: b.expenses,
        start: DateTime.utc(2026),
        opening: 10000,
        reserve: true);
    reconciled.save(w);
    row(4, 12, -16000, label: 'Another');
    final negative = Beneficiary('two', account, 'Another', ['Another'],
        start: DateTime.utc(2026), reserve: true);
    negative.save(w);
    final s = BeneficiaryStatement(w, negative, today);
    expect(s.balance, -16000);
    expect(s.reserved, 0);
    expect(s.rows.single.containsKey('nearbyReceiptId'), isFalse);
    w.observe(account, BalancePoint(today, 500000, 450000, 'Test'));
    final backup = await PortableBackup.create(w);
    final restored = await PortableBackup.read(backup.bytes, backup.key);
    final data = Insights(restored, {account}, today);
    final position = Position(data);
    expect(position.heldReserve, 315500);
    expect(position.opening, 450000);
    expect(position.report(includeItems: true)['netWorth'], 184500);
    expect(Forecast(data, days: 5, dailyOverride: 0).opening, 134500);
    expect(
        Forecast(data, days: 5, dailyOverride: 0, openingOverride: 150000)
            .opening,
        150000);
    expect(Position(Insights(w, {other}, today)).opening, isNull);
    expect(
        BeneficiaryStatement(w, reconciled, DateTime.utc(2026, 1, 31)).balance,
        166000);
    final later = Beneficiary('one', account, 'A', b.labels,
        expenses: b.expenses, start: DateTime.utc(2026, 2), opening: 200);
    expect(BeneficiaryStatement(w, later, today).balance, 149700);
  });
  test('Version 5 restores evidence policies, skips, and legacy v4 still loads',
      () {
    final r = train();
    w.skippedMatches.add(w.postings.keys.first);
    final json = w.toJson();
    expect(json['version'], 5);
    expect(Workspace.read(json).learningPolicies[r.id]!.high, 255000);
    expect(Workspace.read({...json, 'version': 4}).learningPolicies, isEmpty);
    final invalid = r.edit(1, 100, 2, 1, 'automatic');
    expect(
        () => Workspace.read({
              ...json,
              'learningPolicies': [invalid.toJson()]
            }),
        throwsFormatException);
  });
}
