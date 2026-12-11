# Install or remove AI Usage Panel for the current Windows user.
[CmdletBinding()]
param(
    [switch]$Uninstall,
    [switch]$NoStart,
    [switch]$NoStartup,
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'Programs/AIUsagePanel')
)
$ErrorActionPreference = 'Stop'
$version = '1.5.0'
$installRoot = [IO.Path]::GetFullPath($InstallDir)
$versionRoot = Join-Path $installRoot "versions/$version"
$installedPanel = Join-Path $versionRoot 'AIUsagePanel.ps1'
$launcher = Join-Path $versionRoot 'Start-AIUsagePanel.vbs'
$startupDir = [Environment]::GetFolderPath('Startup')
$shortcut = if ($startupDir) { Join-Path $startupDir 'AI 用量面板.lnk' }
$ownership = Join-Path $installRoot '.ai-usage-panel-install'
$windows = [Environment]::GetFolderPath('Windows')
$wscript = Join-Path $windows 'System32/wscript.exe'
$quote = [char]34
$versionsDir = Join-Path $installRoot 'versions'
$launcherArgument = $quote + $launcher + $quote
$hashes = [ordered]@{
    'AIUsagePanel.ps1' = 'C187763B66AD2B65379E291D5D4480216592F42D8E340DCF3E8C3A6E32E37832'
    'collect.mjs' = 'C782615FA71090F0FAC33FBC799A4A12BF228C62D9C18FA6253982EDDFFD8765'
}
$source = 'https://hellopages.github.io/ai-usage-panel/downloads/'
if (!$shortcut -and !$NoStartup -and !$Uninstall) { throw '找不到目前使用者的 Windows 啟動資料夾。' }

function Get-ManagedShortcut {
    if (!$shortcut -or ![IO.File]::Exists($shortcut)) { return $null }
    $link = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
    if (!$link.Arguments -or $link.TargetPath -ine $wscript) { return $null }
    $target = $link.Arguments.Trim('"')
    $prefix = $versionsDir + [IO.Path]::DirectorySeparatorChar
    if ($target.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and
        (Split-Path -Leaf $target) -eq 'Start-AIUsagePanel.vbs') { return $link }
    return $null
}

function Stop-InstalledPanel {
    $prefix = $versionsDir + [IO.Path]::DirectorySeparatorChar
    $fileArgument = '(?i)\s-File\s+"([^"]+\\AIUsagePanel\.ps1)"(?:\s|$)'
    $thisSession = (Get-Process -Id $PID).SessionId
    foreach ($process in (Get-CimInstance Win32_Process -Filter "Name='powershell.exe' AND SessionId=$thisSession")) {
        if ($process.CommandLine -match $fileArgument -and
            $Matches[1].StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)) {
            Stop-Process -Id $process.ProcessId -ErrorAction SilentlyContinue
        }
    }
}

if ($Uninstall) {
    if (!(Test-Path -LiteralPath $ownership -PathType Leaf)) { throw '這個路徑沒有 AI 用量面板的安裝標記。' }
    Stop-InstalledPanel
    if (Get-ManagedShortcut) { Remove-Item -LiteralPath $shortcut }
    foreach ($dir in (Get-ChildItem -LiteralPath $versionsDir -Directory -ErrorAction SilentlyContinue)) {
        if ($dir.Name -notmatch '^\d+\.\d+\.\d+$' -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        foreach ($name in (@($hashes.Keys) + 'Start-AIUsagePanel.vbs')) {
            $file = Join-Path $dir.FullName $name
            if (Test-Path -LiteralPath $file -PathType Leaf) { Remove-Item -LiteralPath $file }
        }
        if (!(Get-ChildItem -LiteralPath $dir.FullName -Force | Select-Object -First 1)) {
            [IO.Directory]::Delete($dir.FullName, $false)
        }
    }
    Remove-Item -LiteralPath $ownership
    Write-Output '已移除 AI 用量面板。用量快取仍保留在目前使用者的 LocalAppData。'
    return
}

if (!(Get-Command node.exe -ErrorAction SilentlyContinue)) {
    throw '請先從 Node.js 官網安裝 Windows LTS 版，再執行這支安裝程式。'
}
if ((Test-Path -LiteralPath $installRoot) -and !(Test-Path -LiteralPath $ownership -PathType Leaf) -and
    (Get-ChildItem -LiteralPath $installRoot -Force | Select-Object -First 1)) {
    throw '安裝目錄已有其他檔案。請用 -InstallDir 指定專用的空目錄。'
}
if (!$NoStartup -and (Test-Path -LiteralPath $shortcut) -and !(Get-ManagedShortcut)) {
    throw 'Windows 啟動資料夾已有同名捷徑。請保留原捷徑並選擇 -NoStartup。'
}
[IO.Directory]::CreateDirectory($versionRoot) | Out-Null
$staging = Join-Path $versionRoot ([Guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($staging) | Out-Null
try {
    foreach ($name in $hashes.Keys) {
        $staged = Join-Path $staging $name
        $bundled = Join-Path $PSScriptRoot $name
        if ([IO.File]::Exists($bundled)) { Copy-Item -LiteralPath $bundled -Destination $staged }
        else { Invoke-WebRequest -UseBasicParsing -Uri ($source + $name) -OutFile $staged -TimeoutSec 40 }
        if ((Get-FileHash -LiteralPath $staged -Algorithm SHA256).Hash -cne $hashes[$name]) {
            throw "檔案驗證失敗，請重新下載安裝程式和同版本檔案。$name"
        }
    }
    foreach ($name in $hashes.Keys) {
        $staged = Join-Path $staging $name
        $target = Join-Path $versionRoot $name
        if (![IO.File]::Exists($target)) {
            [IO.File]::Move($staged,$target)
        } elseif ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -cne $hashes[$name]) {
            [IO.File]::Replace($staged,$target,($staged + '.old'))
        }
    }
} finally {
    foreach ($name in $hashes.Keys) {
        $staged = Join-Path $staging $name
        if ([IO.File]::Exists($staged)) { [IO.File]::Delete($staged) }
        if ([IO.File]::Exists($staged + '.old')) { [IO.File]::Delete($staged + '.old') }
    }
    [IO.Directory]::Delete($staging,$false)
}
$vbs = @'
Set shell = CreateObject("WScript.Shell")
Set files = CreateObject("Scripting.FileSystemObject")
q = Chr(34)
panel = files.BuildPath(files.GetParentFolderName(WScript.ScriptFullName), "AIUsagePanel.ps1")
powershell = shell.ExpandEnvironmentStrings("%SystemRoot%") & "\System32\WindowsPowerShell\v1.0\powershell.exe"
shell.Run q & powershell & q & " -NoLogo -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File " & q & panel & q, 0, False
'@
[IO.File]::WriteAllText($launcher,$vbs,[Text.Encoding]::ASCII)
# Files downloaded by this installer are checked against the release hashes above.
Unblock-File -LiteralPath $installedPanel -ErrorAction SilentlyContinue
[IO.File]::WriteAllText($ownership,$version)
if (!$NoStartup) {
    $link = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
    $link.TargetPath = $wscript
    $link.Arguments = $launcherArgument
    $link.WorkingDirectory = $versionRoot
    $link.Description = 'AI 用量面板'
    $link.Save()
}
if (!$NoStart) {
    Stop-InstalledPanel
    Start-Process -FilePath $wscript -ArgumentList $launcherArgument -WindowStyle Hidden
}
Write-Output "AI 用量面板 v$version 已安裝到 $versionRoot"
