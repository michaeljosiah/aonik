import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/moneybox_statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/windows_statement_store.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void require(bool ok, String why) {
  if (!ok) throw StateError(why);
}

Future<void> main(List<String> args) async {
  final profile = Directory.systemTemp.createTempSync('moneybox-packaged-');
  final root = Directory('${profile.path}\\Payabo\\Desktop');
  final db = Vault.openAt(root);
  Process? process;
  try {
    final w = db.load();
    final bank = w.addAccount('Synthetic cash');
    w.putBudget('Eating Out', 35000);
    w.goals['Existing goal'] = (target: 600000, saved: 0);
    final id = w.importMoneybox(MoneyboxStatement({
      'provider': 'Moneybox',
      'providerKey': 'synthetic-reference-not-real',
      'referencePresent': true,
      'kind': 'Stocks & Shares ISA',
      'from': '2026-01-01',
      'to': '2026-12-27',
      'coverReconciled': true,
      'cashReconciled': true,
      'totals': {
        'opening': 0,
        'contributions': 10000,
        'withdrawals': 0,
        'earnings': 1000,
        'fees': 0,
        'closing': 11000
      },
      'holdings': [
        {
          'name': 'Synthetic Fund',
          'value': 11000,
          'allocation': '100%',
          'units': '10',
          'unitPrice': '11'
        }
      ],
      'transactions': [
        {
          'day': '2026-01-01',
          'description': 'Synthetic contribution',
          'moneyIn': 10000,
          'moneyOut': 0,
          'cashBalance': 10000,
          'sourcePage': 3,
          'descriptionVerified': false
        }
      ]
    }));
    db.save(w);
    final key = pairClient(db, 'Codex on this PC', id,
        details: true, patterns: true, balances: true);
    File('${root.path}\\codex-mcp.dpapi')
        .writeAsBytesSync(protectWindowsData(utf8.encode(key), protect: true));
    process = await Process.start(args.first, [
      '--mcp'
    ], environment: {
      'LOCALAPPDATA': profile.path,
      'STARLING_OWNER_TOKEN': '',
      'STARLING_SANDBOX_TOKEN': ''
    });
    final errors = process.stderr.transform(utf8.decoder).join();
    final lines = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()));
    var n = 0;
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

    await rpc('initialize', {
      'protocolVersion': '2024-11-05',
      'capabilities': <String, dynamic>{},
      'clientInfo': {'name': 'synthetic', 'version': '1'}
    });
    process.stdin.writeln(
        jsonEncode({'jsonrpc': '2.0', 'method': 'notifications/initialized'}));
    final list = (await rpc('tools/list'))['result']['tools'] as List;
    require(
        list
                .where((e) =>
                    e['name'].toString().startsWith('payabo_get_investment_'))
                .length ==
            3,
        'Tools missing');
    require(
        list
            .where((e) =>
                e['name'].toString().startsWith('payabo_get_investment_'))
            .every((e) => e['annotations']['readOnlyHint'] == true),
        'Write tool surfaced');
    Future<Json> call(String name, Json a) =>
        rpc('tools/call', {'name': 'payabo_$name', 'arguments': a});
    Json data(Json o) =>
        jsonDecode(o['result']['content'][0]['text'] as String) as Json;
    final overview = data(await call('get_investment_overview', {}));
    require(
        overview['investments'].length == 1 &&
            overview['investments'][0]['totals']['closing'] == 11000,
        'Bad overview');
    require(
        data(await call('get_investment_holdings', {'accountId': id}))[
                'holdings'][0]['value'] ==
            11000,
        'Bad holdings');
    require(
        data(await call('get_investment_transactions', {'accountId': id}))[
                    'transactions']
                .length ==
            1,
        'Bad transactions');
    require(
        (await call('get_investment_holdings', {'accountId': bank}))
            .containsKey('error'),
        'Private scope leaked');
    require(
        db.load().budgets['Eating Out'] == 35000 &&
            db.load().goals['Existing goal'] == (target: 600000, saved: 0),
        'Existing plan mutated');
    db.revoke(db.grants.single['id'] as String);
    require((await call('get_investment_overview', {})).containsKey('error'),
        'Revoked grant accepted');
    await lines.cancel();
    await process.stdin.close();
    require(await process.exitCode.timeout(const Duration(seconds: 15)) == 0,
        'Wrapper failed');
    await errors;
    stdout.writeln(
        'PASS: packaged investment overview, holding and transaction tools, explicit read-only scope, revoked access, unchanged budget and goal.');
  } finally {
    process?.kill();
    db.close();
    profile.deleteSync(recursive: true);
  }
}
