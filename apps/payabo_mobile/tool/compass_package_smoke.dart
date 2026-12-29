import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:payabo_mobile/desktop/bank_feeds.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/windows_statement_store.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void require(bool ok,String message){if(!ok)throw StateError(message);}

Future<void> main(List<String> args) async {
  final profile=Directory.systemTemp.createTempSync('payabo-compass-package-');
  final path=Directory('${profile.path}\\Payabo\\Desktop');
  final db=Vault.openAt(path);
  Process? process;
  try {
    var w=db.load();
    final bank=w.addAccount('Synthetic cash');
    final loan=w.addAccount('Synthetic device');
    w.configure(loan,AccountProfile(AccountType.loan,funding:bank));
    final prior=DateTime.utc(2026,12);
    w.recordValue(loan,prior,99700);
    MobileRule(bank,'Carrier',loan,4749,2850,DateTime.utc(2027)).save(w);
    w=reviewFeed(w,bank,BankFeed('Starling Direct','fake','Synthetic account',[],DateTime.utc(2027,5)),prior).next.copy();
    final feed=BankFeed('Starling Direct','fake','Synthetic account',[
      FeedRow('synthetic-trans',StatementEntry(DateTime.utc(2027,1,4),
        'Carrier','Bills',-12702,false),'settled')],DateTime.utc(2027,5));
    w=reviewSpaceFeed(w,bank,feed,allPayments:true).next.copy();
    w.goals['Legacy goal']=(target:12000,saved:3000);
    w.putBudget('Eating Out',35000);
    require(w.toJson()['version']==9 && w.repayments.values.single.automatic,'Not a v9 fixture');
    final repayment=jsonEncode(w.repayments.values.single.toJson());
    db.save(w);
    final key=pairClient(db,'Codex on this PC',bank,details:true,patterns:true,balances:true);
    final grant=db.grants.single['id'] as String;
    File('${path.path}\\codex-mcp.dpapi').writeAsBytesSync(
      protectWindowsData(utf8.encode(key),protect:true));
    process=await Process.start(args[0],['--mcp'],environment:{
      'LOCALAPPDATA':profile.path,'STARLING_OWNER_TOKEN':'','STARLING_SANDBOX_TOKEN':''
    });
    final errors=process.stderr.transform(utf8.decoder).join();
    final lines=StreamIterator(process.stdout.transform(utf8.decoder).transform(const LineSplitter()));
    var id=0;
    Future<Json> rpc(String method,[Json? params]) async {
      process!.stdin.writeln(jsonEncode({'jsonrpc':'2.0','method':method,'id':++id,if(params!=null)'params':params}));
      await process.stdin.flush();
      require(await lines.moveNext().timeout(const Duration(seconds:20)),'Missing reply');
      return jsonDecode(lines.current) as Json;
    }
    await rpc('initialize',{'protocolVersion':'2024-11-05','capabilities':{},'clientInfo':{'name':'synthetic','version':'1'}});
    process.stdin.writeln(jsonEncode({'jsonrpc':'2.0','method':'notifications/initialized'}));
    Future<List<dynamic>> tools()async=>(await rpc('tools/list'))['result']['tools'] as List;
    Future<Json> call(String name,Json input)=>rpc('tools/call',{'name':'payabo_$name','arguments':input});
    Json data(Json out)=>jsonDecode(out['result']['content'][0]['text'] as String) as Json;
    final baseline=await tools();
    require(!baseline.any((t)=>t['name']=='payabo_create_savings_goal'),'Write exposed without opt-in');
    db.setGoalAccess(grant,write:true,enabled:true);
    require((await tools()).any((t)=>t['name']=='payabo_create_savings_goal'),'Write tool missing');
    final create=data(await call('create_savings_goal',{'goalName':'Synthetic 2027','goalTarget':600000}));
    require(create['changed']==true&&!create.containsKey('saved'),'Goal create failed/leaked progress');
    final config={'goalName':'Synthetic 2027','goalStart':'2027-01-01','goalDeadline':'2027-12-31','monthlyContribution':50000,'goalPriority':1};
    final configured=data(await call('configure_goal_programme',config));
    require(configured['changed']==true,'Programme not saved');
    final loaded=db.load();
    require(loaded.toJson()['version']==10,'Workspace did not upgrade');
    require(jsonEncode(loaded.repayments.values.single.toJson())==repayment,'Automatic repayment changed');
    require(loaded.budgets['Eating Out']==35000&&loaded.goals['Legacy goal']==(target:12000,saved:3000),'Legacy budget/goal changed');
    require(loaded.goalProgrammes['Synthetic 2027']!.monthlyContribution==50000,'Plan not persisted');
    require(data(await call('configure_goal_programme',config))['changed']==false,'Repeated config not idempotent');
    require((await call('get_goal_programmes',{})).containsKey('error'),'Read granted inadvertently');
    db.setGoalAccess(grant,write:false,enabled:true);
    final read=data(await call('get_goal_programmes',{}));
    final target=(read['goals'] as List).singleWhere((g)=>g['goal']=='Synthetic 2027') as Json;
    require(target['confirmedSaved']==null&&target['track']=='unknown','Unconfirmed savings treated as actual');
    db.setGoalAccess(grant,write:true,enabled:false);
    require((await call('configure_goal_programme',config)).containsKey('error'),'Revoked write accepted');
    await lines.cancel();
    await process.stdin.close();
    require(await process.exitCode.timeout(const Duration(seconds:15))==0,'Wrapper failed');
    await errors;
    // A prior wrapper must not write or read the new workspace through MCP;
    // using the new v10 data in old versions is unsupported by design.
    if(args.length>1) {
      final old=await Process.start(args[1],['--mcp'],environment:{
        'LOCALAPPDATA':profile.path,'STARLING_OWNER_TOKEN':'','STARLING_SANDBOX_TOKEN':''
      });
      final out=old.stdout.transform(utf8.decoder).join();
      final err=old.stderr.transform(utf8.decoder).join();
      old.stdin.writeln(jsonEncode({'jsonrpc':'2.0','id':1,'method':'initialize'}));
      old.stdin.writeln(jsonEncode({'jsonrpc':'2.0','method':'notifications/initialized'}));
      old.stdin.writeln(jsonEncode({'jsonrpc':'2.0','id':2,'method':'tools/list'}));
      await old.stdin.close();
      await old.exitCode.timeout(const Duration(seconds:15));
      final response=await out;
      await err;
      // The old MCP may authenticate, but cannot load v10 to list tools.
      require(!response.contains('"tools":['),'Old tool exposed a v10 workspace');
      require(db.load().goalProgrammes['Synthetic 2027']!.monthlyContribution==50000,'Old wrapper changed goal');
    }
    stdout.writeln('PASS: packaged goal tools, separate scopes, v9 auto-repayment migration, idempotence, old wrapper fails closed and unchanged legacy records.');
  } finally {
    process?.kill();
    db.close();
    profile.deleteSync(recursive:true);
  }
}
