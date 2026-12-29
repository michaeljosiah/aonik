import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/category_review.dart';
import 'package:payabo_mobile/desktop/desktop_app.dart';
import 'package:payabo_mobile/desktop/desktop_controller.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  late Workspace w;
  late String account;
  Posting add(int amount,
      {String label = 'Fixture',
      String category = 'PAYMENTS',
      String? owner,
      bool transfer = false,
      bool refund = false}) {
    final e = StatementEntry(DateTime.utc(2026, 1, 1 + w.postings.length),
        label, category, amount, transfer,
        refund: refund);
    final p = Posting(owner ?? account, 'Test', e);
    w.postings[p.id] = p;
    return p;
  }

  setUp(() {
    w = Workspace();
    account = w.addAccount('Main');
  });
  test(
      'Groups only unresolved posted rows, by account, exact name and direction',
      () {
    final other = w.addAccount('Second');
    final first = add(-500);
    final second = add(-500, label: ' fixture  ', category: 'None');
    add(-300, category: 'Uncategorised');
    add(-500, owner: other);
    add(500);
    add(-500).status = 'pending';
    add(-500).status = 'reversed';
    add(-500).excluded = true;
    add(-500).override = 'Keep this';
    add(-500).kind = 'ordinary';
    add(-500, transfer: true);
    add(500, refund: true);
    add(-500, category: 'Groceries');
    add(-500, label: 'Unknown');
    add(-500, label: 'Unknown');
    add(-500, label: 'Rule');
    w.rules['rule'] = 'Rent';
    final groups = categoryGroups(w);
    expect(groups, hasLength(5));
    final g = groups.first;
    expect(g.entries, hasLength(3));
    expect(g.repeats, {-500: 2});
    expect(g.suggestions, {-500: 'Keep this'});
    expect(categoryGroups(w, account: other).single.entries, hasLength(1));
    final next = applyCategoryReview(w, g.key, {first.id, second.id},
        '  Travel  ', ReviewTreatment.ordinary);
    expect(next.postings.values.where((p) => p.override == 'Travel'),
        hasLength(2));
    expect(next.postings[first.id]!.original.category, 'PAYMENTS');
    expect(first.override, isNull);
    expect(categoryGroups(next).expand((g) => g.entries), hasLength(5));
    expect(
        categoryGroups(next)
            .where((g) => g.key == groups.first.key)
            .single
            .suggestions,
        isEmpty);
  });
  test(
      'Only explicitly selected related credits can be reclassified as transfers',
      () {
    final first = add(-300);
    final credit = add(300, category: 'INCOME');
    final unselected = add(1200, category: 'INCOME');
    final wrong = add(200, label: 'Different', category: 'INCOME');
    final g = categoryGroups(w).single;
    expect(g.related, hasLength(2));
    for (final extra in [credit, wrong]) {
      expect(
          () => applyCategoryReview(w, g.key, {first.id, extra.id}, 'Travel',
              ReviewTreatment.ordinary),
          throwsFormatException);
    }
    expect(
        () => applyCategoryReview(
            w, g.key, {first.id, wrong.id}, 'Own', ReviewTreatment.transfer),
        throwsFormatException);
    expect(
        () => applyCategoryReview(
            w, g.key, {first.id}, 'Payments', ReviewTreatment.ordinary),
        throwsFormatException);
    expect(
        () => applyCategoryReview(
            w, g.key, {first.id}, 'Refund', ReviewTreatment.refund),
        throwsFormatException);
    final next = applyCategoryReview(
        w, g.key, {first.id, credit.id}, 'Own', ReviewTreatment.transfer);
    expect(Spending(next.entries(null)).transfers, 2);
    expect(Spending(next.entries(null)).incoming, 1400);
    expect(next.postings[unselected.id]!.kind, isNull);
    expect(categoryGroups(next), isEmpty);
    expect(
        () => applyCategoryReview(
            next, g.key, {first.id}, 'Overwrite', ReviewTreatment.ordinary),
        throwsFormatException);
  });
  testWidgets(
      'Review, cancel, apply repeated amount, reopen, undo and add a manual item',
      (tester) async {
    final directory = Directory.systemTemp.createTempSync('payabo-categories-');
    addTearDown(() => directory.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    add(-500);
    add(-500);
    add(-800);
    add(500, category: 'Income');
    final db = Vault.openAt(directory);
    db.load();
    db.save(w);
    final c = DesktopController(db, null, () async => null);
    await tester.pumpWidget(PayaboDesktop(open: () => c));
    await tester.pumpAndSettle();
    Future<void> press(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: label);
    }

    await press('Categorise');
    expect(find.text('Needs categorising · 3'), findsOneWidget);
    await press('Fixture');
    await press('£5.00 × 2');
    await tester.enterText(find.byType(TextField).last, 'Work');
    await tester.pumpAndSettle();
    await press('REVIEW CHANGES');
    await press('Cancel');
    expect(c.data.postings.values.every((p) => p.override == null), isTrue);
    await press('REVIEW CHANGES');
    await press('APPLY CHANGES');
    expect(find.text('Needs categorising · 1'), findsOneWidget);
    final reader = Vault.openAt(directory, create: false);
    expect(reader.load().entries(null).where((e) => e.category == 'Work'),
        hasLength(2));
    reader.close();
    await press('Undo last update');
    expect(find.text('Needs categorising · 3'), findsOneWidget);
    await press('Fixture');
    await press('Own account transfer');
    await press('All 3');
    await press('Income');
    await press('REVIEW CHANGES');
    await press('APPLY CHANGES');
    expect(Spending(c.data.entries(null)).transfers, 4);
    expect(find.textContaining('All caught up'), findsOneWidget);
    await tester.tap(find.byTooltip('Add transaction'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(1), 'Manual purchase');
    await tester.enterText(find.byType(TextFormField).at(3), '9.99');
    await press('SAVE');
    await press('Needs categorising');
    expect(find.text('Needs categorising · 1'), findsOneWidget);
    tester.view.physicalSize = const Size(720, 560);
    await tester.pumpAndSettle();
    await press('Manual purchase');
    await press('Cancel');
    await tester.pumpWidget(const SizedBox());
  }, skip: !Platform.isWindows);
}
