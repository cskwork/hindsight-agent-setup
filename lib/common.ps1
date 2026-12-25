# Shared by install.ps1, uninstall.ps1 and restore.ps1. Dot-sourced, never run.
# Keep every .ps1 file ASCII: Windows PowerShell 5.1 reads a file without a byte order mark in the
# system code page, where a long dash can end a string early.

$HomeDir         = Join-Path $HOME '.hindsight'
$SettingsCli     = Join-Path $PSScriptRoot 'settings-cli.mjs'
$RunServer       = Join-Path $HomeDir 'run-server.ps1'
$RunUi           = Join-Path $HomeDir 'run-ui.ps1'
$TaskServer      = 'Hindsight Server'
$TaskUi          = 'Hindsight UI'
$BackupMark      = 'bak-hindsight'
$BackupLog       = Join-Path $HomeDir 'backups.log'
$PreviousHermes  = Join-Path $HomeDir 'hermes-previous-provider'
$HermesConfig    = Join-Path $HOME '.hermes\config.yaml'
$HermesHindsight = Join-Path $HOME '.hermes\hindsight\config.json'
$CodingConfig    = Join-Path $HomeDir 'coding-agent.json'
$PostgresDir     = Join-Path $HOME '.pg0'
$Database        = Join-Path $PostgresDir 'instances\hindsight'

# Every settings file the installer, or a tool it calls, can change.
$AgentFiles = @(
  (Join-Path $HOME '.claude\settings.json'),
  (Join-Path $HOME '.claude.json'),
  (Join-Path $HOME '.codex\config.toml'),
  (Join-Path $HOME '.codex\hooks.json'),
  (Join-Path $HOME '.pi\agent\settings.json'),
  $HermesConfig,
  $HermesHindsight,
  $CodingConfig,
  $RunServer
)

function Say($message)  { Write-Host "`n==> $message" }
function Note($message) { Write-Host "   $message" }
function Has($command)  { [bool](Get-Command $command -ErrorAction SilentlyContinue) }

# Whether to only preview. A typo in HINDSIGHT_DRY_RUN must never turn a preview into a real run.
function Test-DryRun([bool]$switch) {
  if ("$env:HINDSIGHT_DRY_RUN" -notin '', '0', '1') {
    Write-Host "`nERROR: HINDSIGHT_DRY_RUN must be 0 or 1, not '$env:HINDSIGHT_DRY_RUN'. Nothing was changed." -ForegroundColor Red
    exit 1
  }
  return $switch -or $env:HINDSIGHT_DRY_RUN -eq '1'
}

function Tilde([string]$path) { if ($path.StartsWith($HOME)) { '~' + $path.Substring($HOME.Length) } else { $path } }

# Runs a program without its output and returns whether it worked. In PowerShell 5.1 a program that
# writes to a redirected error stream would otherwise stop the script under 'Stop'.
function Test-Run([scriptblock]$command) {
  $ErrorActionPreference = 'Continue'
  & $command *> $null
  return $LASTEXITCODE -eq 0
}

function Get-BackedUpFiles($stamp) { @($AgentFiles | Where-Object { Test-Path "$_.$BackupMark-$stamp" }) }

# Copies every existing settings file to <file>.bak-hindsight-<stamp> and returns the stamp.
function Backup-All($reason) {
  $stamp = Get-Date -Format yyyyMMddHHmmss
  while ((Get-BackedUpFiles $stamp).Count) { Start-Sleep 1; $stamp = Get-Date -Format yyyyMMddHHmmss }
  $existing = @($AgentFiles | Where-Object { Test-Path $_ })
  if (-not $existing.Count) { Note 'No settings files exist yet, so there is nothing to back up'; return '' }
  foreach ($file in $existing) { Copy-Item $file "$file.$BackupMark-$stamp" -ErrorAction Stop }
  New-Item -ItemType Directory -Force -Path $HomeDir | Out-Null
  Add-Content -Path $BackupLog -Value "$stamp $reason" -Encoding Ascii
  Note "Saved next to each file as *.$BackupMark-$stamp"
  return $stamp
}

# Hermes' active memory provider, read without starting Hermes.
function Get-HermesProvider {
  if (-not (Test-Path $HermesConfig)) { return '' }
  $inside = $false
  foreach ($line in Get-Content $HermesConfig) {
    if ($line -match '^[^\s#]') { $inside = $line -match '^memory:' }
    if ($inside -and $line -match '^\s+provider:\s*([^#]*)') { return $Matches[1].Trim().Trim("'", '"') }
  }
  return ''
}

# Processes that listen on a port, split by whether they belong to Hindsight.
function Get-PortOwners($port) {
  Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue |
    Select-Object -ExpandProperty OwningProcess -Unique |
    ForEach-Object {
      $process = Get-CimInstance Win32_Process -Filter "ProcessId = $_" -ErrorAction SilentlyContinue
      [pscustomobject]@{ Id = $_; Ours = [bool]($process.CommandLine -match 'hindsight') }
    }
}

# Stops the Hindsight process on a port. Another program that uses the port is left alone.
function Stop-HindsightPort($port) {
  foreach ($owner in @(Get-PortOwners $port)) {
    if ($owner.Ours) { Stop-Process -Id $owner.Id -Force -ErrorAction SilentlyContinue }
  }
}

function Test-Task($name) { [bool](Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue) }

function Remove-Service($name, $port) {
  if (Test-Task $name) {
    Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction SilentlyContinue
  }
  Stop-HindsightPort $port
  return -not (Test-Task $name)
}
