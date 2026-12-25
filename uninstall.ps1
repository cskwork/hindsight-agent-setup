# Disconnects the agents and stops the Hindsight server on Windows. Memories and the server login are kept,
# unless -DeleteData asks for them to be deleted too.
# Usage:  powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 [-DeleteData] [-DryRun]
#   -DeleteData   Also delete every memory, the server's ChatGPT login, settings and logs. Cannot be undone.
#   -DryRun       Print what would be removed. Changes nothing.
[CmdletBinding()]
param([switch]$DeleteData, [switch]$DryRun)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\common.ps1')
$DryRun = Test-DryRun $DryRun

# The port an installed launcher uses, or the default when it is missing.
function Get-InstalledPort($launcher, $pattern, $default) {
  if ((Test-Path $launcher) -and (Get-Content $launcher -Raw) -match $pattern) { $Matches[1] } else { $default }
}

$ServerPort = Get-InstalledPort $RunServer "HINDSIGHT_API_PORT = '(\d+)'" '8888'
$UiPort     = Get-InstalledPort $RunUi ' -p (\d+) ' '9999'
$Provider   = Get-HermesProvider
$Previous   = if (Test-Path $PreviousHermes) { "$(Get-Content $PreviousHermes)".Trim() } else { '' }
$PiPackages = @()
# `pi list` creates its settings folder, which a dry run must not do.
if ((Has pi) -and (Test-Path (Join-Path $HOME '.pi\agent'))) {
  $PiPackages = @(pi list | Select-String -Pattern '(git|npm):\S*pi-hindsight-memory\S*' |
    ForEach-Object { $_.Matches[0].Value } | Sort-Object -Unique)
}

Say 'What this uninstall removes'
Note 'Claude Code, Codex   Hindsight hooks, MCP server, skills'
foreach ($package in $PiPackages) { Note "Pi                   package $package" }
if ($Provider -eq 'hindsight') {
  Note "Hermes               memory provider: hindsight -> $(if ($Previous) { $Previous } else { 'built-in memory only' })"
}
Note 'Auto-start           memory server and web UI'
if ($DeleteData) {
  Say 'What is deleted for good'
  Note "Your memories        $(Tilde $Database)"
  Note "ChatGPT login        $(Tilde (Join-Path $HomeDir 'codex-home')) (the memory server's own, not yours)"
  Note "Settings and logs    $(Tilde $HomeDir)"
}
Say 'What stays'
if (-not $DeleteData) {
  Note "Your memories        $(Tilde $Database)"
  Note "Login and settings   $(Tilde $HomeDir)"
}
Note "Settings backups     next to each file, as *.$BackupMark-* and *.hindsight-backup"
Note 'Your other hooks, MCP servers and settings'
if ($DeleteData) { Note 'Text already sent to OpenAI or Anthropic. Their own rules apply to it' }
else { Note 'To delete the memories and the login too, add -DeleteData' }
if ($DryRun) { Say 'Dry run finished. Nothing was changed.'; exit 0 }

# Stopping the server by force leaves its database running, and a running database cannot be deleted.
function Stop-Database {
  $pidFile = Join-Path $Database 'data\postmaster.pid'
  if (-not (Test-Path $pidFile)) { return }
  $process = Get-Process -Id ([int](Get-Content $pidFile -TotalCount 1)) -ErrorAction SilentlyContinue
  if ($process -and $process.ProcessName -match 'postgres') {
    Stop-Process -Id $process.Id -Force
    $process.WaitForExit(10000) | Out-Null
  }
}

# Deletes only what this installer and the tools it calls made. Anything else in these folders stays.
function Remove-Data {
  Stop-Database
  if (Test-Path $Database) { Remove-Item $Database -Recurse -Force }
  # The PostgreSQL programs serve every database in ~\.pg0, so they go only after the last one.
  $instances = Join-Path $PostgresDir 'instances'
  if ((Test-Path $instances) -and -not (Get-ChildItem $instances -Force)) {
    Remove-Item $instances, (Join-Path $PostgresDir 'installation') -Recurse -Force -ErrorAction SilentlyContinue
    if (-not (Get-ChildItem $PostgresDir -Force)) { Remove-Item $PostgresDir -Force }
  }
  foreach ($name in 'codex-home', 'server.env', 'run-server.ps1', 'run-ui.ps1', 'logs', 'coding-agent.json', 'coding-agents',
    'coding-agents-logs', 'backups.log', 'hermes-previous-provider', 'setup') {
    $path = Join-Path $HomeDir $name
    foreach ($item in @(Get-Item $path, "$path.$BackupMark-*", "$path.hindsight-backup" -Force -ErrorAction SilentlyContinue)) {
      Remove-Item $item.FullName -Recurse -Force
    }
  }
  if ((Test-Path $HomeDir) -and -not (Get-ChildItem $HomeDir -Force)) { Remove-Item $HomeDir -Force }
}

Say 'Backing up settings'
$null = Backup-All 'before uninstall'

$Failed = @()
Say 'Disconnecting agents'
npx -y @vectorize-io/hindsight-coding-agents uninstall claude-code codex
if ($LASTEXITCODE -eq 0) { Note 'Claude Code and Codex: done' } else { $Failed += 'Claude Code and Codex' }

foreach ($package in $PiPackages) {
  pi remove $package | Out-Null
  if ($LASTEXITCODE -eq 0) { Note 'Pi: done' } else { $Failed += 'Pi' }
}

if ($Provider -eq 'hindsight') {
  if ($Previous) { hermes config set memory.provider $Previous | Out-Null } else { hermes memory off | Out-Null }
  if ($LASTEXITCODE -eq 0) { Note 'Hermes: done'; Remove-Item $PreviousHermes -ErrorAction SilentlyContinue }
  else { $Failed += 'Hermes' }
}

Say 'Stopping services'
if (Remove-Service $TaskServer $ServerPort) { Note 'Memory server: done' } else { $Failed += 'Memory server' }
if (Remove-Service $TaskUi $UiPort) { Note 'Web UI: done' } else { $Failed += 'Web UI' }

# Only after everything is disconnected: the agents' hooks run programs from ~\.hindsight.
if ($DeleteData -and $Failed.Count) { $Failed += 'Memories and login (kept until the rest is removed)' }
elseif ($DeleteData) {
  Say 'Deleting memories, login, settings and logs'
  try { Remove-Data; Note 'Memories and login: done' }
  catch { Write-Host "   $($_.Exception.Message)" -ForegroundColor Red; $Failed += 'Memories and login' }
}

if ($Failed.Count) {
  Write-Host "`nNot removed: $($Failed -join ', ')" -ForegroundColor Red
  Write-Host 'Fix the message above and run this again. It is safe to repeat.'
  exit 1
}

if ($DeleteData) {
  Say 'Stopped, disconnected and deleted. Your memories are gone from this computer.'
  if (Test-Path $HomeDir) {
    Note "Kept in $(Tilde $HomeDir), because this installer did not make it:"
    foreach ($item in Get-ChildItem $HomeDir -Force) { Note "  $(Tilde $item.FullName)" }
  }
} else {
  Say "Stopped and disconnected. Your memories are kept in $(Tilde $Database)."
  Note 'Delete them and the server login too (cannot be undone):'
  Note "  powershell -ExecutionPolicy Bypass -File `"$(Join-Path $PSScriptRoot 'uninstall.ps1')`" -DeleteData"
}
Note 'Remove the programs too:'
Note '  uv tool uninstall hindsight-api'
Note '  npm uninstall -g @vectorize-io/hindsight-control-plane'
exit 0
