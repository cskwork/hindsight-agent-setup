# One-line install (Windows PowerShell):
#   irm https://raw.githubusercontent.com/cskwork/hindsight-agent-setup/main/bootstrap.ps1 | iex
# See what would change first:
#   $env:HINDSIGHT_DRY_RUN='1'; irm https://raw.githubusercontent.com/cskwork/hindsight-agent-setup/main/bootstrap.ps1 | iex; Remove-Item Env:HINDSIGHT_DRY_RUN
# Downloads the latest scripts into ~\.hindsight\setup and runs install.ps1. No git needed.
# A dry run uses a temporary folder instead and removes it.
$ErrorActionPreference = 'Stop'
if ("$env:HINDSIGHT_DRY_RUN" -notin '', '0', '1') { throw "HINDSIGHT_DRY_RUN must be 0 or 1, not '$env:HINDSIGHT_DRY_RUN'. Nothing was changed." }
$repo = 'cskwork/hindsight-agent-setup'
$temp = [IO.Path]::GetTempPath()
$zip  = Join-Path $temp 'hindsight-agent-setup.zip'
$tmp  = Join-Path $temp 'hindsight-agent-setup'

if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
Invoke-WebRequest "https://github.com/$repo/archive/refs/heads/main.zip" -OutFile $zip -UseBasicParsing
try {
  Expand-Archive $zip -DestinationPath $tmp -Force
  $setup = Join-Path $tmp 'hindsight-agent-setup-main'
  if ($env:HINDSIGHT_DRY_RUN -ne '1') {
    $dest = Join-Path $HOME '.hindsight\setup'
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    Copy-Item (Join-Path $setup '*') $dest -Recurse -Force
    $setup = $dest
  }
  $env:HINDSIGHT_BOOTSTRAP = '1'
  & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $setup 'install.ps1')
} finally {
  Remove-Item Env:HINDSIGHT_BOOTSTRAP -ErrorAction SilentlyContinue
  Remove-Item $zip, $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
