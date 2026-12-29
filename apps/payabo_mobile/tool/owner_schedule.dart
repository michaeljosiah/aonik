import 'dart:io';

import 'package:path/path.dart' as path;

/// Per-user Windows Task Scheduler. Never pass the bank token to the scheduler.
Future<void> scheduleOwner({required bool enable, bool probe = false}) async {
  final ps = path.join(Platform.environment['SystemRoot']!, 'System32',
      'WindowsPowerShell', 'v1.0', 'powershell.exe');
  final result = await Process.run(ps, [
    '-NoProfile',
    '-NonInteractive',
    '-Command',
    r'''
$ErrorActionPreference='Stop'
$service=New-Object -ComObject 'Schedule.Service'
$service.Connect()
$root=$service.GetFolder('\')
$user=[System.Security.Principal.WindowsIdentity]::GetCurrent()
$id='Payabo Starling daily '+$user.User.Value
if($env:PAYABO_PROBE -eq 'true'){$id+=' schedule test '+[guid]::NewGuid()}
$old=$root.GetTasks(1) | Where-Object Name -eq $id
if($old -and $old.Definition.RegistrationInfo.Description -ne 'Payabo private Starling refresh'){throw 'Task name taken'}
if($env:PAYABO_ENABLE -ne 'true'){
  if($old){$root.DeleteTask($id,0)}
  exit 0
}
$task=$service.NewTask(0)
$task.RegistrationInfo.Description='Payabo private Starling refresh'
$task.Principal.UserId=$user.Name
$task.Principal.LogonType=3
$task.Principal.RunLevel=0
$task.Settings.StartWhenAvailable=$true
$task.Settings.DisallowStartIfOnBatteries=$false
$task.Settings.StopIfGoingOnBatteries=$false
$task.Settings.MultipleInstances=2
$task.Settings.ExecutionTimeLimit='PT10M'
$task.Settings.RestartInterval='PT30M'
$task.Settings.RestartCount=2
$trigger=$task.Triggers.Create(2)
$trigger.DaysInterval=1
$trigger.StartBoundary=[DateTime]::Today.AddHours(7).ToString('yyyy-MM-ddTHH:mm:ss')
$action=$task.Actions.Create(0)
$action.Path=$env:PAYABO_OWNER
$action.Arguments='--daily-sync'
$action.WorkingDirectory=[IO.Path]::GetDirectoryName($env:PAYABO_OWNER)
if($env:PAYABO_PROBE -eq 'true'){$task.Settings.Enabled=$false}
$registered=$root.RegisterTaskDefinition($id,$task,6,$user.Name,$null,3,$null)
try {
  if($registered.Definition.Actions.Item(1).Path -ne $env:PAYABO_OWNER -or $registered.Definition.Actions.Item(1).Arguments -ne '--daily-sync' -or $registered.Definition.Triggers.Item(1).DaysInterval -ne 1){throw 'Invalid task'}
} finally {
  if($env:PAYABO_PROBE -eq 'true'){$root.DeleteTask($id,0)}
}
'''
  ], environment: {
    'PAYABO_ENABLE': '$enable',
    'PAYABO_PROBE': '$probe',
    'PAYABO_OWNER': Platform.resolvedExecutable
  });
  if (result.exitCode != 0) {
    throw const FormatException(
        'Windows Task Scheduler could not update the Payabo task.');
  }
}
