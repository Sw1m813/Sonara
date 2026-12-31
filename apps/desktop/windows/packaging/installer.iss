; Windows installer (Inno Setup 6). CI usage:
;   iscc /DAppVersion=3.0.0 /DAppArch=x64 /DSourceDir=<absolute Release directory> \
;     /DOutputBaseFilename=<output base name> windows\packaging\installer.iss

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef AppArch
  #define AppArch "x64"
#endif
#define AppUserModelId "Sw1m813.Sonara"

[Setup]
AppId={{B7A8E4D2-3C91-4F6E-9A25-8D41F2C6E901}
AppName=Sonara
AppVersion={#AppVersion}
AppPublisher=Sw1m813, Rhinemor & 9mb-Project
AppPublisherURL=https://github.com/Sw1m813/Sonara
AppSupportURL=https://github.com/Sw1m813/Sonara/issues
AppUpdatesURL=https://github.com/Sw1m813/Sonara/releases
DefaultDirName={autopf}\Sonara
DefaultGroupName=Sonara
DisableProgramGroupPage=yes
LicenseFile=..\..\LICENSE
OutputDir=..\..\dist
#ifdef OutputBaseFilename
OutputBaseFilename={#OutputBaseFilename}
#elif AppArch == "arm64"
OutputBaseFilename=Sonara-{#AppVersion}-windows-arm64-setup
#elif AppArch == "x64"
OutputBaseFilename=Sonara-{#AppVersion}-windows-x64-setup
#else
#error Unsupported AppArch; expected x64 or arm64
#endif
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\Sonara.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
#if AppArch == "arm64"
; Inno Setup 6.3 architecture identifier for native Arm64 Windows.
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
#elif AppArch == "x64"
; x64compatible also permits x64 emulation on Arm64 Windows, preserving the
; behavior of existing x64 installers.
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
#else
#error Unsupported AppArch; expected x64 or arm64
#endif
PrivilegesRequiredOverridesAllowed=dialog
; Restart Manager matches files being replaced, including loaded runtime data.
; Ask applications to exit normally so unrelated work can be saved.
CloseApplications=yes
CloseApplicationsFilter=*.exe,*.dll,app.so,icudtl.dat
SetupLogging=yes
RestartApplications=yes
UsePreviousAppDir=yes
UsePreviousGroup=yes
UsePreviousTasks=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[InstallDelete]
; Only retire files installed by the previous version during an in-place upgrade.
Type: files; Name: "{app}\YesPlayMusic.exe"; Check: IsUpgrade
Type: files; Name: "{autoprograms}\MusicPlayerNext.lnk"; Check: IsUpgrade
Type: files; Name: "{autodesktop}\MusicPlayerNext.lnk"; Check: IsUpgrade

[Files]
#ifdef SourceDir
Source: "{#SourceDir}\*"; DestDir: "{app}"; Excludes: "\YesPlayMusic.exe"; Flags: ignoreversion recursesubdirs createallsubdirs
#elif AppArch == "arm64"
Source: "..\..\build\windows\arm64\runner\Release\*"; DestDir: "{app}"; Excludes: "\YesPlayMusic.exe"; Flags: ignoreversion recursesubdirs createallsubdirs
#elif AppArch == "x64"
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Excludes: "\YesPlayMusic.exe"; Flags: ignoreversion recursesubdirs createallsubdirs
#else
#error Unsupported AppArch; expected x64 or arm64
#endif

[Icons]
Name: "{autoprograms}\Sonara"; Filename: "{app}\Sonara.exe"; AppUserModelID: "{#AppUserModelId}"
Name: "{autodesktop}\Sonara"; Filename: "{app}\Sonara.exe"; AppUserModelID: "{#AppUserModelId}"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\{#AppUserModelId}"; ValueType: string; ValueName: "DisplayName"; ValueData: "Sonara"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\{#AppUserModelId}"; ValueType: string; ValueName: "IconUri"; ValueData: "{app}\data\flutter_assets\assets\app_icon.png"; Flags: uninsdeletekey

[Run]
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Sonara Connect TCP"""; Flags: runhidden waituntilterminated
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Sonara Connect UDP"""; Flags: runhidden waituntilterminated
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Sonara Connect mDNS"""; Flags: runhidden waituntilterminated
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""Sonara Connect TCP"" dir=in action=allow profile=any protocol=TCP localport=37421 program=""{app}\Sonara.exe"""; Flags: runhidden waituntilterminated
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""Sonara Connect UDP"" dir=in action=allow profile=any protocol=UDP localport=37422 program=""{app}\Sonara.exe"""; Flags: runhidden waituntilterminated
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""Sonara Connect mDNS"" dir=in action=allow profile=any protocol=UDP localport=5353 program=""{app}\Sonara.exe"""; Flags: runhidden waituntilterminated
Filename: "{app}\Sonara.exe"; Description: "{cm:LaunchProgram,Sonara}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Sonara Connect TCP"""; Flags: runhidden; RunOnceId: "RemoveConnectTCP"
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Sonara Connect UDP"""; Flags: runhidden; RunOnceId: "RemoveConnectUDP"
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Sonara Connect mDNS"""; Flags: runhidden; RunOnceId: "RemoveConnectMDNS"

[Code]
function IsUpgrade(): Boolean;
var
  UninstallPath: String;
begin
  UninstallPath := 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{B7A8E4D2-3C91-4F6E-9A25-8D41F2C6E901}_is1';
  Result := RegKeyExists(HKLM, UninstallPath) or RegKeyExists(HKCU, UninstallPath);
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Command, OldExe, NewExe, RunKey: String;
begin
  RunKey := 'Software\Microsoft\Windows\CurrentVersion\Run';
  if CurStep <> ssPostInstall then Exit;
  { Preserve opt-in and minimized state only for this installation. }
  if RegValueExists(HKCU, RunKey, 'Sonara') then Exit;
  if not RegQueryStringValue(HKCU, RunKey, 'MusicPlayerNext', Command) then Exit;
  OldExe := ExpandConstant('"{app}\YesPlayMusic.exe"');
  NewExe := ExpandConstant('"{app}\Sonara.exe"');
  if CompareText(Command, OldExe + ' --minimized') = 0 then
    NewExe := NewExe + ' --minimized'
  else if CompareText(Command, OldExe) <> 0 then Exit;
  if RegWriteStringValue(HKCU, RunKey, 'Sonara', NewExe) then
    RegDeleteValue(HKCU, RunKey, 'MusicPlayerNext');
end;

function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := False;
  if IsUpgrade() then
  begin
    if (PageID = wpLicense) or (PageID = wpSelectDir) or (PageID = wpSelectTasks) then
      Result := True;
  end;
end;

procedure InitializeWizard();
begin
  if IsUpgrade() then
  begin
    WizardForm.WelcomeLabel2.Caption :=
      'Detected an existing installation on this computer.' + #13#10 + #13#10 +
      'Setup will upgrade it in place to v{#AppVersion}, preserving all your settings, paired Connect devices, and imported themes.';
  end;
end;
