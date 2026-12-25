# Hindsight shared memory for Claude Code, Codex, Hermes and Pi on Windows, without Docker.
# Safe to re-run. Auto-start uses per-user Scheduled Tasks (at logon).
# Usage:  powershell -ExecutionPolicy Bypass -File .\install.ps1 [-DryRun]
#   -DryRun   Check this computer and print what would change. Changes nothing.
# Options are environment variables; README.md has the full list.
[CmdletBinding()]
param([switch]$DryRun)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\common.ps1')

function Env-Or($name, $default) { $v = [Environment]::GetEnvironmentVariable($name); if ($v) { $v } else { $default } }
$DryRun = Test-DryRun $DryRun
$Model     = Env-Or 'HINDSIGHT_MODEL'     ''   # empty = cheapest Codex model on your plan (luna > mini)
$Reasoning = Env-Or 'HINDSIGHT_REASONING' 'low'
$Fallback  = Env-Or 'HINDSIGHT_FALLBACK_MODEL' 'claude-haiku-4-5'   # used via your Claude login while the Codex model is rate-limited; none = off
$Bank      = Env-Or 'HINDSIGHT_BANK'      ''   # empty = keep the bank already configured, else "agents"
$RetainActions = Env-Or 'HINDSIGHT_RETAIN_ACTIONS' ''   # 0 = never send commands and paths; empty = keep the current choice, else 1
$Port      = Env-Or 'HINDSIGHT_PORT'      '8888'
$UiPort    = Env-Or 'HINDSIGHT_UI_PORT'   '9999'
$Ui        = Env-Or 'HINDSIGHT_UI'        '1'
$Agents    = @((Env-Or 'HINDSIGHT_AGENTS' 'claude-code codex hermes pi') -split '\s+' | Where-Object { $_ })
$PiPackage = Env-Or 'HINDSIGHT_PI_PACKAGE' 'git:github.com/cskwork/pi-hindsight-memory'   # loads Hindsight's official Pi adapter

$CodexHomeDir = Join-Path $HomeDir 'codex-home'   # separate ChatGPT login so token refreshes never log out your own Codex
$LogDir       = Join-Path $HomeDir 'logs'
$ApiUrl       = "http://127.0.0.1:$Port"

# 1. Look at the computer. Nothing here changes anything ----------------------
$Problems = New-Object Collections.Generic.List[string]

function Test-Port($value) { $value -match '^[1-9]\d{0,4}$' -and [int]$value -le 65535 }

function Test-Options {
  if (-not (Test-Port $Port))   { $Problems.Add("HINDSIGHT_PORT must be a port number, not '$Port'") }
  if (-not (Test-Port $UiPort)) { $Problems.Add("HINDSIGHT_UI_PORT must be a port number, not '$UiPort'") }
  if ($Port -eq $UiPort) { $Problems.Add('HINDSIGHT_PORT and HINDSIGHT_UI_PORT must differ') }
  if ($Ui -notin '0', '1') { $Problems.Add("HINDSIGHT_UI must be 0 or 1, not '$Ui'") }
  if ($RetainActions -notin '', '0', '1') { $Problems.Add("HINDSIGHT_RETAIN_ACTIONS must be 0 or 1, not '$RetainActions'") }
  if ($Reasoning -notin 'low', 'medium', 'high', 'xhigh') { $Problems.Add("HINDSIGHT_REASONING must be low, medium, high or xhigh, not '$Reasoning'") }
  foreach ($agent in $Agents) {
    if ($agent -notin 'claude-code', 'codex', 'hermes', 'pi') {
      $Problems.Add("HINDSIGHT_AGENTS does not know '$agent'. Use claude-code, codex, hermes or pi")
    }
  }
}

function Test-Tools {
  if (-not (Has uv))    { $Problems.Add('uv is missing. Install it: powershell -c "irm https://astral.sh/uv/install.ps1 | iex"') }
  if (-not (Has codex)) { $Problems.Add('The codex CLI is missing. Install it: npm i -g @openai/codex') }
  if (-not (Has node))  { $Problems.Add('Node.js 18 or newer is missing. Install it: https://nodejs.org'); return }
  $version = node --version
  if ([int]($version -replace '^v(\d+).*', '$1') -lt 18) { $Problems.Add("Node.js 18 or newer is required, found $version") }
  if (-not (Has npx))   { $Problems.Add('npx is missing. It normally comes with Node.js') }
}

function Test-SettingsFiles {
  if (-not (Has node)) { return }
  $files = @()
  if ($Agents -contains 'claude-code') { $files += (Join-Path $HOME '.claude\settings.json'), (Join-Path $HOME '.claude.json') }
  if ($Agents -contains 'codex')  { $files += Join-Path $HOME '.codex\hooks.json' }
  if ($Agents -contains 'pi')     { $files += Join-Path $HOME '.pi\agent\settings.json' }
  if (@($Agents | Where-Object { $_ -ne 'hermes' }).Count) { $files += $CodingConfig }
  if ($Agents -contains 'hermes') { $files += $HermesHindsight }
  foreach ($file in @(node $SettingsCli check @files)) {
    $Problems.Add("$(Tilde $file) is not valid JSON. Fix it first, or its settings could be lost")
  }
}

function Test-PortFree($port, $option) {
  if (-not (Test-Port $port)) { return }
  if (@(Get-PortOwners $port | Where-Object { -not $_.Ours }).Count) {
    $Problems.Add("Port $port is already used by another program. Close it, or choose another port with $option")
  }
}

function Find-HermesPython {
  if ($Agents -notcontains 'hermes' -or -not (Has hermes)) { return '' }
  foreach ($venv in 'venv', '.venv') {
    $python = Join-Path $HOME ".hermes\hermes-agent\$venv\Scripts\python.exe"
    if (Test-Path $python) { return $python }
  }
  return ''
}

function Get-MemoryModel {
  node $SettingsCli pick-model (Join-Path $CodexHomeDir 'models_cache.json') (Join-Path $HOME '.codex\models_cache.json')
}

Test-Options
Test-Tools
Test-SettingsFiles
Test-PortFree $Port 'HINDSIGHT_PORT'
if ($Ui -eq '1') { Test-PortFree $UiPort 'HINDSIGHT_UI_PORT' }

$Coding = @()
if ($Agents -contains 'claude-code' -and (Has claude)) { $Coding += 'claude-code' }
if ($Agents -contains 'codex') { $Coding += 'codex' }
$ConnectPi    = ($Agents -contains 'pi') -and (Has pi)
$HermesPython = Find-HermesPython
$UsesCodingConfig = $Coding.Count -or $ConnectPi
$UseFallback  = $Fallback -ne 'none' -and (Has claude)
$Skipped      = @($Agents | Where-Object {
  ($_ -eq 'claude-code' -and -not (Has claude)) -or ($_ -eq 'pi' -and -not $ConnectPi) -or ($_ -eq 'hermes' -and -not $HermesPython)
})

# 2. Say what will happen -----------------------------------------------------
function Show-ServerPlan {
  $planned = $Model
  if (-not $planned -and (Has node)) { $planned = "$(Get-MemoryModel) (checked again after login)" }
  Say 'What this install sets up'
  Note "Memory server   $ApiUrl, starts at login"
  if ($Ui -eq '1') { Note "Web UI          http://127.0.0.1:$UiPort, starts at login" } else { Note 'Web UI          off' }
  Note "Memory model    $(if ($planned) { $planned } else { 'picked after login' })"
  if ($UseFallback) { Note "Fallback model  $Fallback, only during Codex usage limits" }
  if (Test-Path (Join-Path $CodexHomeDir 'auth.json')) { Note 'ChatGPT login   found' }
  else { Note 'ChatGPT login   needed once, in the browser' }
}

function Show-AgentPlan {
  Say 'Agents to connect'
  if ($Coding -contains 'claude-code') { Note 'Claude Code     hooks, MCP server, skills' }
  if ($Coding -contains 'codex')       { Note 'Codex           hooks, MCP server, skills' }
  if ($ConnectPi)                      { Note "Pi              package $PiPackage" }
  if ($HermesPython) {
    $provider = Get-HermesProvider
    if ($provider -in '', 'hindsight') { Note 'Hermes          memory provider: hindsight' }
    else { Note "Hermes          memory provider: $provider -> hindsight (uninstall undoes this)" }
  }
  if ($Skipped.Count) { Note "Not found       $($Skipped -join ' ')" }
  if ((Has node) -and -not $Problems.Count -and $UsesCodingConfig) {
    Note "Memory bank     $(Use-CodingSettings bank)"
  }
}

# Windows PowerShell 5.1 drops empty arguments, so an unset option travels as quotes.
function Use-CodingSettings($command) {
  $unset = if ($PSVersionTable.PSVersion.Major -lt 7) { '""' } else { '' }
  $bankName = if ($Bank) { $Bank } else { $unset }
  $actions  = if ($RetainActions) { $RetainActions } else { $unset }
  node $SettingsCli $command coding-agent $CodingConfig $ApiUrl $bankName $actions
}

function Show-SendingPlan {
  $actions = 'sent too, with any password in them'
  if ((Has node) -and $UsesCodingConfig -and (Use-CodingSettings actions) -eq 'left out') {
    $actions = 'left out for Claude Code, Codex and Pi'
  }
  Say 'What is sent to make memories'
  Note 'To OpenAI       conversations with your agents, Git commit messages'
  Note "Commands, paths $actions"
  if ($UseFallback) { Note 'To Anthropic    the same, only during Codex usage limits' }
}

# Everything the install writes. A folder ends with a backslash.
function Get-PlannedFiles {
  $skills = 'hindsight-coding-agent\', 'hindsight-coding-agent-setup\'
  if ($Coding -contains 'claude-code') {
    (Join-Path $HOME '.claude\settings.json'), (Join-Path $HOME '.claude.json')
    foreach ($skill in $skills) { Join-Path $HOME ".claude\skills\$skill" }
  }
  if ($Coding -contains 'codex') {
    (Join-Path $HOME '.codex\hooks.json'), (Join-Path $HOME '.codex\config.toml')
    foreach ($skill in $skills) { Join-Path $HOME ".agents\skills\$skill" }
  }
  if ($ConnectPi) {
    Join-Path $HOME '.pi\agent\settings.json'
    if ($PiPackage -like 'git:*') { Join-Path $HOME ".pi\agent\git\$($PiPackage.Substring(4) -replace '/', '\')\" }
    if ($PiPackage -like 'npm:*') { Join-Path $HOME '.pi\agent\npm\' }
  }
  if ($HermesPython) {
    $HermesConfig, $HermesHindsight
    if ((Get-HermesProvider) -ne 'hindsight') { $PreviousHermes }
  }
  if ($UsesCodingConfig) { $CodingConfig, (Join-Path $HomeDir 'coding-agents\'), (Join-Path $HomeDir 'coding-agents-logs\') }
  $RunServer
  if ($Ui -eq '1') { $RunUi }
  "$CodexHomeDir\", "$LogDir\", $BackupLog
  if ($env:HINDSIGHT_BOOTSTRAP -eq '1') { Join-Path $HomeDir 'setup\' }
  if (Test-Path $PostgresDir) { "$Database\" } else { "$PostgresDir\" }
}

function Show-FilePlan {
  # Data of an earlier install is kept as it is, so it is neither new nor replaced.
  $kept = "$CodexHomeDir\", "$LogDir\", $BackupLog, "$Database\", (Join-Path $HomeDir 'coding-agents-logs\')
  $files    = @(Get-PlannedFiles)
  $existing = @($files | Where-Object { Test-Path $_ })
  $changed  = @($existing | Where-Object { $AgentFiles -contains $_ })
  $created  = @($files | Where-Object { $existing -notcontains $_ })
  $replaced = @($existing | Where-Object { $changed -notcontains $_ -and $kept -notcontains $_ })

  Say 'Your settings files that change (each is backed up first)'
  if (-not $changed.Count) { Note 'None' }
  foreach ($file in $changed) { Note (Tilde $file) }
  Say 'New files and folders'
  if (-not $created.Count) { Note 'None' }
  foreach ($file in $created) { Note (Tilde $file) }
  if ($replaced.Count) {
    Say 'Files of an earlier install that are replaced'
    foreach ($file in $replaced) { Note (Tilde $file) }
  }
  Say 'Scheduled Tasks'
  Note $TaskServer
  if ($Ui -eq '1') { Note $TaskUi }
  Say 'Programs installed or updated'
  Note 'uv              hindsight-api, which downloads its models at the first start'
  if ($Ui -eq '1') { Note 'npm             @vectorize-io/hindsight-control-plane' }
  if ($HermesPython) { Note 'Hermes          hindsight-client in the Python that Hermes uses' }
}

# 3. Install ------------------------------------------------------------------
function Quote($text) { "'" + ($text -replace "'", "''") + "'" }

# With a byte order mark, so PowerShell 5.1 reads a user folder with non-English letters correctly.
function Write-Script($path, $lines) { [IO.File]::WriteAllText($path, ($lines -join "`r`n") + "`r`n", (New-Object Text.UTF8Encoding $true)) }

function Install-Server {
  Say 'Installing hindsight-api (uv tool)'
  uv tool install --upgrade hindsight-api | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'uv tool install hindsight-api failed' }
  $exe = Join-Path "$(uv tool dir --bin)".Trim() 'hindsight-api.exe'
  if (-not (Test-Path $exe)) { throw "hindsight-api not found at $exe" }
  return $exe
}

function Connect-ChatGpt {
  New-Item -ItemType Directory -Force -Path $LogDir, $CodexHomeDir | Out-Null
  $env:CODEX_HOME = $CodexHomeDir
  try {
    if (Test-Run { codex login status }) { return }
    Say 'The memory server needs its own ChatGPT login (one time)'
    if (-not [Environment]::UserInteractive -or [Console]::IsInputRedirected) {
      throw "No interactive console. Run this yourself, then run the install again:  `$env:CODEX_HOME=$(Quote $CodexHomeDir); codex login; Remove-Item Env:CODEX_HOME"
    }
    codex login | Out-Host
    if (-not (Test-Run { codex login status })) { throw 'ChatGPT login did not complete' }
  } finally { Remove-Item Env:CODEX_HOME -ErrorAction SilentlyContinue }
}

function Write-ServerScript($exe) {
  Say "Writing server config ($Model, reasoning=$Reasoning)"
  $lines = @(
    "`$env:HINDSIGHT_API_HOST = '127.0.0.1'"
    "`$env:HINDSIGHT_API_PORT = '$Port'"
    "`$env:HINDSIGHT_API_LLM_PROVIDER = 'openai-codex'"
    "`$env:HINDSIGHT_API_LLM_MODEL = $(Quote $Model)"
    "`$env:HINDSIGHT_API_LLM_REASONING_EFFORT = '$Reasoning'"
    "`$env:CODEX_HOME = $(Quote $CodexHomeDir)"
  )
  # Every call tries the Codex model first, so memory returns to it as soon as its quota resets.
  # MAX_THINKING_TOKENS=0 turns off extended thinking in the claude CLI the fallback spawns.
  if ($UseFallback) {
    $lines += @(
      "`$env:HINDSIGHT_API_LLM_STRATEGY = '{`"mode`":`"failover`"}'"
      "`$env:HINDSIGHT_API_LLM_1_PROVIDER = 'claude-code'"
      "`$env:HINDSIGHT_API_LLM_1_MODEL = $(Quote $Fallback)"
      "`$env:MAX_THINKING_TOKENS = '0'"
    )
  }
  $lines += "`$env:PYTHONIOENCODING = 'utf-8'"
  $lines += "& $(Quote $exe) *>> $(Quote (Join-Path $LogDir 'server.log'))"
  Write-Script $RunServer $lines
}

function Install-Ui {
  Say 'Installing web UI (@vectorize-io/hindsight-control-plane)'
  npm install -g @vectorize-io/hindsight-control-plane | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'The web UI could not be installed. To install without it, set HINDSIGHT_UI=0' }
  $command = Join-Path "$(npm prefix -g)".Trim() 'hindsight-control-plane.cmd'
  if (-not (Test-Path $command)) { throw "hindsight-control-plane not found at $command" }
  Write-Script $RunUi @("& $(Quote $command) -H 127.0.0.1 -p $UiPort -a $ApiUrl *>> $(Quote (Join-Path $LogDir 'ui.log'))")
}

# Runs a script at logon and restarts it on failure.
function Register-Logon($name, $script, $port) {
  Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
  Stop-HindsightPort $port
  $action   = New-ScheduledTaskAction -Execute 'powershell.exe' `
                -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`""
  $trigger  = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
  $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
                -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1)
  Register-ScheduledTask -TaskName $name -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
  Start-ScheduledTask -TaskName $name
}

function Wait-Server {
  Say 'Waiting for the server (first start downloads local embedding models)'
  for ($i = 0; $i -lt 180; $i++) {
    try { Invoke-RestMethod "$ApiUrl/health" -TimeoutSec 3 | Out-Null; return } catch { Start-Sleep 2 }
  }
  throw "The server did not start. An unavailable model ($Model) also stops it. Log: $LogDir\server.log"
}

function Connect-CodingAgents {
  Say "Connecting: $($Coding -join ' ')"
  npx -y @vectorize-io/hindsight-coding-agents install @Coding --server self-hosted --api-url $ApiUrl | Out-Host
  if ($LASTEXITCODE -ne 0) { throw 'hindsight-coding-agents install failed' }
}

# Pi loads the adapter through a Pi package rather than an absolute path in its
# settings.json, so a settings file kept in git stays portable across machines.
function Connect-Pi {
  Say 'Connecting: pi'
  # Stage the runtime (dist\pi.js) when no Claude Code / Codex install above did.
  if (-not (Test-Path (Join-Path $HomeDir 'coding-agents\dist\pi.js'))) {
    npx -y @vectorize-io/hindsight-coding-agents update | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'hindsight-coding-agents update failed' }
  }
  pi install $PiPackage | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "pi install $PiPackage failed" }
  Note "$PiPackage installed"
}

function Connect-Hermes {
  Say 'Connecting: hermes'
  uv pip install --quiet --python $HermesPython 'hindsight-client>=0.6.1' | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'hindsight-client could not be installed for Hermes' }
  $previous = Get-HermesProvider
  if ($previous -ne 'hindsight') { Set-Content -Path $PreviousHermes -Value $previous -Encoding Ascii }
  $used = node $SettingsCli merge hermes $HermesHindsight $ApiUrl $Bank
  if ($LASTEXITCODE -ne 0) { throw "Could not write $HermesHindsight" }
  hermes config set memory.provider hindsight | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'hermes config set memory.provider failed' }
  return $used
}

# Stores one sentence and asks for it back. The model decides what is worth remembering, so retry.
function Test-Memory {
  Say "Smoke test: retain + recall through $Model"
  $url    = "$ApiUrl/v1/default/banks/install-check-$([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())"
  $retain = @{ items = @(@{ content = 'Dana, the backend lead, said she always prefers PostgreSQL over MySQL for new services.' }); async = $false } | ConvertTo-Json -Depth 5
  $recall = @{ query = 'Which database does Dana prefer?'; types = $null } | ConvertTo-Json
  $recalled = $false
  for ($i = 0; $i -lt 3 -and -not $recalled; $i++) {
    try { Invoke-RestMethod -Method Post "$url/memories" -ContentType 'application/json' -Body $retain | Out-Null }
    catch { throw "Saving a memory failed: the login or the model $Model is not usable. Try another with `$env:HINDSIGHT_MODEL. Log: $LogDir\server.log" }
    $answer = Invoke-RestMethod -Method Post "$url/memories/recall" -ContentType 'application/json' -Body $recall
    $recalled = ($answer | ConvertTo-Json -Depth 10) -match 'postgres'
  }
  try { Invoke-RestMethod -Method Delete $url | Out-Null } catch {}
  if (-not $recalled) { throw "The stored fact did not come back. Log: $LogDir\server.log" }
}

Show-ServerPlan
Show-AgentPlan
Show-SendingPlan
Show-FilePlan
if ($Problems.Count) {
  Write-Host "`nNothing was changed. Fix this first:" -ForegroundColor Red
  foreach ($problem in $Problems) { Write-Host "   - $problem" -ForegroundColor Red }
  exit 1
}
if ($DryRun) { Say 'Dry run finished. Nothing was changed.'; exit 0 }

$BackupStamp = ''
try {
  Say 'Backing up settings'
  $BackupStamp = Backup-All 'before install'
  Connect-ChatGpt   # first, because it is the only step that needs a person
  $serverExe = Install-Server
  if (-not $Model) { $Model = Get-MemoryModel }
  Write-ServerScript $serverExe
  if ($Ui -eq '1') { Install-Ui }

  Say 'Registering auto-start tasks'
  Register-Logon $TaskServer $RunServer $Port
  if ($Ui -eq '1') { Register-Logon $TaskUi $RunUi $UiPort }
  elseif (-not (Remove-Service $TaskUi $UiPort)) { Note 'The web UI from an earlier install could not be stopped' }
  Wait-Server

  $usedBank = ''
  # Before the hooks exist, so that the first conversation already follows these settings.
  # The upstream installer keeps what it finds in this file.
  if ($UsesCodingConfig) {
    $usedBank = Use-CodingSettings merge
    if ($LASTEXITCODE -ne 0) { throw "Could not write $CodingConfig" }
  }
  if ($Coding.Count) { Connect-CodingAgents }
  if ($ConnectPi) { Connect-Pi }
  if ($HermesPython) { $hermesBank = Connect-Hermes; if (-not $usedBank) { $usedBank = $hermesBank } }
  if ($Skipped.Count) { Note "Not found, skipped: $($Skipped -join ' ')" }
  Test-Memory
} catch {
  Write-Host "`nERROR: $($_.Exception.Message)" -ForegroundColor Red
  Write-Host "`nThe install stopped before it finished. Fix the error and run it again, or undo it:"
  Write-Host "   powershell -ExecutionPolicy Bypass -File $(Join-Path $PSScriptRoot 'uninstall.ps1')"
  if ($BackupStamp) {
    Write-Host "Settings from before this run:"
    Write-Host "   powershell -ExecutionPolicy Bypass -File $(Join-Path $PSScriptRoot 'restore.ps1') $BackupStamp"
  }
  exit 1
}

Say "Done. Server: $ApiUrl  bank: $usedBank  model: $Model ($Reasoning)"
if ($UseFallback) { Note "Fallback: $Fallback while $Model is rate-limited" }
if ($Ui -eq '1') { Note "Web UI: http://127.0.0.1:$UiPort" }
Note 'Start a NEW Claude Code / Codex / Pi session (and restart Hermes if it runs as a service).'
exit 0
