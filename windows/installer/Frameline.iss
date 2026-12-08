; Inno Setup script for Bildfang for Windows (built by .github/workflows/windows-app.yml)
#ifndef AppVersion
  #define AppVersion "1.6.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\publish"
#endif

[Setup]
AppId={{6B2E1F4C-8C1A-4E0B-9F5D-3A7C2B9E0F11}
AppName=Bildfang
AppVersion={#AppVersion}
AppVerName=Bildfang {#AppVersion}
AppPublisher=Shot by Haris
DefaultDirName={autopf}\Bildfang
DefaultGroupName=Bildfang
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\dist
OutputBaseFilename=Bildfang-Setup
SetupIconFile=..\src\Frameline.App\Assets\Frameline.ico
UninstallDisplayIcon={app}\Bildfang.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
LicenseFile=..\..\legal\EULA.txt
MinVersion=10.0

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\..\legal\EULA.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\legal\THIRD-PARTY-NOTICES.txt"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\Bildfang"; Filename: "{app}\Bildfang.exe"
Name: "{autodesktop}\Bildfang"; Filename: "{app}\Bildfang.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\Bildfang.exe"; Description: "{cm:LaunchProgram,Bildfang}"; Flags: nowait postinstall skipifsilent
