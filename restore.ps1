# Lists the settings backups made by install.ps1 and uninstall.ps1, and puts one back.
# Usage:  powershell -ExecutionPolicy Bypass -File .\restore.ps1                       List the backups.
#         powershell -ExecutionPolicy Bypass -File .\restore.ps1 <backup> [-DryRun]    Put one back.
# Whole files are replaced, so later edits to them are undone too. The current files are backed up first.
[CmdletBinding()]
param([Parameter(Position = 0)][string]$Backup, [switch]$DryRun)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\common.ps1')
$DryRun = Test-DryRun $DryRun

function Show-Backups {
  $stamps = @($AgentFiles | ForEach-Object { Get-Item "$_.$BackupMark-*" -Force -ErrorAction SilentlyContinue } |
    ForEach-Object { ($_.Name -split "$BackupMark-")[-1] } | Sort-Object -Descending -Unique)
  if (-not $stamps.Count) { Say 'No backups yet. The installer makes one before it changes a settings file.'; return }
  $reasons = @{}
  if (Test-Path $BackupLog) {
    foreach ($line in Get-Content $BackupLog) { $stamp, $reason = $line -split ' ', 2; $reasons[$stamp] = $reason }
  }
  Say 'Backups, newest first'
  foreach ($stamp in $stamps) {
    $reason = if ($reasons[$stamp]) { $reasons[$stamp] } else { 'made by an earlier version' }
    Note "$stamp   $((Get-BackedUpFiles $stamp).Count) files   $reason"
  }
}

if (-not $Backup) { Show-Backups; exit 0 }

$files = if ($Backup -match '^\d{14}$') { @(Get-BackedUpFiles $Backup) } else { @() }
if (-not $files.Count) {
  Write-Host "`nERROR: '$Backup' is not a backup. Run restore.ps1 without arguments to list them" -ForegroundColor Red
  exit 1
}

$changed = @()
Say "Backup $Backup"
foreach ($file in $files) {
  $same = (Test-Path $file) -and (Get-FileHash $file).Hash -eq (Get-FileHash "$file.$BackupMark-$Backup").Hash
  if ($same) { Note "same      $(Tilde $file)" } else { Note "replace   $(Tilde $file)"; $changed += $file }
}
if (-not $changed.Count) { Say 'Every file already matches this backup.'; exit 0 }
if ($DryRun) { Say 'Dry run finished. Nothing was changed.'; exit 0 }

Say 'Backing up the current files'
$null = Backup-All 'before restore'
foreach ($file in $changed) { Copy-Item "$file.$BackupMark-$Backup" $file -Force }
Say "Restored $($changed.Count) files. Start new agent sessions to use them."
exit 0
