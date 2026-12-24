[CmdletBinding()]
param(
    [string]$Workspace = '',
    [string]$Model = 'coder',
    [string]$EditorModel = '',
    [string]$WeakModel = 'groq-gpt-oss-20b',
    [ValidateSet('code', 'plan', 'ask')]
    [string]$Mode = 'code',
    [int]$Port = 4000,
    [switch]$AutoFiles,
    [switch]$Machine,
    [string]$MachineRoot = 'C:\',
    [switch]$AutoYes,
    [switch]$AutoCommits,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$AiderArgs
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
try { $Host.UI.RawUI.WindowTitle = 'Aider + LiteLLM Router' } catch {}
$envFile = Join-Path $root '.env'

function Show-ErrorBox {
    param([string]$Message)
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show($Message, 'Aider Launcher', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
    } catch {
        Write-Error $Message
    }
}

function Test-RouterPort {
    param([int]$PortNumber)
    $ok = $false
    try {
        $tcp = New-Object System.Net.Sockets.TcpClient
        $ar = $tcp.BeginConnect('127.0.0.1', $PortNumber, $null, $null)
        if ($ar.AsyncWaitHandle.WaitOne(500, $false) -and $tcp.Connected) { $ok = $true }
        $tcp.Close()
    } catch { $ok = $false }
    return $ok
}

if (-not (Test-Path -LiteralPath $envFile)) {
    Show-ErrorBox "Missing .env file: $envFile"
    exit 1
}

# Choose project folder if not passed explicitly.
# Machine mode always uses MachineRoot and skips the folder dialog.
if ($Machine) {
    if (-not $MachineRoot) { $MachineRoot = 'C:\' }
    $Workspace = [IO.Path]::GetFullPath($MachineRoot)
    if (-not (Test-Path -LiteralPath $Workspace)) {
        Show-ErrorBox "Machine root does not exist: $Workspace"
        exit 1
    }
    Write-Host "Machine mode: Aider works in $Workspace (no git, no repo map, full machine access)." -ForegroundColor Yellow
    if ($AutoYes) {
        Write-Host "AUTO-YES: suggested shell commands will run without confirmation." -ForegroundColor Yellow
    }
} elseif (-not $Workspace) {
    Add-Type -AssemblyName System.Windows.Forms
    $lastFile = Join-Path $env:APPDATA 'aider-router-last-workspace.txt'
    $initial = 'C:\Users\Work\aider-workspace'
    if (Test-Path -LiteralPath $lastFile) {
        $saved = (Get-Content -LiteralPath $lastFile -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($saved) { $saved = $saved.Trim() }
        if ($saved -and (Test-Path -LiteralPath $saved)) { $initial = $saved }
    }
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = 'Select the project folder for Aider'
    $dialog.ShowNewFolderButton = $true
    $dialog.SelectedPath = $initial
    $result = $dialog.ShowDialog()
    if ($result -ne [System.Windows.Forms.DialogResult]::OK) { exit 0 }
    $Workspace = $dialog.SelectedPath
    try { Set-Content -LiteralPath $lastFile -Value $Workspace -Encoding ASCII } catch {}
}

$Workspace = [IO.Path]::GetFullPath($Workspace)
if (-not (Test-Path -LiteralPath $Workspace)) {
    try { New-Item -ItemType Directory -Path $Workspace | Out-Null } catch {
        Show-ErrorBox "Cannot create folder: $Workspace"
        exit 1
    }
}

if (-not (Test-RouterPort -PortNumber $Port)) {
    Write-Host "Starting LiteLLM router on port $Port (first start may take 1-2 minutes)..."
    $startRouter = Join-Path $root 'start-router.ps1'
    $routerOut = Join-Path $root 'router.out.log'
    $routerErr = Join-Path $root 'router.err.log'
    $routerArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $startRouter + '"'), '-Port', $Port)
    $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $routerArgs -WindowStyle Hidden -RedirectStandardOutput $routerOut -RedirectStandardError $routerErr -PassThru

    $ready = $false
    $deadline = (Get-Date).AddSeconds(180)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 750
        if (Test-RouterPort -PortNumber $Port) { $ready = $true; break }
        if ($proc.HasExited) { break }
    }

    if (-not $ready) {
        $detail = ''
        if (Test-Path -LiteralPath $routerErr) {
            $tail = Get-Content -LiteralPath $routerErr -Tail 8 -ErrorAction SilentlyContinue
            if ($tail) { $detail = "`n`n" + ($tail -join "`n") }
        }
        Show-ErrorBox "Router did not start on 127.0.0.1:$Port within 180 seconds. Run start-router.ps1 manually to see the error. Logs: $routerOut and $routerErr$detail"
        exit 1
    }
    Start-Sleep -Milliseconds 600
    Write-Host "Router is ready: http://127.0.0.1:$Port"
} else {
    Write-Host "Router is already running on 127.0.0.1:$Port"
}

$startAider = Join-Path $root 'start-aider.ps1'
try {
    $launchParams = @{
        Workspace = $Workspace
        Model = $Model
        EditorModel = $EditorModel
        WeakModel = $WeakModel
        Mode = $Mode
        Port = $Port
        AutoFiles = $AutoFiles
        Machine = $Machine
        MachineRoot = $MachineRoot
        AutoYes = $AutoYes
        AutoCommits = $AutoCommits
    }
    if ($AiderArgs -and $AiderArgs.Count -gt 0) {
        $launchParams['AiderArgs'] = $AiderArgs
    }
    & $startAider @launchParams
} catch {
    Write-Host ''
    Write-Host "Aider exited with an error:" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Read-Host "Press Enter to close" | Out-Null
    exit 1
}
