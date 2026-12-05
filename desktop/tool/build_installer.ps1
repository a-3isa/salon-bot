# Builds Maqas-Setup.exe. Run from the desktop folder:
#
#   powershell -File tool\build_installer.ps1 -Defines C:\Users\user\SalonDeskKeys\build_defines.json
#
# Steps: release check -> flutter build windows (contact compiled in) -> copy
# the Visual C++ runtime dlls next to the exe -> Inno Setup compiler.
# Needs Inno Setup 6 (ISCC.exe). Output: installer\Output\Maqas-Setup.exe
param(
  [Parameter(Mandatory = $true)][string]$Defines,
  # A build that starts WITHOUT a license file (offline edition, no signed
  # license needed). Setup is named Maqas-Free-Setup.exe.
  [switch]$Free
)
$ErrorActionPreference = 'Stop'

if (-not (Test-Path 'pubspec.yaml')) { throw 'Run this from the desktop folder.' }
if (-not (Test-Path $Defines)) { throw "Defines file not found: $Defines" }

# 1. The guard: throw-away key, placeholder names, empty contact.
dart run tool/check_release.dart $Defines
if ($LASTEXITCODE -ne 0) { throw 'Release check failed. Fix it first.' }

# 2. Build the app.
$extra = @()
if ($Free) { $extra += '--dart-define=MAQAS_FREE=true' }
flutter build windows --release "--dart-define-from-file=$Defines" @extra
if ($LASTEXITCODE -ne 0) { throw 'flutter build failed.' }
$release = (Resolve-Path 'build\windows\x64\runner\Release').Path

# 3. The app needs the Visual C++ runtime. A clean PC may not have it, so ship
#    the three dlls next to the exe (app-local, allowed by Microsoft).
foreach ($dll in 'vcruntime140.dll', 'vcruntime140_1.dll', 'msvcp140.dll') {
  Copy-Item (Join-Path $env:WINDIR "System32\$dll") $release -Force
}

# 4. Version from pubspec ("version: 0.1.0+1" -> 0.1.0).
$ver = ((Select-String -Path 'pubspec.yaml' -Pattern '^version:\s*([0-9.]+)').Matches[0].Groups[1].Value)

# 5. Find the Inno Setup compiler.
$iscc = @(
  "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
  "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
  "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 not found. Install it from https://jrsoftware.org/isdl.php' }

$outName = if ($Free) { 'Maqas-Free-Setup' } else { 'Maqas-Setup' }
& $iscc "/DAppVersion=$ver" "/DSourceDir=$release" "/DOutputName=$outName" 'installer\maqas.iss'
if ($LASTEXITCODE -ne 0) { throw 'Inno Setup failed.' }

Write-Host ''
Write-Host "Done: $((Resolve-Path "installer\Output\$outName.exe").Path)"
