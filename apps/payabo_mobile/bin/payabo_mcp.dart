import 'dart:convert';
import 'dart:io';

import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

Future<void> main() async {
  Vault? db;
  try {
    db = Vault.local(create: false);
    final agent = LocalAgent(db, Platform.environment['PAYABO_MCP_KEY'] ?? '');
    await for (final line
        in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
      try {
        if (line.length > 65536) throw const FormatException();
        final request = jsonDecode(line);
        if (request is! Json) throw const FormatException();
        if (line.length > 16384 &&
            (request['params'] is! Json ||
                !const {
                  'payabo_propose_category_batch',
                  'payabo_apply_local_edits'
                }.contains(request['params']['name']))) {
          throw const FormatException();
        }
        final reply = agent.handle(request);
        if (reply != null) stdout.writeln(jsonEncode(reply));
      } on FormatException {
        stdout.writeln(jsonEncode({
          'jsonrpc': '2.0',
          'id': null,
          'error': {'code': -32700, 'message': 'Invalid JSON request'}
        }));
      }
    }
  } catch (_) {
    stderr.writeln(
        'Payabo local service unavailable. Check the profile and open Payabo first.');
    exitCode = 1;
  } finally {
    db?.close();
  }
}
