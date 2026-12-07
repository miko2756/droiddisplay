; Use That Screen Windows installer (Inno Setup 6)
; Build locally from windows\:
;   cargo build --release
;   powershell -ExecutionPolicy Bypass -File installer\fetch-vdd.ps1   (bundled display driver)
;   iscc installer\usethatscreen.iss

#ifndef AppVersion
  #define AppVersion "0.2.3"
#endif

#ifndef OutputBaseFilename
  #define OutputBaseFilename "UseThatScreen-windows-x64-setup"
#endif

[Setup]
AppId={{E29101A6-456D-46F3-947A-C905CE9EABBD}
AppName=Use That Screen
AppVersion={#AppVersion}
AppVerName=Use That Screen {#AppVersion}
AppPublisher=Use That Screen
AppPublisherURL=https://usethatscreen.com/
AppSupportURL=https://github.com/efekurucay/usethatscreen/issues
AppUpdatesURL=https://github.com/efekurucay/usethatscreen/releases
DefaultDirName={autopf}\UseThatScreen
DefaultGroupName=Use That Screen
DisableProgramGroupPage=yes
AllowNoIcons=yes
LicenseFile=..\..\LICENSE
OutputDir=out
OutputBaseFilename={#OutputBaseFilename}
SetupIconFile=..\assets\app.ico
WizardSmallImageFile=..\assets\wizard-small.bmp
UninstallDisplayIcon={app}\usethatscreen-gui.exe
UninstallDisplayName=Use That Screen
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ChangesEnvironment=yes
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Messages]
WelcomeLabel2=This will install Use That Screen on your PC so you can use any Android phone or tablet as a second monitor, touch screen, and pen tablet.%n%nSetup can also install the open-source Virtual Display Driver for an extended desktop (Windows asks for administrator permission), and the optional USB tools.
WizardSelectTasks=Customize Your Setup
SelectTasksDesc=Choose the extras you want to include.
SelectTasksLabel2=Recommended options are already checked. Click Next when you're ready.
FinishedHeadingLabel=Use That Screen is ready!
FinishedLabel=Use That Screen has been installed on your computer.%n%nOpen Use That Screen on your Android device to connect over Wi-Fi or USB.%n%nThe virtual display turns on when a device connects and off when it disconnects. You can also switch it from the app or its tray menu.

[Tasks]
Name: "installvdd"; Description: "Install the virtual display driver for an extended desktop (asks for administrator permission)"; GroupDescription: "Display & USB setup:"
Name: "vddresolutions"; Description: "Add Android tablet && phone resolutions to the virtual display"; GroupDescription: "Display & USB setup:"; Check: ShouldOfferVddResolutions
Name: "installadb"; Description: "Enable USB cable connections (installs Android Platform-Tools / adb via winget)"; GroupDescription: "Display & USB setup:"; Check: ShouldOfferAdbInstall
Name: "autostart"; Description: "Launch Use That Screen automatically when Windows starts"; GroupDescription: "Shortcuts & startup:"; Flags: unchecked
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts & startup:"; Flags: unchecked
Name: "addtopath"; Description: "Add the command-line tool (usethatscreen-win) to PATH"; GroupDescription: "Developer tools:"

[Files]
Source: "..\target\release\usethatscreen-gui.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\target\release\usethatscreen-win.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "add-vdd-resolutions.ps1"; DestDir: "{tmp}"; Flags: deleteafterinstall; Tasks: vddresolutions
; Virtual Display Driver (MIT, github.com/VirtualDrivers/Virtual-Display-Driver), signed package
; fetched by fetch-vdd.ps1. Kept in {app}\driver so the uninstaller can remove it.
Source: "vdd\MttVDD.inf"; DestDir: "{app}\driver"; Flags: ignoreversion; Tasks: installvdd
Source: "vdd\MttVDD.cat"; DestDir: "{app}\driver"; Flags: ignoreversion; Tasks: installvdd
Source: "vdd\MttVDD.dll"; DestDir: "{app}\driver"; Flags: ignoreversion; Tasks: installvdd
Source: "vdd\vdd_settings.xml"; DestDir: "{app}\driver"; Flags: ignoreversion; Tasks: installvdd
Source: "add-vdd-resolutions.ps1"; DestDir: "{app}\driver"; Flags: ignoreversion; Tasks: installvdd
Source: "install-vdd.ps1"; DestDir: "{app}\driver"; Flags: ignoreversion; Tasks: installvdd
Source: "uninstall-vdd.ps1"; DestDir: "{app}\driver"; Flags: ignoreversion; Tasks: installvdd

[Icons]
Name: "{group}\Use That Screen"; Filename: "{app}\usethatscreen-gui.exe"; Comment: "Turn an Android phone or tablet into a second monitor"
Name: "{group}\Uninstall Use That Screen"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Use That Screen"; Filename: "{app}\usethatscreen-gui.exe"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "UseThatScreen"; ValueData: """{app}\usethatscreen-gui.exe"""; Flags: uninsdeletevalue; Tasks: autostart

[Run]
Filename: "{localappdata}\Microsoft\WindowsApps\winget.exe"; Parameters: "install --id=Google.PlatformTools -e --accept-source-agreements --accept-package-agreements"; StatusMsg: "Installing Android Platform-Tools (adb) via winget..."; Flags: waituntilterminated; Tasks: installadb
Filename: "{app}\usethatscreen-gui.exe"; Description: "{cm:LaunchProgram,Use That Screen}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: files; Name: "{userappdata}\UseThatScreen\host.json"; Check: not IsAdminInstallMode
Type: files; Name: "{userappdata}\UseThatScreen\host.json.lock"; Check: not IsAdminInstallMode
Type: files; Name: "{userappdata}\UseThatScreen\host.json.tmp"; Check: not IsAdminInstallMode
Type: dirifempty; Name: "{userappdata}\UseThatScreen"; Check: not IsAdminInstallMode

[Code]
const
  InstallerKey = 'Software\UseThatScreen\Installer';
  PathValueName = 'AddedPath';

function HasWinget: Boolean;
begin
  Result := FileExists(ExpandConstant('{localappdata}\Microsoft\WindowsApps\winget.exe'));
end;

function IsAdbInstalled: Boolean;
var
  EnvPath, Entry: String;
  P: Integer;
begin
  Result :=
    FileExists(ExpandConstant('{localappdata}\Android\Sdk\platform-tools\adb.exe')) or
    FileExists(ExpandConstant('{localappdata}\Microsoft\WinGet\Links\adb.exe')) or
    FileExists('C:\ProgramData\chocolatey\bin\adb.exe') or
    FileExists(ExpandConstant('{%USERPROFILE}\scoop\shims\adb.exe')) or
    FileExists('C:\platform-tools\adb.exe');
  if Result then
    Exit;

  EnvPath := GetEnv('PATH');
  while Length(EnvPath) > 0 do
  begin
    P := Pos(';', EnvPath);
    if P > 0 then
    begin
      Entry := Copy(EnvPath, 1, P - 1);
      Delete(EnvPath, 1, P);
    end
    else
    begin
      Entry := EnvPath;
      EnvPath := '';
    end;
    if (Entry <> '') and FileExists(AddBackslash(Entry) + 'adb.exe') then
    begin
      Result := True;
      Exit;
    end;
  end;
end;

function ShouldOfferVddResolutions: Boolean;
begin
  // The bundled driver install creates the settings file, so always offer it.
  Result := True;
end;

function PowerShellExe: String;
begin
  // An elevated ShellExec may start the SysWOW64 copy; the scripts re-launch themselves in
  // 64-bit PowerShell so their HKLM writes reach the 64-bit registry view.
  Result := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
end;

function SetupInstalledVdd: Boolean;
begin
  Result := FileExists(ExpandConstant('{app}\driver\setup-installed-driver.flag')) or
    RegValueExists(HKLM32, 'SOFTWARE\UseThatScreen', 'InstalledVdd');
end;

// Runs a PowerShell script with administrator rights: directly in an admin install,
// otherwise through a UAC prompt. Returns the script's exit code, or -1 if it did not run.
function RunScriptElevated(Script, Args: String): Integer;
var
  Params: String;
  ResultCode: Integer;
begin
  Params := '-NoProfile -ExecutionPolicy Bypass -File "' + Script + '" ' + Args;
  if IsAdminInstallMode then
  begin
    if not Exec(PowerShellExe, Params, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
      ResultCode := -1;
  end
  else
  begin
    if not ShellExec('runas', PowerShellExe, Params, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
      ResultCode := -1;
  end;
  Result := ResultCode;
end;

function ShouldOfferAdbInstall: Boolean;
begin
  Result := (not IsAdbInstalled) and HasWinget;
end;

procedure GetEnvRootAndKey(var RootKey: Integer; var SubKey: String);
begin
  if IsAdminInstallMode then
  begin
    RootKey := HKEY_LOCAL_MACHINE;
    SubKey := 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment';
  end
  else
  begin
    RootKey := HKEY_CURRENT_USER;
    SubKey := 'Environment';
  end;
end;

procedure AddToPath(Dir: String);
var
  RootKey: Integer;
  SubKey, PathVal, LowerPath, LowerDir: String;
begin
  GetEnvRootAndKey(RootKey, SubKey);
  if not RegQueryStringValue(RootKey, SubKey, 'Path', PathVal) then
    PathVal := '';

  LowerPath := ';' + Lowercase(PathVal) + ';';
  LowerDir := ';' + Lowercase(Dir) + ';';
  if Pos(LowerDir, LowerPath) > 0 then
    Exit;

  if PathVal <> '' then
    PathVal := PathVal + ';';
  PathVal := PathVal + Dir;
  if RegWriteStringValue(RootKey, InstallerKey, PathValueName, Dir) then
    if not RegWriteExpandStringValue(RootKey, SubKey, 'Path', PathVal) then
      RegDeleteValue(RootKey, InstallerKey, PathValueName);
end;

procedure RemoveFromPath;
var
  RootKey: Integer;
  SubKey, PathVal, Dir: String;
  P: Integer;
begin
  GetEnvRootAndKey(RootKey, SubKey);
  if RegQueryStringValue(RootKey, InstallerKey, PathValueName, Dir) and
    RegQueryStringValue(RootKey, SubKey, 'Path', PathVal) then
  begin
    PathVal := ';' + PathVal + ';';
    P := Pos(';' + Lowercase(Dir) + ';', Lowercase(PathVal));
    if P > 0 then
    begin
      Delete(PathVal, P, Length(Dir) + 1);
      Delete(PathVal, Length(PathVal), 1);
      Delete(PathVal, 1, 1);
      if not RegWriteExpandStringValue(RootKey, SubKey, 'Path', PathVal) then
        Exit;
    end;
  end;
  RegDeleteValue(RootKey, InstallerKey, PathValueName);
  RegDeleteKeyIfEmpty(RootKey, InstallerKey);
  RegDeleteKeyIfEmpty(RootKey, 'Software\UseThatScreen');
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  ResultCode: Integer;
  Args: String;
begin
  if CurStep <> ssPostInstall then
    Exit;

  if WizardIsTaskSelected('addtopath') then
    AddToPath(ExpandConstant('{app}'));

  if WizardIsTaskSelected('installvdd') then
  begin
    WizardForm.StatusLabel.Caption := 'Installing the virtual display driver...';
    Args := '-AppDir "' + ExpandConstant('{app}') + '" -StartOff';
    if WizardIsTaskSelected('vddresolutions') then
      Args := Args + ' -AddResolutions';
    ResultCode := RunScriptElevated(ExpandConstant('{app}\driver\install-vdd.ps1'), Args);
    if ResultCode <> 0 then
      SuppressibleMsgBox('Setup could not install the virtual display driver (code ' + IntToStr(ResultCode) +
        '). Use That Screen will mirror your screen instead. Details: %TEMP%\UseThatScreen-vdd-install.log',
        mbError, MB_OK, IDOK);
  end
  else if WizardIsTaskSelected('vddresolutions') and FileExists('C:\VirtualDisplayDriver\vdd_settings.xml') then
  begin
    if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
      '-NoProfile -ExecutionPolicy Bypass -File "' +
      ExpandConstant('{tmp}\add-vdd-resolutions.ps1') + '"', '', SW_HIDE,
      ewWaitUntilTerminated, ResultCode) or (ResultCode <> 0) then
      SuppressibleMsgBox('Setup could not add display resolutions. Configure them in Virtual Driver Control and reload the driver.',
        mbError, MB_OK, IDOK);
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Script: String;
begin
  // Before files are deleted: remove the driver if Setup installed it.
  if (CurUninstallStep = usUninstall) and SetupInstalledVdd then
  begin
    Script := ExpandConstant('{app}\driver\uninstall-vdd.ps1');
    if FileExists(Script) then
      RunScriptElevated(Script, '-AppDir "' + ExpandConstant('{app}') + '"');
  end;
  if CurUninstallStep = usPostUninstall then
    RemoveFromPath;
end;
