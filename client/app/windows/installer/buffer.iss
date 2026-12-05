; Inno Setup script for the Windows installer of OxwaldBuffer.
; Built in CI (.github/workflows/release.yml):
;   iscc /DAppVersion=1.1.0 /DSourceDir=<Release dir> /DOutputDir=<dir> buffer.iss
; AppId must never change: it lets a newer installer upgrade an existing
; installation in place (same folder, shortcuts, uninstaller entry).

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef AppBuildNumber
  #define AppBuildNumber "0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\build\installer"
#endif

[Setup]
AppId={{6F1B7C2E-4A3D-4E8B-9C51-2B7D0E3A9F14}
AppName=OxwaldBuffer
AppVersion={#AppVersion}
AppVerName=OxwaldBuffer {#AppVersion}
AppPublisher=OxwaldBuffer
DefaultDirName={autopf}\OxwaldBuffer
DefaultGroupName=OxwaldBuffer
DisableProgramGroupPage=yes
; New group name after the rename; the old "Buffer" group is removed below.
UsePreviousGroup=no
UninstallDisplayIcon={app}\OxwaldBuffer.exe
OutputDir={#OutputDir}
OutputBaseFilename=OxwaldBuffer-{#AppVersion}-windows-setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Per-user install by default (no admin needed); the user may switch to all users.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
; Close a running OxwaldBuffer (it lives in the tray) before upgrading files.
CloseApplications=force
RestartApplications=no

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[InstallDelete]
; Upgrading from 1.1.0, when the app was called "Buffer" (Buffer.exe) and its
; Start menu group was "Buffer".
Type: files; Name: "{app}\Buffer.exe"
Type: files; Name: "{autoprograms}\Buffer\*Buffer*.lnk"
Type: dirifempty; Name: "{autoprograms}\Buffer"
Type: files; Name: "{autodesktop}\Buffer.lnk"

[Registry]
Root: HKA; Subkey: "Software\Oxwald\OxwaldBuffer"; ValueType: dword; ValueName: "BuildNumber"; ValueData: "{#AppBuildNumber}"; Flags: uninsdeletevalue

[Icons]
Name: "{group}\OxwaldBuffer"; Filename: "{app}\OxwaldBuffer.exe"
Name: "{group}\{cm:UninstallProgram,OxwaldBuffer}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\OxwaldBuffer"; Filename: "{app}\OxwaldBuffer.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\OxwaldBuffer.exe"; Description: "{cm:LaunchProgram,OxwaldBuffer}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{cmd}"; Parameters: "/C taskkill /IM OxwaldBuffer.exe /F"; Flags: runhidden; RunOnceId: "KillBuffer"
