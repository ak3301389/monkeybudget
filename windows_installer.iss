; Inno Setup script for Home Budget (Windows)
; Build with: ISCC.exe /DMyAppVersion=X.Y.Z windows_installer.iss

#define MyAppName "Бухгалтерия"
#ifndef MyAppVersion
  #define MyAppVersion "1.0.0"
#endif
#define MyAppExeName "home_budget.exe"

[Setup]
AppId={{9E7B2C41-6B0F-4E3A-9C7D-5A1F2D8E4B63}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
DefaultDirName={autopf}\HomeBudget
DefaultGroupName=Бухгалтерия
DisableProgramGroupPage=yes
ArchitecturesInstallIn64BitMode=x64compatible
ArchitecturesAllowed=x64compatible
OutputDir=release
OutputBaseFilename=HomeBudget_Setup_v{#MyAppVersion}
SetupIconFile=windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=admin
CloseApplications=force
CloseApplicationsFilter=home_budget.exe

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Бухгалтерия"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\Бухгалтерия"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Запустить Бухгалтерия"; Flags: nowait postinstall
