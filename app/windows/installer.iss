; Makes the Windows installer, with Inno Setup 6:
;   iscc /DAppVersion=1.2.3 app\windows\installer.iss
; It installs for the current user only, so it needs no administrator rights.

#ifndef AppVersion
  #error Pass the version with /DAppVersion
#endif

[Setup]
; Windows finds the installed copy by this ID, so it must never change.
AppId={{6E0C1B0B-5C52-4E0A-9D3E-0B6B1F1E7A47}
AppName=FerryDrop
AppVersion={#AppVersion}
AppPublisher=DeepCraft
VersionInfoVersion={#AppVersion}
PrivilegesRequired=lowest
DefaultDirName={autopf}\FerryDrop
DisableDirPage=yes
DisableProgramGroupPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
CloseApplications=yes
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\ferrydrop.exe
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
OutputDir=..\..
OutputBaseFilename=FerryDrop-Windows-Setup

[Tasks]
Name: desktopicon; Description: "{cm:CreateDesktopIcon}"

[InstallDelete]
; Files that a newer version no longer has.
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{autoprograms}\FerryDrop"; Filename: "{app}\ferrydrop.exe"
Name: "{autodesktop}\FerryDrop"; Filename: "{app}\ferrydrop.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\ferrydrop.exe"; Description: "{cm:LaunchProgram,FerryDrop}"; Flags: nowait postinstall skipifsilent
