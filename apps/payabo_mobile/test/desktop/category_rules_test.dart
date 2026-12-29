import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/bank_feeds.dart';
import 'package:payabo_mobile/desktop/category_review.dart';
import 'package:payabo_mobile/desktop/desktop_app.dart';
import 'package:payabo_mobile/desktop/desktop_controller.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  late Workspace w;
  late String main, second;
  final date = DateTime.utc(2026, 1, 1);
  StatementEntry entry(int day,
          {String merchant = 'Oak Street',
          String original = 'PAYMENTS',
          int amount = -510,
          bool transfer = false,
          bool refund = false}) =>
      StatementEntry(
          date.add(Duration(days: day)), merchant, original, amount, transfer,
          refund: refund);
  void add(List<StatementEntry> rows, {String? account}) {
    w.apply(w.preview(account ?? main, rows));
  }

  void correct(
      {ReviewTreatment treatment = ReviewTreatment.ordinary,
      String label = 'Coffee'}) {
    final group = categoryGroups(w, account: main).single;
    w = applyCategoryReview(
        w, group.key, {group.entries.first.id}, label, treatment);
  }

  setUp(() {
    w = Workspace();
    main = w.addAccount('Current');
    second = w.addAccount('Separate');
    add([entry(0), entry(1)]);
  });

  test('Removing a variable rule does not resurrect learned amounts', () {
    correct();
    final broad = CategoryRule(
        main, 'Oak Street', false, 'PAYMENTS', null, 'Dining', 'ordinary');
    w = CategoryRuleBook(w).save(broad);
    expect(CategoryRuleBook(w).examples[broad.key], hasLength(1));
    w = CategoryRuleBook(w).remove(broad).copy();
    expect(CategoryRuleBook(w).rules, isEmpty);
    add([entry(5)]);
    expect(w.entries(main).first.category, 'PAYMENTS');
    final exact = CategoryRule(
        main, 'Oak Street', false, 'PAYMENTS', 510, 'Coffee', 'ordinary');
    w = CategoryRuleBook(w).save(exact);
    add([entry(6)]);
    expect(w.entries(main).first.category, 'Coffee');
  });

  test('Learned rules are future only, scoped and preserve imported facts', () {
    correct();
    final book = CategoryRuleBook(w);
    expect(book.rules.values.single.amount, 510);
    expect(categoryGroups(w).single.entries, hasLength(1));
    add([
      entry(2, merchant: ' OAK   street '),
      entry(3, amount: -511),
      entry(4, amount: 510),
      entry(5, merchant: 'Oak Street Two'),
      entry(6, original: 'Shopping'),
      entry(7, transfer: true)
    ]);
    add([entry(8)], account: second);
    final next = w.copy();
    expect(
        next.entries(null).where((e) => e.category == 'Coffee'), hasLength(2));
    final auto = next.postings.values.singleWhere((p) => p.autoRule != null);
    expect(auto.original.category, 'PAYMENTS');
    expect(next.view(auto).reason, contains('Automatic'));
    expect(CategoryRuleBook(next).examples.values.single, hasLength(1));
    expect(next.entries(second).single.category, 'PAYMENTS');
    expect(next.entries(main).first.transfer, isTrue);
  });

  test('Contradictory choices block automation until resolved', () {
    correct();
    correct(label: 'Savings', treatment: ReviewTreatment.transfer);
    final book = CategoryRuleBook(w);
    final rule = book.rules.values.single;
    expect(rule.enabled, isFalse);
    expect(book.conflicts, contains(rule.key));
    add([entry(2)]);
    expect(w.entries(main).first.transfer, isFalse);
    final resolve = CategoryRule(
        main, 'Oak Street', false, 'Payments', 510, 'Savings', 'transfer');
    w = CategoryRuleBook(w).save(resolve, replacing: rule);
    add([entry(3)]);
    expect(w.entries(main).first.transfer, isTrue);
    expect(w.entries(main)[1].category, 'PAYMENTS');
  });

  test(
      'Pause, resume and delete persist through backup without changing history',
      () async {
    correct(treatment: ReviewTreatment.transfer, label: 'Own');
    final book = CategoryRuleBook(w);
    final r = book.rules.values.single;
    w = book.save(r.switched(false), replacing: r);
    final backup = await PortableBackup.create(w);
    w = await PortableBackup.read(backup.bytes, backup.key);
    add([entry(2)]);
    expect(w.entries(main).first.transfer, isFalse);
    w = CategoryRuleBook(w).save(r, replacing: r);
    add([entry(3)]);
    expect(w.entries(main).first.transfer, isTrue);
    w = CategoryRuleBook(w).remove(r).copy();
    expect(CategoryRuleBook(w).rules, isEmpty);
    add([entry(4)]);
    expect(w.entries(main).first.transfer, isFalse);
    expect(w.entries(main)[1].transfer, isTrue);
  });

  test(
      'Explicit variable amounts, exact precedence, refund protection and manual labels',
      () {
    final broad = CategoryRule(
        main, 'Oak Street', false, 'payments', null, 'Variable', 'ordinary');
    final fixed = CategoryRule(
        main, 'Oak Street', false, 'payments', 510, 'Fixed', 'ordinary');
    w = CategoryRuleBook(w).save(broad);
    w = CategoryRuleBook(w).save(fixed);
    expect(() => CategoryRuleBook(w).save(fixed), throwsFormatException);
    expect(
        () => CategoryRuleBook(w).save(CategoryRule(
            main, 'Unknown', false, 'Payments', 200, 'Trips', 'ordinary')),
        throwsFormatException);
    expect(
        () => CategoryRuleBook(w).save(CategoryRule(
            main, 'Sample', false, 'Payments', 200, 'Repaid', 'refund')),
        throwsFormatException);
    add([
      entry(2),
      entry(3, amount: -150),
      entry(4, amount: 150, refund: true)
    ]);
    expect(w.entries(main).take(3).map((e) => e.category),
        ['PAYMENTS', 'Variable', 'Fixed']);
    w.addManual(main, entry(5, original: 'Travel'));
    expect(w.entries(main).first.category, 'Travel');
    w.addManual(main, entry(6));
    expect(w.entries(main).first.category, 'Fixed');
  });

  test(
      'Starling applies on settlement, handles changes and never reclassifies unchanged history',
      () {
    correct(treatment: ReviewTreatment.transfer, label: 'Own');
    void sync(String status, int amount, int offset) {
      final feed = BankFeed(
          'Starling Direct',
          'test',
          'Test',
          [FeedRow('ref', entry(4, amount: amount), status)],
          date.add(Duration(days: 5 + offset)));
      w = reviewFeed(w, main, feed, date.add(const Duration(days: 4))).next;
    }

    sync('pending', -510, 0);
    expect(w.postings.values.last.autoRule, isNull);
    sync('settled', -510, 1);
    expect(w.entries(main).first.transfer, isTrue);
    sync('settled', -510, 2);
    expect(w.postings, hasLength(3));
    sync('settled', -512, 3);
    expect(w.entries(main).first.transfer, isFalse);
    expect(w.entries(main).first.category, 'PAYMENTS');
    sync('reversed', -512, 4);
    expect(w.entries(main), hasLength(2));
  });

  testWidgets(
      'Rules page shows existing decisions, manages exact matches and creates a new rule',
      (tester) async {
    final directory = Directory.systemTemp.createTempSync('payabo-rules-');
    addTearDown(() => directory.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    correct();
    final db = Vault.openAt(directory);
    db.load();
    db.save(w);
    final c = DesktopController(db, null, () async => null);
    await tester.pumpWidget(PayaboDesktop(open: () => c));
    await tester.pumpAndSettle();
    Future<void> press(String label) async {
      final f = find.text(label).last;
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: label);
    }

    await press('Rules');
    expect(find.text('Learned rule'), findsOneWidget);
    await tester.tap(find.byTooltip('Pause rule'));
    await tester.pumpAndSettle();
    expect(CategoryRuleBook(c.data).rules.values.single.enabled, isFalse);
    await press('Edit rule');
    await tester.enterText(find.byType(TextFormField).last, 'Cafe');
    await press('PREVIEW');
    await press('SAVE RULE');
    expect(CategoryRuleBook(c.data).rules.values.single.category, 'Cafe');
    expect(c.data.entries(main).first.category, 'Coffee');
    await press('Delete rule');
    await press('DELETE RULE');
    expect(CategoryRuleBook(c.data).rules, isEmpty);
    await press('NEW RULE');
    await tester.enterText(find.byType(TextFormField).first, 'City Rail');
    await tester.enterText(find.byType(TextFormField).last, 'Transport');
    await press('PREVIEW');
    await press('SAVE RULE');
    final reader = Vault.openAt(directory, create: false);
    expect(CategoryRuleBook(reader.load()).rules.values.single.category,
        'Transport');
    reader.close();
    tester.view.physicalSize = const Size(720, 560);
    await tester.pumpAndSettle();
    await press('City Rail');
    expect(find.text('Saved rule'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, skip: !Platform.isWindows);
}
