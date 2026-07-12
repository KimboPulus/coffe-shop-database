$ErrorActionPreference = "Stop"

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$workspaceRoot = Split-Path -Parent $repoRoot
$postgresBin = Join-Path $workspaceRoot ".tools\PostgreSQL\18\bin"
$dataDir = Join-Path $workspaceRoot ".tools\postgresql-data\coffee-shop-18"
$logFile = Join-Path $workspaceRoot ".tools\postgresql-data\coffee-shop-18.log"
$pgCtl = Join-Path $postgresBin "pg_ctl.exe"

if (-not (Test-Path -LiteralPath $pgCtl)) {
    throw "PostgreSQL was not found at $postgresBin"
}

& $pgCtl -D $dataDir -l $logFile -o "-p 56321" start
