# Disconnects the agents and stops the Hindsight server on Windows. Memories and the server login are kept.
# Usage:  powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 [-DryRun]
#   -DryRun   Print what would be removed. Changes nothing.
[CmdletBinding()]
param([switch]$DryRun)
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
if (Has pi) {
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
Say 'What stays'
Note 'Your memories        ~\.pg0'
Note "Login and settings   $(Tilde $HomeDir)"
Note 'Your other hooks, MCP servers and settings'
if ($DryRun) { Say 'Dry run finished. Nothing was changed.'; exit 0 }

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

if ($Failed.Count) {
  Write-Host "`nNot removed: $($Failed -join ', ')" -ForegroundColor Red
  Write-Host 'Fix the message above and run this again. It is safe to repeat.'
  exit 1
}

Say 'Stopped and disconnected. Your memories are kept in ~\.pg0.'
Note 'Remove the programs too:'
Note '  uv tool uninstall hindsight-api'
Note '  npm uninstall -g @vectorize-io/hindsight-control-plane'
exit 0
