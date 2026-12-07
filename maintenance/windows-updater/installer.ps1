param(
    [string]$PayloadPath,
    [string]$ExpectedSha256,
    [string]$SuggestedDirectory,
    [switch]$TestMode
)
$ErrorActionPreference = 'Stop'
$script:ProgramFilesToUpdate = @('server.js', 'pharmalog_version.json', 'GUNCELLEME_NOTU.txt')

function Get-PharmaLogRoot([string]$Candidate) {
    if ([string]::IsNullOrWhiteSpace($Candidate)) { return $null }
    try {
        $Candidate = [Environment]::ExpandEnvironmentVariables($Candidate.Trim().Trim('"'))
        if (Test-Path -LiteralPath $Candidate -PathType Leaf) { $Candidate = Split-Path -Parent $Candidate }
        $Candidate = [IO.Path]::GetFullPath($Candidate)
        foreach ($file in @('server.js', 'package.json', 'database.sqlite')) {
            if (-not (Test-Path -LiteralPath (Join-Path $Candidate $file) -PathType Leaf)) { return $null }
        }
        return $Candidate
    } catch { return $null }
}

function Find-PharmaLogRoot {
    $candidates = @($SuggestedDirectory, $env:PHARMALOG_HOME)
    foreach ($base in @($env:LOCALAPPDATA, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:SystemDrive)) {
        if (-not $base) { continue }
        foreach ($name in @('PharmaLog', 'PharmaLog Ana Bilgisayar', 'Programs\PharmaLog', 'Programs\PharmaLog Ana Bilgisayar')) {
            $candidates += Join-Path $base $name
        }
    }
    # Read shortcut destinations; never run a shortcut during discovery.
    try {
        $shell = New-Object -ComObject WScript.Shell
        foreach ($folder in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('CommonDesktopDirectory'), [Environment]::GetFolderPath('StartMenu'), [Environment]::GetFolderPath('CommonStartMenu'))) {
            if (-not $folder -or -not (Test-Path -LiteralPath $folder)) { continue }
            foreach ($link in @(Get-ChildItem -LiteralPath $folder -Filter '*PharmaLog*.lnk' -Recurse -ErrorAction SilentlyContinue)) {
                if ($link.Name -match 'Terminal') { continue }
                $shortcut = $shell.CreateShortcut($link.FullName)
                $candidates += $shortcut.WorkingDirectory
                $candidates += $shortcut.TargetPath
                foreach ($match in [regex]::Matches($shortcut.Arguments, '"([^"]+\.(?:ps1|vbs|bat|js))"', 'IgnoreCase')) {
                    $candidates += $match.Groups[1].Value
                }
            }
        }
    } catch { }
    try {
        foreach ($key in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')) {
            foreach ($entry in @(Get-ItemProperty -Path $key -ErrorAction SilentlyContinue)) {
                if ($entry.DisplayName -match 'PharmaLog' -and $entry.DisplayName -notmatch 'Terminal') { $candidates += $entry.InstallLocation }
            }
        }
    } catch { }
    $found = @($candidates | ForEach-Object { Get-PharmaLogRoot $_ } | Where-Object { $_ } | Select-Object -Unique)
    # More than one real installation requires an explicit user choice.
    if ($found.Count -eq 1) { return $found[0] }
    return $null
}

function Get-PharmaLogProgramFiles([string]$Staging) {
    $names = @($script:ProgramFilesToUpdate)
    if ($Staging) {
        $prefix = [IO.Path]::GetFullPath($Staging).TrimEnd([char[]]@('/', '\')) + [IO.Path]::DirectorySeparatorChar
        foreach ($file in @(Get-ChildItem -LiteralPath $Staging -Recurse -File -Force)) {
            $relative = $file.FullName.Substring($prefix.Length)
            $portable = $relative.Replace('\', '/')
            # Only program code/assets: data, environment and SQL configuration
            # are never copied, even if an archive happens to contain them.
            if ($portable -match '^(src|dist|public)/' -or $portable -in @('package.json', 'package-lock.json')) {
                $names += $relative
            }
        }
    }
    return @($names | Select-Object -Unique)
}

function Backup-PharmaLog([string]$Root, [string]$Backup, [string]$Staging) {
    New-Item -ItemType Directory -Path $Backup -Force | Out-Null
    $files = @(Get-PharmaLogProgramFiles $Staging)
    $existing = @()
    foreach ($name in $files) {
        if (Test-Path -LiteralPath (Join-Path $Root $name) -PathType Leaf) {
            New-Item -ItemType Directory -Path (Split-Path -Parent (Join-Path $Backup $name)) -Force | Out-Null
            Copy-Item -LiteralPath (Join-Path $Root $name) -Destination (Join-Path $Backup $name) -Force
            $existing += $name
        }
    }
    ConvertTo-Json -InputObject @($existing) | Set-Content -LiteralPath (Join-Path $Backup 'original-program-files.json') -Encoding UTF8
    ConvertTo-Json -InputObject @($files) | Set-Content -LiteralPath (Join-Path $Backup 'program-file-list.json') -Encoding UTF8
    foreach ($name in @('database.sqlite', 'database.sqlite-wal', 'database.sqlite-shm', 'database.sqlite-journal', 'uploads', 'botanik_yardimci_ayar.json', 'pharmalog_import_token.txt', 'pharmalog_sessions.json')) {
        if (Test-Path -LiteralPath (Join-Path $Root $name)) {
            Copy-Item -LiteralPath (Join-Path $Root $name) -Destination (Join-Path $Backup $name) -Recurse -Force
        }
    }
}

function Restore-PharmaLogProgram([string]$Root, [string]$Backup) {
    $existing = @(Get-Content -LiteralPath (Join-Path $Backup 'original-program-files.json') -Raw | ConvertFrom-Json)
    $files = @(Get-Content -LiteralPath (Join-Path $Backup 'program-file-list.json') -Raw | ConvertFrom-Json)
    foreach ($name in $files) {
        if ($existing -contains $name) {
            Copy-Item -LiteralPath (Join-Path $Backup $name) -Destination (Join-Path $Root $name) -Force
        } elseif (Test-Path -LiteralPath (Join-Path $Root $name) -PathType Leaf) {
            Remove-Item -LiteralPath (Join-Path $Root $name) -Force
        }
    }
}

function Copy-PharmaLogProgram([string]$Root, [string]$Staging, [string]$Backup) {
    # Validate all sources before writing anything. Never replace data/config folders.
    foreach ($name in $script:ProgramFilesToUpdate) {
        if (-not (Test-Path -LiteralPath (Join-Path $Staging $name) -PathType Leaf)) { throw "Pakette eksik dosya var: $name" }
    }
    $files = @(Get-Content -LiteralPath (Join-Path $Backup 'program-file-list.json') -Raw | ConvertFrom-Json)
    try {
        foreach ($name in $files) {
            $source = Join-Path $Staging $name
            $target = Join-Path $Root $name
            New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
            Copy-Item -LiteralPath $source -Destination $target -Force
            if ((Get-FileHash -LiteralPath $source).Hash -ne (Get-FileHash -LiteralPath $target).Hash) { throw "Dosya doğrulanamadı: $name" }
        }
    } catch {
        $problem = $_.Exception.Message
        Restore-PharmaLogProgram $Root $Backup
        throw "Program dosyaları önceki haline döndürüldü. $problem"
    }
}

function Stop-PharmaLogServer([string]$Root) {
    $owned = @()
    $pidPath = Join-Path $Root 'pharmalog_server.pid'
    $savedPid = 0
    $pidWritten = $null
    if (Test-Path -LiteralPath $pidPath -PathType Leaf) {
        [int]::TryParse((Get-Content -LiteralPath $pidPath -Raw).Trim(), [ref]$savedPid) | Out-Null
        $pidWritten = (Get-Item -LiteralPath $pidPath).LastWriteTime
    }
    foreach ($process in @(Get-CimInstance Win32_Process -Filter "Name = 'node.exe'" -ErrorAction Stop)) {
        $command = [string]$process.CommandLine
        $absoluteMatch = $command.IndexOf((Join-Path $Root 'server.js'), [StringComparison]::OrdinalIgnoreCase) -ge 0
        $relativeMatch = $savedPid -eq $process.ProcessId -and $pidWritten -and $process.CreationDate -and
            $process.CreationDate -le $pidWritten.AddSeconds(5) -and $process.CreationDate -ge $pidWritten.AddMinutes(-2) -and
            $command -match '(?:^|\s|["''])server\.js(?:$|\s|["''])'
        if ($absoluteMatch -or $relativeMatch) { $owned += [int]$process.ProcessId }
    }
    foreach ($ownedPid in $owned) {
        Stop-Process -Id $ownedPid -Force -ErrorAction Stop
        Wait-Process -Id $ownedPid -Timeout 15 -ErrorAction SilentlyContinue
    }
    if ($owned.Count -gt 0 -and (Test-Path -LiteralPath $pidPath)) { Remove-Item -LiteralPath $pidPath -Force }
    # Refuse to update if another process still has the selected database open.
    try {
        $handle = [IO.File]::Open((Join-Path $Root 'database.sqlite'), [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        $handle.Dispose()
    } catch { throw 'Seçilen veritabanı kullanımda veya klasöre yazma izni yok. PharmaLog Sunucuyu Durdur kısayolunu çalıştırıp tekrar deneyin.' }
}

function Start-PharmaLog([string]$Root) {
    $launcher = Join-Path $Root 'ana_bilgisayar_gizli_baslat.vbs'
    if (Test-Path -LiteralPath $launcher -PathType Leaf) {
        Start-Process -FilePath (Join-Path $env:WINDIR 'System32\wscript.exe') -ArgumentList @(('"' + $launcher + '"')) -WorkingDirectory $Root | Out-Null
        return $true
    }
    return $false
}

if ($TestMode) { return }

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$form = New-Object System.Windows.Forms.Form
$form.Text = 'PharmaLog 1.0.28 Güncelleme'
$form.Size = New-Object System.Drawing.Size(700, 365)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$title = New-Object System.Windows.Forms.Label
$title.Text = 'PharmaLog 1.0.28 Güncellemesi'
$title.Font = New-Object System.Drawing.Font('Segoe UI', 16, [System.Drawing.FontStyle]::Bold)
$title.SetBounds(22, 18, 645, 38)
$form.Controls.Add($title)
$info = New-Object System.Windows.Forms.Label
$info.Text = 'Ana bilgisayardaki PharmaLog klasörünü seçin. Danışan verileri ve ayarlar korunur; güncellemeden önce yerel yedek alınır.'
$info.SetBounds(22, 64, 645, 48)
$form.Controls.Add($info)
$pathBox = New-Object System.Windows.Forms.TextBox
$pathBox.SetBounds(22, 122, 505, 28)
$form.Controls.Add($pathBox)
$browse = New-Object System.Windows.Forms.Button
$browse.Text = 'Klasör Seç...'
$browse.SetBounds(537, 120, 125, 32)
$form.Controls.Add($browse)
$hint = New-Object System.Windows.Forms.Label
$hint.Text = 'Seçilecek klasörde server.js, package.json ve database.sqlite bulunmalı. PharmaLog kısayoluna sağ tıklayıp Dosya konumunu aç seçeneğini kullanabilirsiniz.'
$hint.SetBounds(22, 164, 640, 52)
$form.Controls.Add($hint)
$status = New-Object System.Windows.Forms.Label
$status.SetBounds(22, 222, 640, 40)
$form.Controls.Add($status)
$install = New-Object System.Windows.Forms.Button
$install.Text = 'Güncellemeyi Kur'
$install.SetBounds(452, 272, 210, 38)
$install.Enabled = $false
$form.Controls.Add($install)
$script:Updating = $false
$pathBox.Add_TextChanged({
    $valid = Get-PharmaLogRoot $pathBox.Text
    $install.Enabled = [bool]$valid -and -not $script:Updating
    if ($valid) {
        $status.Text = 'Kurulum bulundu. Güncellemeyi kurabilirsiniz.'
        $status.ForeColor = [System.Drawing.Color]::DarkGreen
    } else {
        $status.Text = 'PharmaLog kurulum klasörünü seçin veya tam yolunu yazın.'
        $status.ForeColor = [System.Drawing.Color]::DarkOrange
    }
})
$browse.Add_Click({
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = 'PharmaLog ana bilgisayar klasörünü seçin (server.js ve database.sqlite burada olmalı).'
    $dialog.ShowNewFolderButton = $false
    if ($pathBox.Text -and (Test-Path -LiteralPath $pathBox.Text -PathType Container)) { $dialog.SelectedPath = $pathBox.Text }
    if ($dialog.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) { $pathBox.Text = $dialog.SelectedPath }
    $dialog.Dispose()
})
$form.Add_FormClosing({ param($sender, $eventArgs) if ($script:Updating) { $eventArgs.Cancel = $true } })
$install.Add_Click({
    $root = Get-PharmaLogRoot $pathBox.Text
    if (-not $root) { return }
    $answer = [System.Windows.Forms.MessageBox]::Show($form, "Bu klasördeki PharmaLog güncellenecek:`r`n$root`r`n`r`nAçık işlerinizi kaydedin. Yerel sunucu kısa süreliğine durdurulacak. Devam edilsin mi?", 'Güncellemeyi Kur', 'YesNo', 'Question')
    if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    $script:Updating = $true
    $install.Enabled = $false
    $browse.Enabled = $false
    $pathBox.ReadOnly = $true
    $staging = Join-Path ([IO.Path]::GetTempPath()) ('pharmalog-extract-' + [guid]::NewGuid().ToString('N'))
    $backup = Join-Path $root ('update_backup_1.0.28_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '_' + [guid]::NewGuid().ToString('N').Substring(0, 6))
    $stopped = $false
    $installed = $false
    try {
        $status.Text = 'Güncelleme paketi doğrulanıyor...'
        [System.Windows.Forms.Application]::DoEvents()
        if ((Get-FileHash -LiteralPath $PayloadPath -Algorithm SHA256).Hash -ne $ExpectedSha256) { throw 'Güncelleme paketinin dosya bütünlüğü doğrulanamadı.' }
        Expand-Archive -LiteralPath $PayloadPath -DestinationPath $staging -Force
        $version = Get-Content -LiteralPath (Join-Path $staging 'pharmalog_version.json') -Raw | ConvertFrom-Json
        if ($version.version -ne '1.0.28') { throw 'Güncelleme paketinin sürümü beklenen sürüm değil.' }
        $status.Text = 'Sunucu durduruluyor ve veriler yedekleniyor...'
        [System.Windows.Forms.Application]::DoEvents()
        $stopped = $true
        Stop-PharmaLogServer $root
        Backup-PharmaLog $root $backup $staging
        $status.Text = 'Program dosyaları güncelleniyor...'
        [System.Windows.Forms.Application]::DoEvents()
        Copy-PharmaLogProgram $root $staging $backup
        $installed = $true
        $status.Text = 'Güncelleme tamamlandı.'
        $restarted = Start-PharmaLog $root
        $message = "PharmaLog 1.0.28 güncellemesi kuruldu.`r`nYedek: $backup"
        if ($restarted) { $message += "`r`nPharmaLog yeniden başlatılıyor." }
        else { $message += "`r`nPharmaLog Ana Bilgisayar kısayoluyla programı başlatın." }
        [System.Windows.Forms.MessageBox]::Show($form, $message, 'Güncelleme Tamamlandı', 'OK', 'Information') | Out-Null
    } catch {
        $problem = $_.Exception.Message
        if ($stopped -and -not $installed) { try { Start-PharmaLog $root | Out-Null } catch { } }
        $status.Text = 'İşlem tamamlanamadı. Lütfen hata mesajını kontrol edin.'
        if ($installed) { $problem = "Dosyalar güncellendi; PharmaLog'u kısayoluyla başlatın.`r`n$problem" }
        [System.Windows.Forms.MessageBox]::Show($form, $problem, 'PharmaLog Güncelleme', 'OK', 'Error') | Out-Null
    } finally {
        if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue }
        $script:Updating = $false
        $browse.Enabled = $true
        $pathBox.ReadOnly = $false
        $install.Enabled = [bool](Get-PharmaLogRoot $pathBox.Text)
    }
})
$detected = Find-PharmaLogRoot
if ($detected) { $pathBox.Text = $detected }
else { $status.Text = 'Otomatik bulunamadı. Klasör Seç düğmesiyle kurulum klasörünü gösterin.' }
[System.Windows.Forms.Application]::Run($form)
