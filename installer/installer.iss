; Inno Setup - مثبّت برنامج متابعة الطلاب
[Setup]
AppName=متابعة الطلاب والمقررات
AppVersion=1.0.0
DefaultDirName={autopf}\UOK Students
DefaultGroupName=متابعة الطلاب
OutputDir=Output
OutputBaseFilename=UOK_Setup
Compression=lzma2
SolidCompression=yes
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest

[Languages]
Name: "arabic"; MessagesFile: "compiler:Languages\Arabic.isl"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{group}\متابعة الطلاب"; Filename: "{app}\uok_students.exe"
Name: "{autodesktop}\متابعة الطلاب"; Filename: "{app}\uok_students.exe"

[Run]
Filename: "{app}\uok_students.exe"; Description: "تشغيل البرنامج"; Flags: nowait postinstall skipifsilent
