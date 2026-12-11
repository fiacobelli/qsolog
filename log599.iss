[Setup]
AppName=Log599
AppVersion=1.1.0
AppPublisher=Francisco Iacobelli
AppPublisherURL=https://fiacobelli.github.io/qsolog/
DefaultDirName={autopf}\Log599
DefaultGroupName=Log599
OutputDir=.\installer
OutputBaseFilename=Log599Setup
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
SetupIconFile=windows\runner\resources\app_icon.ico
ArchitecturesInstallIn64BitMode=x64compatible
ArchitecturesAllowed=x64compatible

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a &desktop shortcut"; GroupDescription: "Additional icons:"

[Files]
Source: "build\windows\x64\runner\Release\log599.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "build\windows\x64\runner\Release\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "build\windows\x64\runner\Release\data\*"; DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "redist\msvcp140.dll"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist
Source: "redist\vcruntime140.dll"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist
Source: "redist\vcruntime140_1.dll"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist

[Icons]
Name: "{group}\Log599"; Filename: "{app}\log599.exe"; WorkingDir: "{app}"
Name: "{group}\Uninstall Log599"; Filename: "{uninstallexe}"
Name: "{commondesktop}\Log599"; Filename: "{app}\log599.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\log599.exe"; WorkingDir: "{app}"; Description: "Launch Log599"; Flags: nowait postinstall skipifsilent
