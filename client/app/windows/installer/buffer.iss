; Inno Setup script for the Windows installer of Remote Buffer.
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
AppName=Remote Buffer
AppVersion={#AppVersion}
AppVerName=Remote Buffer {#AppVersion}
AppPublisher=Remote Buffer
DefaultDirName={autopf}\Remote Buffer
DefaultGroupName=Remote Buffer
DisableProgramGroupPage=yes
; New group name after the rename; the old "Buffer" group is removed below.
UsePreviousGroup=no
UninstallDisplayIcon={app}\RemoteBuffer.exe
OutputDir={#OutputDir}
OutputBaseFilename=RemoteBuffer-{#AppVersion}-windows-setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Per-user install by default (no admin needed); the user may switch to all users.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
; Close a running Remote Buffer (it lives in the tray) before upgrading files.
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

[Icons]
Name: "{group}\Remote Buffer"; Filename: "{app}\RemoteBuffer.exe"
Name: "{group}\{cm:UninstallProgram,Remote Buffer}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Remote Buffer"; Filename: "{app}\RemoteBuffer.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\RemoteBuffer.exe"; Description: "{cm:LaunchProgram,Remote Buffer}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{cmd}"; Parameters: "/C taskkill /IM RemoteBuffer.exe /F"; Flags: runhidden; RunOnceId: "KillBuffer"
