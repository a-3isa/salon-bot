; Maqas: normal Windows setup program (Inno Setup 6).
;
; Build it with tool\build_installer.ps1 (it builds the app first and passes
; the two values below). Output: installer\Output\Maqas-Setup.exe
;
; The setup program is NOT signed yet. Windows SmartScreen may warn on first
; run ("Windows protected your PC" -> More info -> Run anyway) until the
; program is signed with a code-signing certificate. Signing comes later and
; does not change this file except one SignTool line.
;
; DATA SAFETY: the customer's data lives in %USERPROFILE%\Maqas (database,
; license, backups key). This script never lists that folder anywhere, not in
; [Files], not in [InstallDelete], not in [UninstallDelete]. Uninstalling or
; updating Maqas removes only the program folder. Do not add a delete line for
; it.

#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif
#ifndef OutputName
  #define OutputName "Maqas-Setup"
#endif
#ifndef SourceDir
  #error SourceDir is not set. Run tool\build_installer.ps1.
#endif

[Setup]
; Fixed id: setup finds the old install by it, so a new setup updates in place.
AppId={{6E0B8C2A-4F57-4B7D-9C1E-3A5D2F8B7C41}
AppName=Maqas
AppVersion={#AppVersion}
AppPublisher=Ahmed Eisa
DefaultDirName={autopf}\Maqas
DefaultGroupName=Maqas
DisableProgramGroupPage=yes
; Per-user install by default (no administrator password). The setup offers
; "for all users" in a dialog; the data folder is per user either way.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=Output
OutputBaseFilename={#OutputName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\salon_desk.exe
UninstallDisplayName=Maqas
; Do not replace files while the program runs: ask the user to close it.
AppMutex=Local\Maqas.SingleInstance
CloseApplications=yes

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"

[Files]
; The whole Release folder: exe, dlls, data\ (Flutter assets), plus the three
; Visual C++ runtime dlls that build_installer.ps1 copies in.
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion; Excludes: "*.msix,*.pdb"

[Icons]
Name: "{autoprograms}\Maqas"; Filename: "{app}\salon_desk.exe"
Name: "{autodesktop}\Maqas"; Filename: "{app}\salon_desk.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\salon_desk.exe"; Description: "Start Maqas"; Flags: nowait postinstall skipifsilent

; Intentionally no [UninstallDelete] and no [InstallDelete]: see DATA SAFETY.
