# Installs a built Homestow into %LOCALAPPDATA%\Programs\Homestow and adds
# Desktop and Start menu shortcuts. Ctrl+Alt+S opens it from anywhere.
#   powershell -ExecutionPolicy Bypass -File scripts\install-windows.ps1 [-Source <folder>]
param(
    [string]$Source = (Join-Path $PSScriptRoot '..\build\windows\x64\runner\Release')
)
$ErrorActionPreference = 'Stop'

$Source = (Resolve-Path $Source).Path
if (-not (Test-Path (Join-Path $Source 'homestow.exe'))) {
    throw "homestow.exe not found in $Source. Build first: flutter build windows --release"
}

$dest = Join-Path $env:LOCALAPPDATA 'Programs\Homestow'
$exe = Join-Path $dest 'homestow.exe'

$running = Get-Process homestow -ErrorAction SilentlyContinue |
    Where-Object { $_.Path -eq $exe }
if ($running) {
    throw 'Homestow is running from the install folder. Close it and run this again.'
}

New-Item -ItemType Directory -Force $dest | Out-Null
Copy-Item (Join-Path $Source '*') $dest -Recurse -Force
Write-Host "Installed to $dest"

$shell = New-Object -ComObject WScript.Shell
$places = @(
    [Environment]::GetFolderPath('Desktop'),
    (Join-Path ([Environment]::GetFolderPath('Programs')) '')
)
foreach ($dir in $places) {
    $lnk = $shell.CreateShortcut((Join-Path $dir 'Homestow.lnk'))
    $lnk.TargetPath = $exe
    $lnk.WorkingDirectory = $dest
    $lnk.IconLocation = "$exe,0"
    $lnk.Description = 'Homestow: all the Stow apps in one place'
    # Windows listens for this key itself, so Homestow doesn't have to stay open.
    if ($dir -eq $places[1]) { $lnk.Hotkey = 'Ctrl+Alt+S' }
    $lnk.Save()
    Write-Host "Shortcut: $(Join-Path $dir 'Homestow.lnk')"
}
