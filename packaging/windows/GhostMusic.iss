#ifndef MyAppVersion
  #define MyAppVersion "1.2.9"
#endif

#define MyAppName "GhostMusicV2"
#define MyAppPublisher "BryamContreras"
#define MyAppURL "https://github.com/BryamContreras/GhostMusic"
#define MyAppExeName "ghost_music_v2.exe"
#define MyAppUserModelId "GhostMusicV2.Desktop"
#define BundleDir "..\..\build\windows\x64\runner\Release"
#define AppIcon "..\..\windows\runner\resources\app_icon.ico"

[Setup]
AppId={{9D8D7FE2-5D3C-4CCD-C5FB-8CF51E5B00C8}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}/issues
AppUpdatesURL={#MyAppURL}/releases
DefaultDirName={autopf}\GhostMusicV2
DefaultGroupName=GhostMusicV2
DisableProgramGroupPage=yes
AllowNoIcons=no
PrivilegesRequired=lowest
MinVersion=10.0
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile={#AppIcon}
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName}
OutputDir=..\..\dist
OutputBaseFilename=GhostMusicV2-{#MyAppVersion}-Windows-x64-Setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ShowLanguageDialog=yes
UsePreviousLanguage=yes
UsePreviousTasks=no
CloseApplications=yes
CloseApplicationsFilter={#MyAppExeName}
RestartApplications=no
SetupLogging=yes
ChangesAssociations=yes
VersionInfoVersion={#MyAppVersion}.0
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription={#MyAppName} installer
VersionInfoProductName={#MyAppName}
VersionInfoProductVersion={#MyAppVersion}

[Languages]
Name: "spanish"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
english.AdditionalShortcuts=Additional shortcuts:
english.CreateDesktopShortcut=Create a &desktop shortcut
spanish.AdditionalShortcuts=Accesos directos adicionales:
spanish.CreateDesktopShortcut=Crear un acceso directo en el &escritorio

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopShortcut}"; GroupDescription: "{cm:AdditionalShortcuts}"; Flags: unchecked

[InstallDelete]
; Remove companion-runtime directories left by versions before the Dart clients.
Type: filesandordirs; Name: "{app}\tools"
Type: filesandordirs; Name: "{app}\scripts"

[Files]
Source: "{#BundleDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; AppUserModelID: "{#MyAppUserModelId}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; AppUserModelID: "{#MyAppUserModelId}"; Tasks: desktopicon

[Registry]
; Register Open With without taking over a user's existing CSV default.
Root: HKCU; Subkey: "Software\Classes\.csv\OpenWithProgids"; ValueType: string; ValueName: "GhostMusic.Csv"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\GhostMusic.Csv"; ValueType: string; ValueName: ""; ValueData: "CSV playlist"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\GhostMusic.Csv\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"",0"
Root: HKCU; Subkey: "Software\Classes\GhostMusic.Csv\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""%1"""
Root: HKCU; Subkey: "Software\Classes\ghostmusic"; ValueType: string; ValueName: ""; ValueData: "URL:GhostMusic Protocol"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\ghostmusic"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\ghostmusic\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"",0"
Root: HKCU; Subkey: "Software\Classes\ghostmusic\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""%1"""

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; WorkingDir: "{app}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
; Migration cleanup for releases that created Ghost's localhost certificate.
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand JABFAHIAcgBvAHIAQQBjAHQAaQBvAG4AUAByAGUAZgBlAHIAZQBuAGMAZQAgAD0AIAAnAFMAaQBsAGUAbgB0AGwAeQBDAG8AbgB0AGkAbgB1AGUAJwAKACQAYwBlAHIAdABpAGYAaQBjAGEAdABlAHMAIAA9ACAAQAAoAEcAZQB0AC0AQwBoAGkAbABkAEkAdABlAG0AIAAtAFAAYQB0AGgAIAAnAEMAZQByAHQAOgBcAEMAdQByAHIAZQBuAHQAVQBzAGUAcgBcAE0AeQAnACAAfAAgAFcAaABlAHIAZQAtAE8AYgBqAGUAYwB0ACAAewAgACQAXwAuAEYAcgBpAGUAbgBkAGwAeQBOAGEAbQBlACAALQBlAHEAIAAnAEIAUwB0AHIAZQBhAG0AIABMAG8AYwBhAGwAIABMAGkAdgBlACAATwB2AGUAcgBsAGEAeQAnACAALQBhAG4AZAAgACQAXwAuAFMAdQBiAGoAZQBjAHQAIAAtAGUAcQAgACcAQwBOAD0AbABvAGMAYQBsAGgAbwBzAHQAJwAgAC0AYQBuAGQAIAAkAF8ALgBJAHMAcwB1AGUAcgAgAC0AZQBxACAAJABfAC4AUwB1AGIAagBlAGMAdAAgAH0AKQAKAGYAbwByAGUAYQBjAGgAIAAoACQAYwBlAHIAdABpAGYAaQBjAGEAdABlACAAaQBuACAAJABjAGUAcgB0AGkAZgBpAGMAYQB0AGUAcwApACAAewAKACAAIAAkAHQAcgB1AHMAdABlAGQAUABhAHQAaAAgAD0AIAAnAEMAZQByAHQAOgBcAEMAdQByAHIAZQBuAHQAVQBzAGUAcgBcAFIAbwBvAHQAXAAnACAAKwAgACQAYwBlAHIAdABpAGYAaQBjAGEAdABlAC4AVABoAHUAbQBiAHAAcgBpAG4AdAAKACAAIABpAGYAIAAoAFQAZQBzAHQALQBQAGEAdABoACAALQBMAGkAdABlAHIAYQBsAFAAYQB0AGgAIAAkAHQAcgB1AHMAdABlAGQAUABhAHQAaAApACAAewAgAFIAZQBtAG8AdgBlAC0ASQB0AGUAbQAgAC0ATABpAHQAZQByAGEAbABQAGEAdABoACAAJAB0AHIAdQBzAHQAZQBkAFAAYQB0AGgAIAAtAEYAbwByAGMAZQAgAH0ACgAgACAAUgBlAG0AbwB2AGUALQBJAHQAZQBtACAALQBMAGkAdABlAHIAYQBsAFAAYQB0AGgAIAAkAGMAZQByAHQAaQBmAGkAYwBhAHQAZQAuAFAAUwBQAGEAdABoACAALQBGAG8AcgBjAGUACgB9AA=="; Flags: runhidden waituntilterminated
