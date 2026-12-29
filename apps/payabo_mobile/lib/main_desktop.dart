import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'desktop/desktop_app.dart';
import 'desktop/desktop_controller.dart';
import 'desktop/statement.dart';
import 'desktop/statement_pdf.dart';
import 'desktop/vault.dart';
import 'desktop/windows_statement_store.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(PayaboDesktop(
      open: () => DesktopController(
          Vault.local(), WindowsStatementStore.local(), _pick)));
}

Future<StatementInput?> _pick() async {
  final selection = await FilePickerWindows().pickFiles(
    dialogTitle: 'Open a GBP bank statement',
    type: FileType.custom,
    allowedExtensions: const ['csv', 'pdf'],
    lockParentWindow: true,
  );
  if (selection == null) return null;
  final file = File(selection.files.single.path!);
  if (file.path.toLowerCase().endsWith('.pdf')) {
    return readStatementPdf(file);
  }
  if (await file.length() > maxCsvBytes) {
    throw const FormatException('Choose a CSV smaller than 5 MB.');
  }
  final bytes = await file.readAsBytes();
  return compute(StatementCsv.bytes, bytes);
}
