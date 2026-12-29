import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/windows_statement_store.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void require(bool yes, String context) {
  if (!yes) throw StateError(context);
}

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    throw ArgumentError('Specify packaged StarlingSetup.exe');
  }
  final profile =
      Directory.systemTemp.createTempSync('payabo-commitment-packaged-');
  final root = Directory('${profile.path}\\Payabo\\Desktop');
  final db = Vault.openAt(root);
  Process? process;
  try {
    final w = db.load();
    final a = w.addAccount('Synthetic shared');
    final b = w.addAccount('Synthetic private');
    db.save(w);
    final key = pairClient(db, 'Synthetic agent', a);
    final grant = db.grants.single['id'] as String;
    db.setCommitmentAccess(grant, write: true, enabled: true);
    db.setCommitmentAccess(grant, write: false, enabled: true);
    File('${root.path}\\codex-mcp.dpapi')
        .writeAsBytesSync(protectWindowsData(utf8.encode(key), protect: true));
    process = await Process.start(args.single, [
      '--mcp'
    ], environment: {
      'LOCALAPPDATA': profile.path,
      'STARLING_OWNER_TOKEN': '',
      'STARLING_SANDBOX_TOKEN': ''
    });
    final errors = process.stderr.transform(utf8.decoder).join();
    final lines = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()));
    int n = 0;
    Future<Json> rpc(String method, [Json? params]) async {
      process!.stdin.writeln(jsonEncode({
        'jsonrpc': '2.0',
        'id': ++n,
        'method': method,
        if (params != null) 'params': params
      }));
      await process.stdin.flush();
      require(await lines.moveNext().timeout(const Duration(seconds: 20)),
          'Missing reply');
      return jsonDecode(lines.current) as Json;
    }

    Future<Json> call(String code, Json arguments) =>
        rpc('tools/call', {'name': 'payabo_$code', 'arguments': arguments});
    Json result(Json response) =>
        jsonDecode(response['result']['content'][0]['text'] as String) as Json;
    await rpc('initialize', {
      'protocolVersion': '2024-11-05',
      'capabilities': <String, dynamic>{},
      'clientInfo': {'name': 'Synthetic', 'version': '1'}
    });
    process.stdin.writeln(
        jsonEncode({'jsonrpc': '2.0', 'method': 'notifications/initialized'}));
    final catalog = (await rpc('tools/list'))['result']['tools'] as List;
    require(
        catalog
                .where((e) =>
                    e['name'].toString().contains('commitment') &&
                    e['name'] != 'payabo_get_debt_commitments')
                .length ==
            4,
        'Commitment tools missing');
    final input = {
      'requestId': 'synthetic',
      'accountId': a,
      'commitmentName': 'Synthetic obligation',
      'merchant': 'Synthetic merchant',
      'category': 'Housing',
      'commitmentScope': 'held',
      'commitmentMethod': 'manual',
      'commitmentFrequency': 'monthly',
      'commitmentFirstDue': '2027-01-27',
      'commitmentMinimum': 4200,
      'commitmentMaximum': 4200,
      'commitmentBusinessDay': 'exact',
      'commitmentPriority': 1,
      'commitmentLead': 2,
      'commitmentGrace': 2
    };
    require(
        (await call('create_commitment', {...input, 'accountId': b}))
            .containsKey('error'),
        'Unshared account write allowed');
    require(result(await call('create_commitment', input))['changed'] == true,
        'Write did not persist');
    require(result(await call('create_commitment', input))['changed'] == false,
        'Retry duplicated');
    require(
        (result(await call('list_commitments', {}))['records'] as List)
                .length ==
            1,
        'Read did not find record');
    require(
        (result(await call('get_commitment_occurrences', {
              'from': '2027-01-01',
              'to': '2027-02-28'
            }))['records'] as List)
                .length ==
            2,
        'Occurrences missing');
    require(db.load().billCommitments.length == 1, 'Vault reopen mismatch');
    db.setCommitmentAccess(grant, write: true, enabled: false);
    require((await call('create_commitment', input)).containsKey('error'),
        'Revoked write succeeded');
    await lines.cancel();
    await process.stdin.close();
    require(await process.exitCode.timeout(const Duration(seconds: 20)) == 0,
        'Wrapper failed');
    require((await errors).trim().isEmpty, 'Unexpected wrapper stderr');
    stdout.writeln(
        'Packaged commitment smoke passed: four tools, account scope, idempotent writes, occurrence read, persisted v13, revoked writes.');
  } finally {
    process?.kill();
    db.close();
    profile.deleteSync(recursive: true);
  }
}
