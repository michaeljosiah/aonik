import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as path;
import 'package:win32/win32.dart' as win;

import 'statement.dart';

/// A single, replaceable, user-scoped snapshot. No raw CSV or bank secrets.
class WindowsStatementStore {
  WindowsStatementStore(this.file);

  factory WindowsStatementStore.local() {
    final base = Platform.environment['LOCALAPPDATA'];
    if (base == null || base.isEmpty) {
      throw StateError('Missing local app data folder.');
    }
    return WindowsStatementStore(
        File(path.join(base, 'Payabo', 'Desktop', 'statement.v1')));
  }

  final File file;

  Future<List<StatementEntry>> read() async {
    if (!await file.exists()) return const [];
    final bytes = protectWindowsData(await file.readAsBytes(), protect: false);
    final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    if (data['version'] != 1) {
      throw const FormatException('Unknown file version.');
    }
    return (data['entries'] as List<dynamic>)
        .map((row) => StatementEntry.fromJson(row as List<dynamic>))
        .toList();
  }

  Future<void> save(List<StatementEntry> entries) async {
    final data = utf8.encode(jsonEncode({'version': 1, 'entries': entries}));
    final protected = protectWindowsData(data, protect: true);
    await file.parent.create(recursive: true);
    final staging = await file.parent.createTemp('import-');
    final temp = File(path.join(staging.path, 'snapshot'));
    try {
      await temp.writeAsBytes(protected, flush: true);
      using((arena) {
        final ok = win.MoveFileEx(
            temp.path.toNativeUtf16(allocator: arena),
            file.path.toNativeUtf16(allocator: arena),
            win.MOVEFILE_REPLACE_EXISTING | win.MOVEFILE_WRITE_THROUGH);
        if (ok == 0) {
          throw const FileSystemException('Could not replace local statement.');
        }
      });
    } finally {
      if (await temp.exists()) await temp.delete();
      await staging.delete();
    }
  }

  Future<void> clear() async {
    if (await file.exists()) await file.delete();
  }
}

// Windows Data Protection API with the current user's credentials. Never fall
// back to plaintext or machine scope, even when the profile is unavailable.
Uint8List protectWindowsData(Uint8List bytes, {required bool protect}) {
  if (bytes.isEmpty) throw const FormatException('Empty snapshot.');
  return using((arena) {
    final input = arena<win.CRYPT_INTEGER_BLOB>();
    final output = arena<win.CRYPT_INTEGER_BLOB>();
    final pointer = arena<Uint8>(bytes.length);
    final buffer = pointer.asTypedList(bytes.length)..setAll(0, bytes);
    input.ref.cbData = bytes.length;
    input.ref.pbData = pointer;
    const uiForbidden = 1;
    try {
      final ok = protect
          ? win.CryptProtectData(
              input, nullptr, nullptr, nullptr, nullptr, uiForbidden, output)
          : win.CryptUnprotectData(
              input, nullptr, nullptr, nullptr, nullptr, uiForbidden, output);
      if (ok == 0) {
        throw const FileSystemException('Windows data protection failed.');
      }
      final result = output.ref.pbData.asTypedList(output.ref.cbData);
      final copy = Uint8List.fromList(result);
      result.fillRange(0, result.length, 0);
      return copy;
    } finally {
      buffer.fillRange(0, buffer.length, 0);
      if (output.ref.pbData != nullptr) win.LocalFree(output.ref.pbData);
    }
  });
}
