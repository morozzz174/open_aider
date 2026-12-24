[CmdletBinding()]
param(
    [string]$Workspace = 'C:\Users\Work\aider-workspace',
    [string]$Model = 'coder',
    [int]$Port = 4000,
    [switch]$NoGitInit,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$AiderArgs
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$envFile = Join-Path $root '.env'

if (-not (Test-Path -LiteralPath $envFile)) {
    Write-Error "Missing .env file: $envFile"
    exit 1
}

Get-Content -LiteralPath $envFile -Encoding UTF8 | ForEach-Object {
    $line = $_.Trim()
    if (-not $line -or $line.StartsWith('#')) { return }
    $idx = $line.IndexOf('=')
    if ($idx -lt 1) { return }
    $name = $line.Substring(0, $idx).Trim()
    $value = $line.Substring($idx + 1).Trim()
    if ($value.Length -ge 2 -and (($value.StartsWith('"') -and $value.EndsWith('"')) -or ($value.StartsWith("'") -and $value.EndsWith("'")))) {
        $value = $value.Substring(1, $value.Length - 2)
    }
    [Environment]::SetEnvironmentVariable($name, $value, 'Process')
}

if (-not $env:LITELLM_MASTER_KEY) {
    Write-Error "LITELLM_MASTER_KEY is not set in .env"
    exit 1
}

# Check that the router is running
$routerOk = $false
try {
    $tcp = New-Object System.Net.Sockets.TcpClient
    $ar = $tcp.BeginConnect('127.0.0.1', $Port, $null, $null)
    if ($ar.AsyncWaitHandle.WaitOne(500, $false) -and $tcp.Connected) { $routerOk = $true }
    $tcp.Close()
} catch { $routerOk = $false }

if (-not $routerOk) {
    Write-Error "Router is not reachable on 127.0.0.1:$Port. Start it first in another window: .\start-router.ps1"
    exit 1
}

if (-not (Test-Path -LiteralPath $Workspace)) {
    New-Item -ItemType Directory -Path $Workspace | Out-Null
    Write-Host "Created workspace folder: $Workspace"
}

if (-not $NoGitInit) {
    $isRepo = $false
    try {
        & git -C $Workspace rev-parse --is-inside-work-tree 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) { $isRepo = $true }
    } catch { $isRepo = $false }
    if (-not $isRepo) {
        & git -C $Workspace init -q
        Write-Host "Initialized git repository in $Workspace (required by Aider)"
    }
}

# Local router traffic must not go through the system proxy
$env:NO_PROXY = '127.0.0.1,localhost'
$env:no_proxy = $env:NO_PROXY

$base = "http://127.0.0.1:$Port/v1"
$env:OPENAI_API_BASE = $base
$env:OPENAI_API_KEY = $env:LITELLM_MASTER_KEY

$aider = Join-Path $root 'aider-venv\Scripts\aider.exe'
if (-not (Test-Path -LiteralPath $aider)) {
    Write-Error "Missing $aider. Install aider-chat as described in README."
    exit 1
}

$aiderParams = @(
    '--model', "openai/$Model",
    '--openai-api-base', $base,
    '--openai-api-key', $env:LITELLM_MASTER_KEY,
    '--edit-format', 'diff',
    '--no-show-model-warnings',
    '--no-check-update',
    '--no-auto-commits'
)

if ($AiderArgs -and $AiderArgs.Count -gt 0) {
    $aiderParams += $AiderArgs
}

Write-Host "Aider: model openai/$Model -> $base, workspace $Workspace"
Push-Location -LiteralPath $Workspace
try {
    & $aider @aiderParams
} finally {
    Pop-Location
}
