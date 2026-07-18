$ErrorActionPreference = "Stop"

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$workspaceRoot = Split-Path -Parent $repoRoot
$postgresBin = if ([string]::IsNullOrWhiteSpace($env:COFFEE_POSTGRES_BIN)) {
    Join-Path $workspaceRoot ".tools\PostgreSQL\18\bin"
} else { $env:COFFEE_POSTGRES_BIN }
$dataDir = if ([string]::IsNullOrWhiteSpace($env:COFFEE_POSTGRES_DATA)) {
    Join-Path $workspaceRoot ".tools\postgresql-data\coffee-shop-18"
} else { $env:COFFEE_POSTGRES_DATA }
$logFile = Join-Path (Split-Path -Parent $dataDir) "coffee-shop-18.log"
$pgCtl = Join-Path $postgresBin "pg_ctl.exe"

if (-not (Test-Path -LiteralPath $pgCtl)) {
    throw "PostgreSQL was not found at $postgresBin. Set COFFEE_POSTGRES_BIN to its bin directory."
}

& $pgCtl -D $dataDir -l $logFile -o "-p 56321" start
