[CmdletBinding()]
param(
    [string]$Workspace = 'C:\Users\Work\aider-workspace',
    [string]$Model = 'coder',
    [int]$Port = 4000,
    [switch]$NoGitInit,
    [switch]$NoAutoFiles,
    [switch]$AutoFilesReadOnly,
    [int]$MaxAutoFiles = 60,
    [int]$MaxFileKB = 200,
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
        'poetry.lock', 'uv.lock', 'composer.lock', 'gemfile.lock', 'go.sum'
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
    '--edit-format', 'diff',
    '--no-show-model-warnings',
    '--no-check-update',
    '--no-auto-commits'
)

if (-not $NoAutoFiles) {
    $autoFiles = @(Get-AutoProjectFiles -Root $Workspace -MaxKB $MaxFileKB)
    $totalFound = $autoFiles.Count
    if ($MaxAutoFiles -gt 0 -and $autoFiles.Count -gt $MaxAutoFiles) {
        $autoFiles = @($autoFiles | Select-Object -First $MaxAutoFiles)
        Write-Warning "Found $totalFound text files; auto-loading first $MaxAutoFiles. Use -MaxAutoFiles or -NoAutoFiles to control this."
    }
    if ($autoFiles.Count -gt 0) {
        $flag = if ($AutoFilesReadOnly) { '--read' } else { '--file' }
        $mode = if ($AutoFilesReadOnly) { 'read-only' } else { 'editable' }
        foreach ($f in $autoFiles) {
            $aiderParams += @($flag, $f.FullName)
        }
        Write-Host "Auto-loaded $($autoFiles.Count) project file(s) into Aider chat ($mode)."
    } else {
        Write-Host "No project text files found in $Workspace. Use /add inside Aider or check the -Workspace path."
    }
}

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
