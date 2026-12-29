import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/desktop_app.dart';
import 'package:payabo_mobile/desktop/desktop_controller.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader('PayaboOpenSans')
          ..addFont(rootBundle.load('assets/fonts/OpenSans.ttf')))
        .load();
  });
  final sample = StatementCsv.parse(
      File('docs/desktop/starling-example.csv').readAsStringSync());
  testWidgets(
      'Import, filter, correct, search, plan, restore saved state and remove offline',
      (tester) async {
    final directory = Directory.systemTemp.createTempSync('payabo-ui-');
    addTearDown(() => directory.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late DesktopController controller;
    Future<void> launch() async {
      await tester.pumpWidget(PayaboDesktop(
          open: () => controller = DesktopController(
              Vault.openAt(directory), null, () async => sample)));
      await tester.pumpAndSettle();
    }

    Future<void> press(String label) async {
      expect(find.text(label), findsWidgets, reason: label);
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await launch();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, isNot(isA<FocusScopeNode>()));
    await press('IMPORT STATEMENT');
    await press('CONTINUE');
    expect(controller.data.postings, isEmpty);
    await press('IMPORT TRANSACTIONS');
    expect(controller.data.postings, hasLength(13));
    expect(find.text('£2,570.05'), findsOneWidget);
    await press('All months');
    await press('December 2026');
    expect(find.text('£1,171.53'), findsOneWidget);
    await press('View all');
    await tester.tap(find.byTooltip('Filter transactions'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '40');
    await press('SAVE');
    expect(find.text('The Orchard'), findsNothing);
    await tester.tap(find.text('Reset filters'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'orchard');
    await tester.pumpAndSettle();
    expect(find.text('Corner Market'), findsNothing);
    await press('The Orchard');
    await tester.enterText(find.byType(TextFormField).first, 'Dining');
    await press('SAVE');
    expect(controller.data.entries(null).any((e) => e.category == 'Dining'),
        isTrue);
    await press('IMPORT STATEMENT');
    expect(find.text('This statement is already in this account.'),
        findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await press('Planning');
    await press('Add budget');
    await tester.enterText(find.byType(TextFormField).first, 'Dining');
    await tester.enterText(find.byType(TextFormField).last, '100');
    await press('SAVE');
    expect(find.textContaining('£67.05 remaining'), findsOneWidget);
    await press('Add goal');
    await tester.enterText(find.byType(TextFormField).first, 'Travel');
    await tester.enterText(find.byType(TextFormField).at(1), '600');
    await press('SAVE');
    await press('Agent access');
    expect(find.text('PAIR AGENT'), findsOneWidget);
    await press('PAIR AGENT');
    await tester.enterText(find.byType(TextFormField).first, 'Test reader');
    await press('GRANT READ ACCESS');
    await press('Done');
    expect(controller.vault.grants.single['details'], false);
    await press('Net worth');
    await press('Record balance');
    await tester.enterText(find.byType(TextFormField).at(1), '700');
    await tester.enterText(find.byType(TextFormField).at(2), '690');
    await press('SAVE');
    await tester.ensureVisible(find.text('Add asset'));
    await press('Add asset');
    await tester.enterText(find.byType(TextFormField).first, 'Bicycle');
    await tester.enterText(find.byType(TextFormField).at(1), '80');
    await press('SAVE');
    expect(controller.data.valuations.values.single.amount, 8000);
    await press('Forecast');
    await press('Model a scenario');
    await tester.enterText(find.byType(TextFormField).at(2), '1');
    await tester.enterText(find.byType(TextFormField).at(3), '200');
    await tester.enterText(find.byType(TextFormField).at(4), '300');
    await press('CALCULATE');
    expect(find.text('£160.00'), findsOneWidget);
    await press('Insights');
    await press('Bills & income');
    await press('Bank feeds');
    expect(find.text('Open owner feed'), findsOneWidget);
    await press('Accounts');
    await press('ADD ACCOUNT');
    await tester.enterText(find.byType(TextFormField), 'Cash');
    await press('CONTINUE');
    await tester.tap(find.byTooltip('Add transaction'));
    await tester.pumpAndSettle();
    final inputs = find.byType(TextFormField);
    await tester.enterText(inputs.at(1), 'Bakery');
    await tester.enterText(inputs.at(2), 'Food');
    await tester.enterText(inputs.at(3), '1.25');
    await press('SAVE');
    expect(find.text('Bakery'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await launch();
    expect(find.text('£2,568.80'), findsOneWidget);
    expect(controller.data.goals['Travel']!.target, 60000);
    tester.view.physicalSize = const Size(720, 560);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final scale in [1.0, 1.5]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      for (var i = 0; i < 16; i++) {
        controller.select(page: i);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'tab $i, scale $scale');
      }
    }
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    controller.select(page: 6);
    tester.view.physicalSize = const Size(1280, 800);
    await tester.pumpAndSettle();
    await press('Clear workspace');
    await press('Cancel');
    expect(controller.data.accounts, hasLength(2));
    await press('Clear workspace');
    await press('CLEAR WORKSPACE');
    expect(controller.data.accounts, isEmpty);
    await tester.pumpWidget(const SizedBox());
  }, skip: !Platform.isWindows);

  testWidgets(
      'Barclays review is cancellable, isolated and remembers the account',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('payabo-barclays-ui-');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = Vault.openAt(dir);
    final w = db.load();
    final star = w.addAccount('Starling');
    w.links[star] = {
      'provider': 'Starling Direct',
      'name': 'Personal',
      'cutover': '2025-01-01',
      'synced': '2026-12-24T00:00:00Z'
    };
    db.save(w);
    final input = StatementCsv.parse(
        'Number,Date,Account,Amount,Subcategory,Memo\n0,07/01/2026,12345678,11.98,Transfer,Example');
    final c = DesktopController(db, null, () async => input);
    await tester.pumpWidget(PayaboDesktop(open: () => c));
    await tester.pumpAndSettle();
    Future<void> press(String label) async {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    for (final action in ['Cancel', 'IMPORT TRANSACTIONS']) {
      await press('IMPORT STATEMENT');
      await press('CONTINUE');
      expect(find.text('Review Barclays CSV'), findsOneWidget);
      expect(find.textContaining('£11.98'), findsWidgets);
      expect(db.load().accounts, hasLength(1));
      await press(action);
    }
    expect(c.data.accounts, hasLength(2));
    expect(c.data.postings.values.single.account, isNot(star));
    expect(c.data.batches.single['source'], 'Barclays CSV');
    expect(c.data.batches.single['statementAccount'], hasLength(64));
    expect(c.vault.grants, isEmpty);
    await press('IMPORT STATEMENT');
    expect(find.text('This statement is already in this account.'),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, skip: !Platform.isWindows);

  testWidgets('Never replaces an unreadable workspace', (tester) async {
    await tester
        .pumpWidget(PayaboDesktop(open: () => throw const FormatException()));
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('IMPORT STATEMENT'), findsNothing);
  });
}
