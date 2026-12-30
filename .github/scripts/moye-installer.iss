#define MyAppName "墨叶 Moye"
#define MyAppVersion GetEnv("MOYE_VERSION")
#define MyBuildNumber GetEnv("MOYE_BUILD")
#define MoyeRoot GetEnv("MOYE_ROOT")

[Setup]
AppId={{C153A887-B6CB-4A18-A8B9-01E5B3942D2B}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion} ({#MyBuildNumber})
AppPublisher=Moye
DefaultDirName={localappdata}\Programs\Moye
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#MoyeRoot}\dist
OutputBaseFilename=Moye-{#MyAppVersion}-{#MyBuildNumber}-Windows-x64-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
VersionInfoVersion={#MyAppVersion}.{#MyBuildNumber}
VersionInfoProductName={#MyAppName}
UninstallDisplayIcon={app}\moye.exe
SetupLogging=yes

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "附加选项："; Flags: unchecked

[Files]
Source: "{#MoyeRoot}\app\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\moye.exe"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\moye.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\moye.exe"; Description: "启动 {#MyAppName}"; Flags: nowait postinstall skipifsilent
