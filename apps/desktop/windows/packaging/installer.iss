; Windows installer (Inno Setup 6). CI usage:
;   iscc /DAppVersion=3.0.0 /DAppArch=x64 /DSourceDir=<absolute Release directory> \
;     /DOutputBaseFilename=<output base name> windows\packaging\installer.iss

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef AppArch
  #define AppArch "x64"
#endif
#define AppUserModelId "Sw1m813.MusicPlayerNext"

[Setup]
AppId={{B7A8E4D2-3C91-4F6E-9A25-8D41F2C6E901}
AppName=MusicPlayerNext
AppVersion={#AppVersion}
AppPublisher=Sw1m813
AppPublisherURL=https://github.com/Sw1m813/music-player-next
AppSupportURL=https://github.com/Sw1m813/music-player-next/issues
AppUpdatesURL=https://github.com/Sw1m813/music-player-next/releases
DefaultDirName={autopf}\MusicPlayerNext
DefaultGroupName=MusicPlayerNext
DisableProgramGroupPage=yes
LicenseFile=..\..\LICENSE
OutputDir=..\..\dist
#ifdef OutputBaseFilename
OutputBaseFilename={#OutputBaseFilename}
#elif AppArch == "arm64"
OutputBaseFilename=MusicPlayerNext-{#AppVersion}-windows-arm64-setup
#elif AppArch == "x64"
OutputBaseFilename=MusicPlayerNext-{#AppVersion}-windows-x64-setup
#else
#error Unsupported AppArch; expected x64 or arm64
#endif
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\YesPlayMusic.exe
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
CloseApplications=force
CloseApplicationsFilter=YesPlayMusic.exe
RestartApplications=yes
UsePreviousAppDir=yes
UsePreviousGroup=yes
UsePreviousTasks=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
#ifdef SourceDir
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
#elif AppArch == "arm64"
Source: "..\..\build\windows\arm64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
#elif AppArch == "x64"
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
#else
#error Unsupported AppArch; expected x64 or arm64
#endif

[Icons]
Name: "{autoprograms}\MusicPlayerNext"; Filename: "{app}\YesPlayMusic.exe"; AppUserModelID: "{#AppUserModelId}"
Name: "{autodesktop}\MusicPlayerNext"; Filename: "{app}\YesPlayMusic.exe"; AppUserModelID: "{#AppUserModelId}"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\{#AppUserModelId}"; ValueType: string; ValueName: "DisplayName"; ValueData: "MusicPlayerNext"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\{#AppUserModelId}"; ValueType: string; ValueName: "IconUri"; ValueData: "{app}\data\flutter_assets\assets\app_icon.png"; Flags: uninsdeletekey

[Run]
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""MusicPlayerNext Connect TCP"""; Flags: runhidden waituntilterminated
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""MusicPlayerNext Connect UDP"""; Flags: runhidden waituntilterminated
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""MusicPlayerNext Connect mDNS"""; Flags: runhidden waituntilterminated
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""MusicPlayerNext Connect TCP"" dir=in action=allow profile=private protocol=TCP localport=37421 program=""{app}\YesPlayMusic.exe"""; Flags: runhidden waituntilterminated
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""MusicPlayerNext Connect UDP"" dir=in action=allow profile=private protocol=UDP localport=37422 program=""{app}\YesPlayMusic.exe"""; Flags: runhidden waituntilterminated
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""MusicPlayerNext Connect mDNS"" dir=in action=allow profile=private protocol=UDP localport=5353 program=""{app}\YesPlayMusic.exe"""; Flags: runhidden waituntilterminated
Filename: "{app}\YesPlayMusic.exe"; Description: "{cm:LaunchProgram,MusicPlayerNext}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""MusicPlayerNext Connect TCP"""; Flags: runhidden; RunOnceId: "RemoveConnectTCP"
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""MusicPlayerNext Connect UDP"""; Flags: runhidden; RunOnceId: "RemoveConnectUDP"
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""MusicPlayerNext Connect mDNS"""; Flags: runhidden; RunOnceId: "RemoveConnectMDNS"

[Code]
function IsUpgrade(): Boolean;
var
  UninstallPath: String;
begin
  UninstallPath := 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{B7A8E4D2-3C91-4F6E-9A25-8D41F2C6E901}_is1';
  Result := RegKeyExists(HKLM, UninstallPath) or RegKeyExists(HKCU, UninstallPath);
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
      'Detected an existing MusicPlayerNext installation on this computer.' + #13#10 + #13#10 +
      'Setup will upgrade it in place to v{#AppVersion}, preserving all your settings, paired Connect devices, and imported themes.';
  end;
end;
