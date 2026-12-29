import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/desktop_controller.dart';
import 'package:payabo_mobile/desktop/insight_center.dart';
import 'package:payabo_mobile/desktop/intelligence_view.dart';
import 'package:payabo_mobile/desktop/learning_view.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  for (final width in [1600, 1280, 520]) {
    testWidgets('Insight screens, evidence and settings at $width',
        (tester) async {
      final dir = Directory.systemTemp.createTempSync('payabo-insight-ui-');
      final db = Vault.openAt(dir);
      addTearDown(() {
        db.close();
        dir.deleteSync(recursive: true);
      });
      tester.view.physicalSize =
          Size(width.toDouble(), width == 1600 ? 1000 : 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = DesktopController(db, null, () async => null)..load();
      final w = c.data, a = w.addAccount('Personal');
      for (var i = 0; i < 2; i++) {
        w.addManual(
            a,
            StatementEntry(
                calendarDay(DateTime.now()), 'Coffee', 'Dining', -499, false));
      }
      c.commit(w);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: MediaQuery(
                  data: MediaQueryData(
                      size: Size(width.toDouble(), 800),
                      textScaler: TextScaler.linear(width == 520 ? 2 : 1),
                      platformBrightness:
                          width == 1280 ? Brightness.light : Brightness.dark),
                  child: InsightCenter(c,
                      analysis: () => [const Text('Explore')])))));
      await tester.pumpAndSettle();
      Future<void> press(String text) async {
        final item = find.text(text).first;
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: text);
      }

      await press('2 similar charges');
      expect(find.text('Calculated by Payabo'), findsOneWidget);
      await press('Mark reviewed');
      await press('← Back');
      await press('Health');
      expect(find.text('Recorded position'), findsOneWidget);
      await press('Reports');
      await press('Print preview');
      await press('Cancel');
      await press('History');
      expect(find.text('Saved calculations'), findsOneWidget);
      await press('Commentary');
      expect(find.text('AI commentary'), findsOneWidget);
      await press('Settings');
      expect(find.text('Allow agent drafts'), findsOneWidget);
      await press('Save settings');
      expect(db.insights.settings['drafts'], isFalse);
      await press('Ask Payabo');
      expect(find.text('Dining · £9.98'), findsOneWidget);
      await press('Dining · £9.98');
      expect(find.text('Coffee'), findsNWidgets(2));
    });
  }
  testWidgets(
      'Learning preference and investment scenario use the same local workspace',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('m516-views-');
    final db = Vault.openAt(dir);
    addTearDown(() {
      db.close();
      dir.deleteSync(recursive: true);
    });
    final c = DesktopController(db, null, () async => null)..load();
    final account = c.data.addAccount('Fund');
    c.data.configure(account, const AccountProfile(AccountType.investment));
    c.data.recordValue(account, calendarDay(DateTime.now()), 100000);
    c.commit(c.data);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: LearningView(c))));
    await tester.tap(find.text('Require stronger evidence for learned labels'));
    await tester.pumpAndSettle();
    expect(db.load().cautiousLearning, isTrue);
    c.tab = 10;
    await tester
        .pumpWidget(MaterialApp(home: Scaffold(body: IntelligenceView(c))));
    await tester.pumpAndSettle();
    final button = find.text('Compare contributions and growth');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '100');
    await tester.tap(find.text('COMPARE'));
    await tester.pumpAndSettle();
    expect(find.text('£7,000.00'), findsNWidgets(2));
    expect(db.load().balances[account]!.single.cleared, 100000);
    await tester.pumpWidget(const SizedBox());
  });
  test('Encrypted backup recovers history without restoring access', () async {
    final dir = Directory.systemTemp.createTempSync('insight-backup-');
    final db = Vault.openAt(dir);
    addTearDown(() {
      db.close();
      dir.deleteSync(recursive: true);
    });
    final w = db.load()..addAccount('Cash');
    db.save(w);
    final book = db.insights;
    final id = book.snapshots.first['id'];
    book.shares.add({'id': 'secret'});
    book.settings.addAll({'agent': 'agent', 'drafts': true, 'details': true});
    final copy = await PortableBackup.create(w, insights: book);
    InsightBook? restored;
    final restoredWorkspace = await PortableBackup.read(copy.bytes, copy.key,
        onInsights: (b) => restored = b);
    db.save(restoredWorkspace, revokeAll: true, restoreInsights: restored);
    expect(db.insights.snapshots.first['id'], id);
    expect(db.insights.shares, isEmpty);
    expect(db.insights.settings, isNot(contains('agent')));
    expect(db.insights.settings, isNot(contains('details')));
  });
}
