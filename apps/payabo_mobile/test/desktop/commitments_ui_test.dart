import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/desktop_app.dart';
import 'package:payabo_mobile/desktop/desktop_controller.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  if (!Platform.isWindows) return;
  testWidgets('owner creates a declared bill and reopens workspace',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('payabo-commitment-ui-');
    final db = Vault.openAt(dir);
    final w = db.load();
    w.addAccount('Synthetic checking');
    db.save(w);
    db.close();
    tester.view.physicalSize = const Size(1440, 1000);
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
      await press('Add commitment');
      final fields = find.descendant(
          of: find.byType(AlertDialog), matching: find.byType(TextFormField));
      await tester.enterText(fields.at(0), 'Synthetic obligation');
      await tester.enterText(fields.at(1), 'Synthetic merchant');
      await tester.enterText(fields.at(2), 'Housing');
      await tester.enterText(
          fields.at(3), dateKey(calendarDay(DateTime.now())));
      await tester.ensureVisible(fields.at(4));
      await tester.enterText(fields.at(4), '42');
      await tester.ensureVisible(fields.at(5));
      await tester.enterText(fields.at(5), '42');
      await press('SAVE');
      expect(controller.data.billCommitments.values.single.minAmount, 4200);
      expect(find.text('Synthetic obligation'), findsOneWidget);
      final fresh = Vault.openAt(dir, create: false);
      try {
        expect(fresh.load().billCommitments.values.single.name,
            'Synthetic obligation');
      } finally {
        fresh.close();
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
