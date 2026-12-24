[CmdletBinding()]
param(
    [switch]$Admin,
    [switch]$AutoYes,
    [ValidateSet('code', 'plan', 'ask')]
    [string]$Mode = 'code',
    [string]$Model = 'coder',
    [string]$MachineRoot = 'C:\',
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$AiderArgs
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

function Test-IsAdmin {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

if ($Admin -and -not (Test-IsAdmin)) {
    $scriptPath = $PSCommandPath
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $reArgs = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA',
        '-File', ('"' + $scriptPath + '"'),
        '-Admin', '-Mode', $Mode, '-Model', $Model, '-MachineRoot', ('"' + $MachineRoot + '"')
    )
    if ($AutoYes) { $reArgs += '-AutoYes' }
    try {
        Start-Process -FilePath $ps -Verb RunAs -ArgumentList $reArgs | Out-Null
    } catch {
        Write-Error ("Cannot elevate Aider machine launcher: " + $_.Exception.Message)
        exit 1
    }
    exit 0
}

$launch = Join-Path $root 'launch-aider.ps1'
if (-not (Test-Path -LiteralPath $launch)) {
    Write-Error "Missing $launch"
    exit 1
}

if ((Test-IsAdmin) -or $Admin) {
    Write-Host "Aider machine launcher: elevated (Administrator)." -ForegroundColor Yellow
} else {
    Write-Host "Aider machine launcher: current user rights. Use -Admin for system-wide installs." -ForegroundColor Yellow
}

$launchArgs = @{
    Machine = $true
    MachineRoot = $MachineRoot
    Mode = $Mode
    Model = $Model
    AutoYes = [bool]$AutoYes
}
if ($AiderArgs -and $AiderArgs.Count -gt 0) {
    $launchArgs['AiderArgs'] = $AiderArgs
}
& $launch @launchArgs
