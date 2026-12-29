import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/desktop_app.dart';
import 'package:payabo_mobile/desktop/desktop_controller.dart';
import 'package:payabo_mobile/desktop/vault.dart';

void main() {
  if (!Platform.isWindows) return;
  testWidgets('Goal can acquire a dated local Compass plan and reopen',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('payabo-compass-ui-');
    final db = Vault.openAt(dir);
    final w = db.load();
    w.addAccount('Synthetic account');
    w.goals['Annual goal'] = (target: 600000, saved: 0);
    db.save(w);
    db.close();
    tester.view.physicalSize = const Size(1360, 940);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller =
        DesktopController(Vault.openAt(dir), null, () async => null);
    try {
      await tester.pumpWidget(PayaboDesktop(open: () => controller));
      await tester.pumpAndSettle();
      Future<void> press(String label) async {
        final f = find.text(label).last;
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: label);
      }

      await press('Planning');
      await press('Plan goal');
      final fields = find.descendant(
          of: find.byType(AlertDialog), matching: find.byType(TextFormField));
      expect(fields, findsNWidgets(3));
      await tester.enterText(fields.at(0), '2027-01-01');
      await tester.enterText(fields.at(1), '2027-12-31');
      await tester.enterText(fields.at(2), '500');
      await press('SAVE');
      expect(
          find.textContaining('Actual savings not confirmed'), findsOneWidget);
      expect(controller.data.goalProgrammes['Annual goal']!.monthlyContribution,
          50000);
      final id = controller.data.goalProgrammes['Annual goal']!.id;
      final reopened = Vault.openAt(dir, create: false);
      try {
        final actual = reopened.load();
        expect(actual.goalProgrammes['Annual goal']!.id, id);
        expect(actual.goals['Annual goal'], (target: 600000, saved: 0));
      } finally {
        reopened.close();
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
