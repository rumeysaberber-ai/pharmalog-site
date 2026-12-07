$ErrorActionPreference = 'Stop'
$source = Join-Path $PSScriptRoot 'installer.ps1'
$tokens = $null
$errors = $null
[System.Management.Automation.Language.Parser]::ParseFile($source, [ref]$tokens, [ref]$errors) | Out-Null
if ($errors.Count) { throw ($errors | Out-String) }
. $source -TestMode
$script:Checks = 0
function Assert-Check([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
    $script:Checks++
    Write-Output "PASS: $Message"
}
function Put([string]$Path, [string]$Text) { [IO.File]::WriteAllText($Path, $Text) }
$temp = Join-Path ([IO.Path]::GetTempPath()) ('pharmalog-installer-tests-' + [guid]::NewGuid().ToString('N'))
try {
    New-Item -ItemType Directory -Path $temp | Out-Null
    $root = Join-Path $temp 'farklı kullanıcı - Eczane İlaç - PharmaLog'
    New-Item -ItemType Directory -Path $root | Out-Null
    Assert-Check (-not (Get-PharmaLogRoot '')) 'Empty path is rejected'
    Assert-Check (-not (Get-PharmaLogRoot $root)) 'Empty folder is rejected'
    Put (Join-Path $root 'server.js') 'old-server'
    Put (Join-Path $root 'package.json') '{"type":"module"}'
    Assert-Check (-not (Get-PharmaLogRoot $root)) 'Terminal without local database is rejected'
    Put (Join-Path $root 'database.sqlite') 'patient-records'
    Assert-Check ((Get-PharmaLogRoot $root) -eq [IO.Path]::GetFullPath($root)) 'Different username, custom directory and Turkish characters are accepted'
    Assert-Check ((Get-PharmaLogRoot (Join-Path $root 'server.js')) -eq [IO.Path]::GetFullPath($root)) 'Program file selection resolves its installation directory'
    Assert-Check ((Get-PharmaLogRoot ('"' + $root + '"')) -eq [IO.Path]::GetFullPath($root)) 'Quoted pasted path is accepted'
    Put (Join-Path $root 'pharmalog_version.json') '{"version":"1.0.27"}'
    Put (Join-Path $root 'botanik_yardimci_ayar.json') 'sql-settings'
    Put (Join-Path $root 'database.sqlite-wal') 'uncheckpointed-patient-records'
    New-Item -ItemType Directory -Path (Join-Path $root 'uploads') | Out-Null
    Put (Join-Path $root 'uploads/photo.txt') 'original-photo'
    $backup = Join-Path $root 'backup-test'
    Backup-PharmaLog $root $backup
    Assert-Check ((Get-Content -LiteralPath (Join-Path $backup 'database.sqlite') -Raw) -eq 'patient-records') 'Database backup matches original bytes'
    Assert-Check ((Get-Content -LiteralPath (Join-Path $backup 'database.sqlite-wal') -Raw) -eq 'uncheckpointed-patient-records') 'SQLite WAL is backed up'
    Assert-Check ((Get-Content -LiteralPath (Join-Path $backup 'uploads/photo.txt') -Raw) -eq 'original-photo') 'Uploads are backed up'
    Assert-Check ((Get-Content -LiteralPath (Join-Path $backup 'botanik_yardimci_ayar.json') -Raw) -eq 'sql-settings') 'Botanik settings are backed up'
    $staging = Join-Path $temp 'staging'
    New-Item -ItemType Directory -Path $staging | Out-Null
    Put (Join-Path $staging 'server.js') 'new-server'
    $rejected = $false
    try { Copy-PharmaLogProgram $root $staging $backup } catch { $rejected = $true }
    Assert-Check $rejected 'Incomplete package is rejected'
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root 'server.js') -Raw) -eq 'old-server') 'Incomplete package writes nothing'
    Put (Join-Path $staging 'pharmalog_version.json') '{"version":"1.0.28"}'
    Put (Join-Path $staging 'GUNCELLEME_NOTU.txt') 'new-notes'
    Put (Join-Path $staging 'database.sqlite') 'must-not-overwrite-real-patients'
    Put (Join-Path $staging 'botanik_yardimci_ayar.json') 'must-not-overwrite-sql-settings'
    Copy-PharmaLogProgram $root $staging $backup
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root 'server.js') -Raw) -eq 'new-server') 'Server is updated'
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root 'pharmalog_version.json') -Raw | ConvertFrom-Json).version -eq '1.0.28') 'Application version is updated'
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root 'database.sqlite') -Raw) -eq 'patient-records') 'Patient database is preserved even if package contains a database'
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root 'botanik_yardimci_ayar.json') -Raw) -eq 'sql-settings') 'SQL settings are preserved'
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root 'uploads/photo.txt') -Raw) -eq 'original-photo') 'Patient uploads are preserved'
    Put (Join-Path $root 'database.sqlite') 'patient-records-after-backup'
    Restore-PharmaLogProgram $root $backup
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root 'server.js') -Raw) -eq 'old-server') 'Rollback restores original server'
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root 'pharmalog_version.json') -Raw | ConvertFrom-Json).version -eq '1.0.27') 'Rollback restores original version'
    Assert-Check (-not (Test-Path -LiteralPath (Join-Path $root 'GUNCELLEME_NOTU.txt'))) 'Rollback removes a program file absent before the update'
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root 'database.sqlite') -Raw) -eq 'patient-records-after-backup') 'Program rollback does not overwrite patient database'
    # Inject one write failure after server.js was already replaced.
    $script:FailSource = Join-Path $staging 'pharmalog_version.json'
    function Copy-Item {
        param([string]$LiteralPath, [string]$Destination, [switch]$Force, [switch]$Recurse)
        if ($LiteralPath -eq $script:FailSource) { throw 'Simulated write failure' }
        Microsoft.PowerShell.Management\Copy-Item -LiteralPath $LiteralPath -Destination $Destination -Force:$Force -Recurse:$Recurse
    }
    $rejected = $false
    try { Copy-PharmaLogProgram $root $staging $backup } catch { $rejected = $true }
    Remove-Item Function:\Copy-Item
    Assert-Check $rejected 'Partial write failure is reported'
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root 'server.js') -Raw) -eq 'old-server') 'Partial write failure automatically rolls server back'
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root 'database.sqlite') -Raw) -eq 'patient-records-after-backup') 'Failed installation preserves patient database'
    # Older installations also need the package's matching backend and frontend.
    foreach ($base in @($staging, $root)) {
        New-Item -ItemType Directory -Path (Join-Path $base 'src'), (Join-Path $base 'dist') -Force | Out-Null
    }
    Put (Join-Path $root 'src/database.js') 'old-database-code'
    Put (Join-Path $root '.env.production') 'private-settings'
    Put (Join-Path $staging 'src/database.js') 'new-database-code'
    Put (Join-Path $staging 'dist/index.html') 'new-frontend'
    Put (Join-Path $staging 'package.json') '{"type":"module","version":"1.0.28"}'
    Put (Join-Path $staging '.env.production') 'must-not-overwrite-environment'
    $backupFull = Join-Path $root 'backup-full'
    Backup-PharmaLog $root $backupFull $staging
    Copy-PharmaLogProgram $root $staging $backupFull
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root 'src/database.js') -Raw) -eq 'new-database-code') 'Matching backend code is updated for older installations'
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root 'dist/index.html') -Raw) -eq 'new-frontend') 'Matching frontend is installed'
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root '.env.production') -Raw) -eq 'private-settings') 'Environment configuration is preserved'
    Restore-PharmaLogProgram $root $backupFull
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root 'src/database.js') -Raw) -eq 'old-database-code') 'Rollback restores matching backend code'
    Assert-Check (-not (Test-Path -LiteralPath (Join-Path $root 'dist/index.html'))) 'Rollback removes frontend file absent before update'
    Assert-Check ((Get-Content -LiteralPath (Join-Path $root 'database.sqlite') -Raw) -eq 'patient-records-after-backup') 'Full package update and rollback preserve patient database'
    Write-Output "All $script:Checks installer checks passed."
} finally {
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
}
