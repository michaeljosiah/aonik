import 'dart:convert';
import 'dart:io';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void require(bool value,String message){if(!value)throw StateError(message);}
void main(){
 final dir=Directory.systemTemp.createTempSync('payabo-compass-mcp-');
 final db=Vault.openAt(dir);
 try{
  final w=db.load();
  final id=w.addAccount('Synthetic shared');
  w.addAccount('Synthetic hidden');
  w.goals['Hidden goal']=(target:12000,saved:100);
  db.save(w);
  final key=pairClient(db,'Limited client',id);
  final g=db.grants.single['id'] as String;
  final agent=LocalAgent(db,key);
  agent.handle({'jsonrpc':'2.0','method':'initialize','id':1});
  agent.handle({'jsonrpc':'2.0','method':'notifications/initialized'});
  final tools=agent.handle({'jsonrpc':'2.0','method':'tools/list','id':2})!['result']['tools'] as List;
  final tool=tools.singleWhere((t)=>t['name']=='payabo_calculate_goal_plan');
  require(tool['annotations']['readOnlyHint']==true,'Tool must be read-only');
  require(!tools.any((t)=>t['name']=='payabo_get_savings_goals'),'Broader planning access exposed');
  final args=<String,dynamic>{'goalTarget':600000,'monthlyContribution':50000,'goalStart':'2027-01-01','goalDeadline':'2027-12-31','reviewDate':'2027-01-31','confirmedSaved':30000};
  Json call(Json a)=>agent.handle({'jsonrpc':'2.0','method':'tools/call','id':3,'params':{'name':'payabo_calculate_goal_plan','arguments':a}})!;
  final response=call(args);
  final result=jsonDecode(response['result']['content'][0]['text'] as String) as Json;
  require(result['requiredMonthly']==51819 && result['track']=='behind' && result['hypothetical']==true,'Unexpected result');
  require(!result.containsKey('accountCount')&&!jsonEncode(result).contains('Hidden goal'),'Workspace data leaked');
  final missing=Map<String,dynamic>.from(args)..remove('confirmedSaved');
  require((jsonDecode(call(missing)['result']['content'][0]['text'] as String) as Json)['track']=='unknown','Unknown invented');
  require(call({...args,'goalTarget':0}).containsKey('error'),'Invalid target accepted');
  require(call({...args,'goalStart':'2027-02-31'}).containsKey('error'),'Invalid date accepted');
  require(call({...args,'accountId':'unknown'}).containsKey('error'),'Unexpected data field accepted');
  require(db.load().goals.length==1 && db.load().goals['Hidden goal']!.saved==100,'Workspace goal mutated');
  db.revoke(g);
  require(call(args).containsKey('error'),'Revoked client succeeded');
  stdout.writeln('PASS: paired limited-scope agent tool, numeric parity, unknowns, invalid dates/amounts, no goal data leak/mutation, revoked access rejected');
 } finally { db.close(); dir.deleteSync(recursive:true); }
}
