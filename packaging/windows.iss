; The installer for Windows, from the same files as the portable folder:
;   iscc /DVersion=<version> /DFiles=<unpacked portable folder> /O<output folder> packaging\windows.iss
; For the present user and without administrator rights. The folder `user` stays out: without it the program keeps its settings where
; Windows wants them (app/lib/src/desktop/folders.dart).
; Silent: setup.exe /VERYSILENT /SUPPRESSMSGBOXES /DIR=<folder> /TASKS=desktop,openwith
;         unins000.exe /VERYSILENT /SUPPRESSMSGBOXES [/DELETESETTINGS]

#define Program "rife-player.exe"

[Setup]
AppId={{4F3D3E0B-6B0C-4C0E-9C1B-6D0B0F6E7A51}
AppName=rife.cpp
AppVersion={#Version}
AppVerName=rife.cpp {#Version}
AppPublisher=playeriv65
VersionInfoVersion={#Version}
DefaultDirName={autopf}\rife.cpp
DisableDirPage=no
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputBaseFilename=rife.cpp-{#Version}-windows-x64-setup
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#Program}
UninstallDisplayName=rife.cpp
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
ChangesAssociations=yes
CloseApplications=yes

[Languages]
Name: en; MessagesFile: compiler:Default.isl
Name: zh; MessagesFile: compiler:Languages\ChineseSimplified.isl

[CustomMessages]
en.OpenWith=Offer rife.cpp under "Open with" for videos
zh.OpenWith=在视频的“打开方式”里列出 rife.cpp
en.DeleteSettings=Delete the settings of rife.cpp too?
zh.DeleteSettings=同时删除 rife.cpp 的设置？

[Tasks]
Name: desktop; Description: {cm:CreateDesktopIcon}
Name: openwith; Description: {cm:OpenWith}; Flags: unchecked

[InstallDelete]
; Of an older version: files that this one does not have any more
Type: filesandordirs; Name: {app}\data; Check: Updates
Type: filesandordirs; Name: {app}\player; Check: Updates
Type: filesandordirs; Name: {app}\tools; Check: Updates

[Files]
Source: {#Files}\*; DestDir: {app}; Excludes: \user; Flags: recursesubdirs ignoreversion

[Icons]
Name: {autoprograms}\rife.cpp; Filename: {app}\{#Program}
Name: {autodesktop}\rife.cpp; Filename: {app}\{#Program}; Tasks: desktop

[Registry]
#define Class "Software\Classes\Applications\" + Program
Root: HKA; Subkey: {#Class}; ValueType: string; ValueName: FriendlyAppName; ValueData: rife.cpp; Flags: uninsdeletekey; Tasks: openwith
Root: HKA; Subkey: {#Class}\shell\open\command; ValueType: string; ValueData: """{app}\{#Program}"" ""%1"""; Tasks: openwith
#define Type(str Ending) \
  "Root: HKA; Subkey: " + Class + "\SupportedTypes; ValueType: string; ValueName: ." + Ending + "; ValueData: """"; Tasks: openwith" + NewLine + \
  "Root: HKA; Subkey: Software\Classes\." + Ending + "\OpenWithList\" + Program + "; Flags: uninsdeletekey; Tasks: openwith"
#emit Type("mp4")
#emit Type("mkv")
#emit Type("webm")
#emit Type("mov")
#emit Type("m4v")
#emit Type("avi")
#emit Type("ts")
#emit Type("m2ts")
#emit Type("wmv")
#emit Type("flv")

[Run]
Filename: {app}\{#Program}; Description: {cm:LaunchProgram,rife.cpp}; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; Python writes its compiled files into them
Type: filesandordirs; Name: {app}\player
Type: filesandordirs; Name: {localappdata}\rife.cpp

[Code]
// Whether the folder has an older version; else it may have folders of these names that are not ours
function Updates: Boolean;
begin
  Result := FileExists(ExpandConstant('{app}\{#Program}'));
end;

function Asked: Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
    if CompareText(ParamStr(I), '/DELETESETTINGS') = 0 then
      Result := True;
end;

procedure CurUninstallStepChanged(Step: TUninstallStep);
begin
  if Step <> usUninstall then
    Exit;
  if Asked or (not UninstallSilent and (MsgBox(CustomMessage('DeleteSettings'), mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES)) then
    DelTree(ExpandConstant('{userappdata}\rife.cpp'), True, True, True);
end;
