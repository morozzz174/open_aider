[CmdletBinding()]
param(
    [string]$Workspace = 'C:\Users\Work\aider-workspace',
    [string]$Model = 'coder',
    [string]$EditorModel = '',
    [string]$WeakModel = 'groq-gpt-oss-20b',
    [ValidateSet('code', 'plan', 'ask')]
    [string]$Mode = 'code',
    [int]$Port = 4000,
    [switch]$NoGitInit,
    [switch]$NoAutoFiles,
    [switch]$AutoFiles,
    [switch]$AutoFilesReadOnly,
    [int]$MaxAutoFiles = 60,
    [int]$MaxFileKB = 200,
    [switch]$Machine,
    [string]$MachineRoot = 'C:\',
    [switch]$AutoYes,
    [switch]$AutoCommits,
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

if ($Machine) {
    if (-not $MachineRoot) { $MachineRoot = 'C:\' }
    $Workspace = [IO.Path]::GetFullPath($MachineRoot)
    if (-not (Test-Path -LiteralPath $Workspace)) {
        Write-Error "Machine root does not exist: $Workspace"
        exit 1
    }
    $NoGitInit = $true
} elseif (-not (Test-Path -LiteralPath $Workspace)) {
    New-Item -ItemType Directory -Path $Workspace | Out-Null
    Write-Host "Created workspace folder: $Workspace"
}

if (-not $Machine -and -not $NoGitInit) {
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

function Get-AutoProjectFiles {
    param(
        [string]$Root,
        [int]$MaxKB
    )

    $excludeDirs = @(
        '.git', '.hg', '.svn', 'node_modules', '.venv', 'venv', 'env',
        '__pycache__', '.mypy_cache', '.pytest_cache', '.ruff_cache', '.tox',
        'dist', 'build', 'target', '.next', '.nuxt', '.cache', '.idea', '.vs',
        'vendor', 'coverage', '.tiktoken-cache', 'aider-venv', '.gradle',
        '.svelte-kit', '.parcel-cache', '.turbo'
    )
    $allowedExt = @(
        '.py', '.pyi', '.js', '.mjs', '.cjs', '.jsx', '.ts', '.tsx', '.json', '.jsonc',
        '.md', '.mdx', '.txt', '.rst', '.yml', '.yaml', '.toml', '.ini', '.cfg', '.conf',
        '.html', '.htm', '.css', '.scss', '.sass', '.less', '.vue', '.svelte', '.astro',
        '.sh', '.bash', '.zsh', '.ps1', '.psm1', '.bat', '.cmd', '.c', '.h', '.cc',
        '.cpp', '.cxx', '.hpp', '.hh', '.cs', '.csproj', '.sln', '.java', '.kt', '.kts',
        '.groovy', '.scala', '.go', '.mod', '.rs', '.rb', '.php', '.lua', '.pl', '.r',
        '.sql', '.graphql', '.gql', '.proto', '.xml', '.csv', '.tsv', '.properties',
        '.gradle', '.tf', '.hcl'
    )
    $allowedNames = @(
        'dockerfile', 'makefile', 'justfile', 'procfile', 'gemfile', 'rakefile',
        'cmakelists.txt', 'requirements.txt', 'pipfile', '.gitignore', '.gitattributes',
        '.dockerignore', '.editorconfig', '.env.example'
    )
    $excludeNames = @(
        '.env', 'package-lock.json', 'yarn.lock', 'pnpm-lock.yaml', 'cargo.lock',
        'poetry.lock', 'uv.lock', 'composer.lock', 'gemfile.lock', 'go.sum',
        'agents.md', '.aider.conf.yml', '.aiderignore'
    )

    $maxBytes = [int64]$MaxKB * 1024
    $rootFull = [IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
    $result = New-Object System.Collections.Generic.List[System.IO.FileInfo]
    $stack = New-Object System.Collections.Stack
    $stack.Push((New-Object System.IO.DirectoryInfo($rootFull)))

    while ($stack.Count -gt 0) {
        $dir = $stack.Pop()
        $children = $null
        try { $children = $dir.GetFileSystemInfos() } catch { continue }
        foreach ($item in $children) {
            $nameLower = $item.Name.ToLowerInvariant()
            if ($item -is [System.IO.DirectoryInfo]) {
                if ($excludeDirs -contains $nameLower) { continue }
                if ($nameLower -like '.aider*') { continue }
                $stack.Push($item)
                continue
            }
            if (-not ($item -is [System.IO.FileInfo])) { continue }
            if ($item.Length -gt $maxBytes) { continue }
            if ($nameLower -like '.aider*') { continue }
            if ($excludeNames -contains $nameLower) { continue }
            if ($nameLower -like '*.lock' -or $nameLower -like '*.min.js' -or $nameLower -like '*.map') { continue }
            if ($nameLower -match '(^id_rsa|secret|credential|\.pem$|\.key$|\.p12$|\.pfx$|\.log$)') { continue }
            if ($nameLower -like '.env.*' -and $nameLower -ne '.env.example') { continue }
            $ext = [IO.Path]::GetExtension($nameLower)
            if (-not ($allowedExt -contains $ext -or $allowedNames -contains $nameLower)) { continue }
            $result.Add($item)
        }
    }

    return @($result | Sort-Object FullName)
}

$aiderParams = @(
    '--model', "openai/$Model",
    '--openai-api-base', $base,
    '--openai-api-key', $env:LITELLM_MASTER_KEY,
    '--no-show-model-warnings',
    '--no-check-update',
    '--restore-chat-history',
    '--dark-mode',
    '--pretty',
    '--notifications'
)

if ($AutoCommits -and -not $Machine) {
    $aiderParams += @('--auto-commits', '--no-dirty-commits')
} else {
    $aiderParams += '--no-auto-commits'
}

if ($WeakModel) {
    $aiderParams += @('--weak-model', "openai/$WeakModel")
}

if ($Mode -eq 'plan') {
    $editor = if ($EditorModel) { $EditorModel } else { $Model }
    $aiderParams += @('--architect', '--editor-model', "openai/$editor", '--editor-edit-format', 'diff')
} elseif ($Mode -eq 'ask') {
    $aiderParams += @('--chat-mode', 'ask')
} else {
    $aiderParams += @('--edit-format', 'diff')
}

if ($AutoYes) {
    $aiderParams += '--yes-always'
}

if ($Machine) {
    $machinePrompt = Join-Path $root 'AGENTS.machine.md'
    $stateDir = Join-Path $env:LOCALAPPDATA 'AiderMachine'
    try {
        New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
    } catch {
        Write-Warning "Cannot create Aider machine state dir: $stateDir"
    }
    $aiderParams += @(
        '--no-git',
        '--map-tokens', '0',
        '--chat-history-file', (Join-Path $stateDir 'chat-history.md'),
        '--input-history-file', (Join-Path $stateDir 'input.history')
    )
    if (Test-Path -LiteralPath $machinePrompt) {
        $aiderParams += @('--read', $machinePrompt)
    }
    Write-Host "Aider MACHINE mode: root $Workspace (cwd), no git, no repo map, full shell/file access."
    if ($AutoYes) {
        Write-Host "AUTO-YES is ON: suggested shell commands and confirmations run without asking." -ForegroundColor Yellow
    }
} else {
    $projectConf = Join-Path $Workspace '.aider.conf.yml'
    $agents = Join-Path $Workspace 'AGENTS.md'
    $checkScript = Join-Path $Workspace 'scripts\check.ps1'
    if (Test-Path -LiteralPath $projectConf) {
        Write-Host "Project config: .aider.conf.yml (AGENTS.md, auto-lint, auto-test)."
    } else {
        if (Test-Path -LiteralPath $agents) {
            $aiderParams += @('--read', $agents)
        }
        if (Test-Path -LiteralPath $checkScript) {
            $aiderParams += @('--auto-test', '--test-cmd', 'powershell -NoProfile -ExecutionPolicy Bypass -File scripts\check.ps1')
        }
    }
}

$shouldAutoFiles = (-not $Machine) -and (-not $NoAutoFiles) -and ($AutoFiles -or $AutoFilesReadOnly)
if ($shouldAutoFiles) {
    $autoFiles = @(Get-AutoProjectFiles -Root $Workspace -MaxKB $MaxFileKB)
    $totalFound = $autoFiles.Count
    if ($MaxAutoFiles -gt 0 -and $autoFiles.Count -gt $MaxAutoFiles) {
        $autoFiles = @($autoFiles | Select-Object -First $MaxAutoFiles)
        Write-Warning "Found $totalFound text files; auto-loading first $MaxAutoFiles. Use -MaxAutoFiles or -NoAutoFiles to control this."
    }
    if ($autoFiles.Count -gt 0) {
        $flag = if ($AutoFilesReadOnly) { '--read' } else { '--file' }
        $modeLabel = if ($AutoFilesReadOnly) { 'read-only' } else { 'editable' }
        foreach ($f in $autoFiles) {
            $aiderParams += @($flag, $f.FullName)
        }
        Write-Host "Auto-loaded $($autoFiles.Count) project file(s) into Aider chat ($modeLabel)."
    } else {
        Write-Host "No project text files found in $Workspace. Use /add inside Aider or check the -Workspace path."
    }
} elseif (-not $Machine) {
    Write-Host "Context: targeted (use /add <file> or /read-only <file> inside Aider). Pass -AutoFiles to load all project files."
}

if ($AiderArgs -and $AiderArgs.Count -gt 0) {
    $aiderParams += $AiderArgs
}

Write-Host "Aider: model openai/$Model, mode $Mode, workspace $Workspace -> $base"
Push-Location -LiteralPath $Workspace
try {
    & $aider @aiderParams
} finally {
    Pop-Location
}
