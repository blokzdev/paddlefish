; The Windows installer. For one person, so nobody needs an administrator.
;
;   flutter build windows --release; iscc /DVersion=1.0.0 tool\windows\setup.iss
;
; Makes build\windows\Paddlefish-Setup.exe. CI installs it, uses it and removes it again: tool\smoke\windows.ps1.

#ifndef Version
  #error Say which version this is: /DVersion=1.0.0
#endif

[Setup]
; Never change this: it is how an update finds what it updates.
AppId={{C7F746B5-2036-470F-9ECF-69BDCD264EEB}
AppName=Paddlefish
AppVersion={#Version}
AppVerName=Paddlefish {#Version}
AppPublisher=Paddlefish
AppPublisherURL=https://www.paddlefish.app
AppSupportURL=https://www.paddlefish.app/help
VersionInfoVersion={#Version}
SourceDir=..\..
OutputDir=build\windows
OutputBaseFilename=Paddlefish-Setup
SetupIconFile=windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\paddlefish.exe
UninstallDisplayName=Paddlefish
WizardStyle=modern dynamic
WizardImageFile=tool\windows\side.png
WizardSmallImageFile=assets\brand\store_icon.png
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\Paddlefish
DisableDirPage=yes
DisableProgramGroupPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
Compression=lzma2/max
SolidCompression=yes
ChangesAssociations=yes
CloseApplications=yes
RestartApplications=no

[InstallDelete]
; What an older version had and this one hasn't.
Type: filesandordirs; Name: "{app}\data"
Type: files; Name: "{app}\*.dll"

[Files]
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{autoprograms}\Paddlefish"; Filename: "{app}\paddlefish.exe"

[Registry]
; Offers Paddlefish for PDFs. Windows leaves the choice itself to the person.
Root: HKCU; Subkey: "Software\Classes\Paddlefish.pdf"; ValueType: string; ValueData: "PDF document"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Paddlefish.pdf\DefaultIcon"; ValueType: string; ValueData: "{app}\paddlefish.exe,0"
Root: HKCU; Subkey: "Software\Classes\Paddlefish.pdf\shell\open\command"; ValueType: string; ValueData: """{app}\paddlefish.exe"" ""%1"""
Root: HKCU; Subkey: "Software\Classes\.pdf\OpenWithProgids"; ValueType: string; ValueName: "Paddlefish.pdf"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Paddlefish"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Paddlefish\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "Paddlefish"
Root: HKCU; Subkey: "Software\Paddlefish\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "Read, sign, edit and redact PDFs on your own device."
Root: HKCU; Subkey: "Software\Paddlefish\Capabilities\FileAssociations"; ValueType: string; ValueName: ".pdf"; ValueData: "Paddlefish.pdf"
Root: HKCU; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "Paddlefish"; ValueData: "Software\Paddlefish\Capabilities"; Flags: uninsdeletevalue

[Run]
Filename: "{app}\paddlefish.exe"; Description: "Open Paddlefish"; Flags: postinstall nowait skipifsilent
Filename: "ms-settings:defaultapps?registeredAppUser=Paddlefish"; Description: "Choose Paddlefish for your PDFs"; Flags: postinstall shellexec nowait skipifsilent unchecked

[Code]
// Signatures and unsaved work are in there, so it only goes when asked, and an update never asks.
procedure CurUninstallStepChanged(Step: TUninstallStep);
var
  Data: String;
begin
  Data := ExpandConstant('{userappdata}\Paddlefish');
  if (Step = usPostUninstall) and DirExists(Data) and not UninstallSilent then
    if MsgBox('Also delete your list of documents, your saved signatures and your settings?' + #13#10#13#10 +
        'The documents themselves stay where they are. Work you haven''t saved yet would be lost.',
        mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
      DelTree(Data, True, True, True);
end;
