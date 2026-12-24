[CmdletBinding()]
param(
    [int]$Port = 4000,
    [string]$Config = ''
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
if (-not $Config) {
    $Config = Join-Path $root 'config.yaml'
}
$envFile = Join-Path $root '.env'

if (-not (Test-Path -LiteralPath $envFile)) {
    Write-Error "Missing .env file: $envFile. Create it from .env.example and fill in API keys."
    exit 1
}
if (-not (Test-Path -LiteralPath $Config)) {
    Write-Error "Missing config.yaml: $Config"
    exit 1
}

# Load .env into the current process environment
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

# Local proxy is needed for Groq/OpenRouter/Cohere in blocked regions.
$proxyUrl = if ($env:LLM_ROUTER_PROXY) { $env:LLM_ROUTER_PROXY } else { 'http://127.0.0.1:10809' }
$proxyOk = $false
try {
    $proxyUri = [Uri]$proxyUrl
    $tcp = New-Object System.Net.Sockets.TcpClient
    $ar = $tcp.BeginConnect($proxyUri.Host, $proxyUri.Port, $null, $null)
    $connected = $ar.AsyncWaitHandle.WaitOne(700, $false)
    if ($connected -and $tcp.Connected) { $proxyOk = $true }
    $tcp.Close()
} catch {
    $proxyOk = $false
}

if ($proxyOk) {
    $env:HTTP_PROXY = $proxyUrl
    $env:HTTPS_PROXY = $proxyUrl
    $env:http_proxy = $proxyUrl
    $env:https_proxy = $proxyUrl
    Write-Host "Proxy: $proxyUrl (enabled)"
} else {
    Remove-Item Env:HTTP_PROXY -ErrorAction SilentlyContinue
    Remove-Item Env:HTTPS_PROXY -ErrorAction SilentlyContinue
    Remove-Item Env:http_proxy -ErrorAction SilentlyContinue
    Remove-Item Env:https_proxy -ErrorAction SilentlyContinue
    Write-Warning "Proxy $proxyUrl is unreachable - using direct connection. Groq/OpenRouter/Cohere may return 403; Cloudflare/Pollinations work directly."
}

# tiktoken blob storage must bypass the proxy (otherwise SSL EOF),
# and the local router must never go through the proxy.
$env:NO_PROXY = '127.0.0.1,localhost,openaipublic.blob.core.windows.net'
$env:no_proxy = $env:NO_PROXY

# Local tiktoken cache to avoid downloading dictionaries on every start
$cacheDir = Join-Path $root '.tiktoken-cache'
if (-not (Test-Path -LiteralPath $cacheDir)) {
    New-Item -ItemType Directory -Path $cacheDir | Out-Null
}
$env:TIKTOKEN_CACHE_DIR = $cacheDir

# Force UTF-8 for Python output (otherwise the startup banner fails on cp1251 consoles/pipes)
$env:PYTHONIOENCODING = 'utf-8'
$env:PYTHONUTF8 = '1'

$litellm = Join-Path $root '.venv\Scripts\litellm.exe'
if (-not (Test-Path -LiteralPath $litellm)) {
    Write-Error "Missing $litellm. Install dependencies as described in README."
    exit 1
}

Write-Host "Starting LiteLLM Proxy on http://127.0.0.1:$Port (config: $Config)"
& $litellm --config $Config --host 127.0.0.1 --port $Port
