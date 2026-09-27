; Inno Setup script for the Windows installer of Buffer.
; Built in CI (.github/workflows/release.yml):
;   iscc /DAppVersion=1.1.0 /DSourceDir=<Release dir> /DOutputDir=<dir> buffer.iss
; AppId must never change: it lets a newer installer upgrade an existing
; installation in place (same folder, shortcuts, uninstaller entry).

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\build\installer"
#endif

[Setup]
AppId={{6F1B7C2E-4A3D-4E8B-9C51-2B7D0E3A9F14}
AppName=Buffer
AppVersion={#AppVersion}
AppVerName=Buffer {#AppVersion}
AppPublisher=Buffer
DefaultDirName={autopf}\Buffer
DefaultGroupName=Buffer
DisableProgramGroupPage=yes
UninstallDisplayIcon={app}\Buffer.exe
OutputDir={#OutputDir}
OutputBaseFilename=Buffer-{#AppVersion}-windows-setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Per-user install by default (no admin needed); the user may switch to all users.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
; Close a running Buffer (it lives in the tray) before upgrading files.
CloseApplications=force
RestartApplications=no

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Buffer"; Filename: "{app}\Buffer.exe"
Name: "{group}\{cm:UninstallProgram,Buffer}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Buffer"; Filename: "{app}\Buffer.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\Buffer.exe"; Description: "{cm:LaunchProgram,Buffer}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{cmd}"; Parameters: "/C taskkill /IM Buffer.exe /F"; Flags: runhidden; RunOnceId: "KillBuffer"
