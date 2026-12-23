; The installer for Windows, from the same files as the portable folder:
;   iscc /DVersion=<version> /DFiles=<unpacked portable folder> /O<output folder> app\windows\installer\rife_cpp.iss
; For the present user and without administrator rights. The folder `user` stays out: without it the program keeps its settings where
; Windows wants them (app/lib/src/desktop/folders.dart).
; Behaves like the installer of AID Diary, the author's other program.
; Silent: setup.exe /VERYSILENT /SUPPRESSMSGBOXES /DIR=<folder> /TASKS=desktopicon,openwith,addtopath
;         unins000.exe /VERYSILENT /SUPPRESSMSGBOXES [/DELETESETTINGS]

#define Program "rife-player.exe"

[Setup]
; Must never change: by it a newer installer finds the older version
AppId={{4F3D3E0B-6B0C-4C0E-9C1B-6D0B0F6E7A51}
AppName=rife.cpp
AppVersion={#Version}
AppVerName=rife.cpp {#Version}
AppPublisher=playeriv65
AppPublisherURL=https://github.com/playeriv65/rife.cpp
AppSupportURL=https://github.com/playeriv65/rife.cpp
VersionInfoVersion={#Version}
VersionInfoProductName=rife.cpp
VersionInfoProductTextVersion={#Version}
VersionInfoCompany=playeriv65
VersionInfoCopyright=Copyright 2026 playeriv65
VersionInfoDescription=rife.cpp, installer
DefaultDirName={autopf}\rife.cpp
DisableDirPage=no
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputBaseFilename=rife.cpp-{#Version}-windows-x64-setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#Program}
UninstallDisplayName=rife.cpp
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
ChangesAssociations=yes
ChangesEnvironment=yes
CloseApplications=force
RestartApplications=no

[Languages]
Name: en; MessagesFile: compiler:Default.isl
; Inno Setup 6 does not come with this one; from its repository, tag is-6_7_1, Files/Languages/Unofficial
Name: zh; MessagesFile: ChineseSimplified.isl

[CustomMessages]
en.OpenWith=Offer rife.cpp under "Open with" for videos
zh.OpenWith=在视频的“打开方式”里列出 rife.cpp
en.AddToPath=Add the command line program rife to PATH
zh.AddToPath=把命令行程序 rife 加入 PATH
en.DeleteSettings=Delete the settings of rife.cpp too?
zh.DeleteSettings=同时删除 rife.cpp 的设置？

[Tasks]
Name: desktopicon; Description: {cm:CreateDesktopIcon}; GroupDescription: {cm:AdditionalIcons}; Flags: unchecked
Name: openwith; Description: {cm:OpenWith}; Flags: unchecked
Name: addtopath; Description: {cm:AddToPath}; Flags: unchecked

[InstallDelete]
; Of an older version: files that this one does not have any more
Type: filesandordirs; Name: {app}\data; Check: Updates
Type: filesandordirs; Name: {app}\player; Check: Updates
Type: filesandordirs; Name: {app}\tools; Check: Updates

[Files]
Source: {#Files}\*; DestDir: {app}; Excludes: \user; Flags: recursesubdirs ignoreversion

[Icons]
Name: {autoprograms}\rife.cpp; Filename: {app}\{#Program}
Name: {autodesktop}\rife.cpp; Filename: {app}\{#Program}; Tasks: desktopicon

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

// The user's PATH with Folder as its last entry, or without it
procedure SetOnPath(Folder: String; Present: Boolean);
var
  Path, Item, Others: String;
  Split: Integer;
begin
  if not RegQueryStringValue(HKCU, 'Environment', 'Path', Path) then
    Path := '';
  Others := '';
  while Path <> '' do
  begin
    Split := Pos(';', Path);
    if Split = 0 then
      Split := Length(Path) + 1;
    Item := Copy(Path, 1, Split - 1);
    Delete(Path, 1, Split);
    if (Item <> '') and (CompareText(RemoveBackslashUnlessRoot(Item), Folder) <> 0) then
      Others := Others + Item + ';';
  end;
  if Present then
    Others := Others + Folder;
  RegWriteExpandStringValue(HKCU, 'Environment', 'Path', Others);
end;

procedure CurStepChanged(Step: TSetupStep);
begin
  if Step = ssPostInstall then
    SetOnPath(ExpandConstant('{app}\tools'), WizardIsTaskSelected('addtopath'));
end;

procedure CurUninstallStepChanged(Step: TUninstallStep);
begin
  if Step <> usUninstall then
    Exit;
  SetOnPath(ExpandConstant('{app}\tools'), False);
  if Asked or (not UninstallSilent and (MsgBox(CustomMessage('DeleteSettings'), mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES)) then
    DelTree(ExpandConstant('{userappdata}\rife.cpp'), True, True, True);
end;
