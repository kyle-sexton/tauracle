<#
.SYNOPSIS
Registers or removes the Windows scheduled task tauracle-refresh, which runs `node tools/refresh-run.mjs` daily.

.DESCRIPTION
The task runs for the current user (no elevation, no stored password: it runs while that user is logged on),
daily at -At (default 5:00 AM local, when the owner is unlikely to play), waking a sleeping computer for it, as soon as
possible after a missed start, only when a network is available, one instance at a time. The run keeps the computer
awake until it ends. Its working directory is this repository. It opens no window: conhost.exe --headless starts node,
so the task's last result is 0 whatever the run returned; data/refresh-run.log says how it went.
-WhatIf prints what would change and changes nothing.

.PARAMETER Node
The node.exe the task runs; default: fnm's default alias, else the node on PATH (never an fnm per-shell path).

.EXAMPLE
pwsh -NoProfile -File tools/schedule-refresh.ps1 -Register
pwsh -NoProfile -File tools/schedule-refresh.ps1 -Register -At '4:30 AM' -WhatIf
pwsh -NoProfile -File tools/schedule-refresh.ps1 -Unregister
#>
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Register')]
param(
    [Parameter(ParameterSetName = 'Register', Mandatory)] [switch] $Register,
    [Parameter(ParameterSetName = 'Unregister', Mandatory)] [switch] $Unregister,
    [Parameter(ParameterSetName = 'Register')] [string] $At = '5:00 AM',
    [Parameter(ParameterSetName = 'Register')] [string] $Node,
    [string] $TaskName = 'tauracle-refresh'
)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$runner = Join-Path $repo 'tools\refresh-run.mjs'

function Resolve-NodePath {
    $fnmDefault = Join-Path $env:APPDATA 'fnm\aliases\default\node.exe'
    if (Test-Path $fnmDefault) { return $fnmDefault }
    $onPath = (Get-Command node -ErrorAction SilentlyContinue).Source
    if ($onPath -and $onPath -notmatch 'fnm_multishells') { return $onPath }
    throw 'no stable node.exe found: pass -Node <path to node.exe>'
}

if ($Unregister) {
    if (-not (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)) {
        Write-Output "task=$TaskName absent"
        return
    }
    if ($PSCmdlet.ShouldProcess($TaskName, 'Unregister-ScheduledTask')) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        Write-Output "task=$TaskName unregistered"
    }
    return
}

if (-not $Register) { return }

if (-not $Node) { $Node = Resolve-NodePath }
if (-not (Test-Path $Node)) { throw "node not found: $Node" }
$time = [datetime]::Parse($At)
$user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name

$conhost = Join-Path $env:SystemRoot 'System32\conhost.exe'
$action = New-ScheduledTaskAction -Execute $conhost -Argument "--headless `"$Node`" `"$runner`"" -WorkingDirectory $repo
$trigger = New-ScheduledTaskTrigger -Daily -At $time
$runRules = @{
    WakeToRun                  = $true
    StartWhenAvailable         = $true
    RunOnlyIfNetworkAvailable  = $true
    MultipleInstances          = 'IgnoreNew'
    ExecutionTimeLimit         = New-TimeSpan -Hours 12
    AllowStartIfOnBatteries    = $true
    DontStopIfGoingOnBatteries = $true
}
$settings = New-ScheduledTaskSettingsSet @runRules
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited

$what = "task=$TaskName user=$user daily=$($time.ToString('h:mm tt')) node=$Node args=`"$runner`" cwd=$repo"
if ($PSCmdlet.ShouldProcess($what, 'Register-ScheduledTask')) {
    $task = @{
        TaskName    = $TaskName
        Action      = $action
        Trigger     = $trigger
        Settings    = $settings
        Principal   = $principal
        Description = 'Tauracle daily refresh: node tools/refresh-run.mjs (log: data/refresh-run.log)'
        Force       = $true
    }
    Register-ScheduledTask @task | Out-Null
    Write-Output "registered $what"
}
