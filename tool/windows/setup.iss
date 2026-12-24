; The Windows installer. For one person, so nobody needs an administrator.
;
;   flutter build windows --release; iscc /DVersion=1.0.1 tool\windows\setup.iss
;
; Makes build\windows\Paddlefish-Setup.exe. CI installs it, uses it and removes it again: tool\smoke\windows.ps1.

#ifndef Version
  #error Say which version this is: /DVersion=1.0.1
#endif

[Setup]
; Never change this: it is how an update finds what it updates.
AppId={{C7F746B5-2036-470F-9ECF-69BDCD264EEB}
AppName=Paddlefish
AppVersion={#Version}
AppVerName=Paddlefish {#Version}
AppPublisher=Blokz Development Co.
AppPublisherURL=https://www.paddlefish.app
AppSupportURL=https://www.paddlefish.app/help
VersionInfoVersion={#Version}
SourceDir=..\..
OutputDir=build\windows
OutputBaseFilename=Paddlefish-Setup
SetupIconFile=windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\paddlefish.exe
UninstallDisplayName=Paddlefish
; One window in our own look, with a button to press and nothing to decide. tool\brand\render.js draws the river.
WizardStyle=modern dynamic windows11 hidebevels
WizardBackImageFile=tool\windows\back.png
WizardBackImageFileDynamicDark=tool\windows\back_dark.png
WizardImageFile=
WizardImageFileDynamicDark=
WizardSmallImageFile=
WizardSmallImageFileDynamicDark=
WizardResizable=no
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

[Messages]
SetupWindowTitle=%1
SetupAppTitle=Paddlefish
UninstallAppFullTitle=%1
WizardReady=Install Paddlefish
ReadyLabel1=Read, sign, edit and redact PDFs, right on this PC.
ReadyLabel2b=
WizardPreparing=Paddlefish is open
PreparingDesc=It closes for the update, and asks first if you have unsaved changes.
ErrorCloseApplications=Paddlefish is still open. Save your work there, then try again.
WizardInstalling=Installing Paddlefish
InstallingLabel=This takes a few seconds.
FinishedHeadingLabel=Paddlefish is ready
FinishedLabelNoIcons=Double-click a PDF, or find Paddlefish in the Start menu.
FinishedLabel=Double-click a PDF, or find Paddlefish in the Start menu.
ClickFinish=
ButtonFinish=&Done
ExitSetupTitle=Paddlefish
ExitSetupMessage=Paddlefish isn't installed yet. Stop anyway?
ConfirmUninstall=Remove Paddlefish from this PC? Your PDFs stay where they are.
UninstalledAll=Paddlefish was removed.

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
Filename: "ms-settings:defaultapps?registeredAppUser=Paddlefish"; Description: "Choose it as your app for PDFs, in Windows settings"; Flags: postinstall shellexec nowait skipifsilent unchecked

[Code]
const
  Side = 40;

procedure Place(Control: TControl; Top, Height: Integer);
begin
  Control.SetBounds(ScaleX(Side), ScaleY(Top), WizardForm.ClientWidth - 2 * ScaleX(Side), ScaleY(Height));
end;

// The river takes the upper half of the window. Every page puts its title and its words at the same place below it.
procedure InitializeWizard;
begin
  with WizardForm do begin
    MainPanel.SetBounds(0, ScaleY(214), ClientWidth, ScaleY(66));
    Place(PageNameLabel, 0, 32);
    PageNameLabel.Font.Size := 17;
    Place(PageDescriptionLabel, 36, 22);
    PageDescriptionLabel.Font.Size := 10;
    InnerNotebook.SetBounds(0, ScaleY(280), ClientWidth, ScaleY(80));
    Place(ProgressGauge, 6, 6);
    StatusLabel.Visible := False;
    FilenameLabel.Visible := False;

    Place(FinishedHeadingLabel, 214, 32);
    FinishedHeadingLabel.Font := PageNameLabel.Font;
    FinishedLabel.Font := PageDescriptionLabel.Font;
    RunList.Font := PageDescriptionLabel.Font;
    Place(RunList, 284, 56);

    CancelButton.SetBounds(ClientWidth - ScaleX(Side + 96), ClientHeight - ScaleY(Side - 8 + 32), ScaleX(96), ScaleY(32));
    NextButton.SetBounds(CancelButton.Left - ScaleX(10 + 96), CancelButton.Top, ScaleX(96), ScaleY(32));
    OuterNotebook.Height := CancelButton.Top - ScaleY(6);
  end;
end;

// Setup fills in a page and moves things on it just before it shows it.
procedure CurPageChanged(Page: Integer);
begin
  with WizardForm do case Page of
    wpReady: if PrevAppDir <> '' then begin
      PageNameLabel.Caption := 'Update Paddlefish';
      PageDescriptionLabel.Caption := 'To version {#Version}. Your documents, signatures and settings stay.';
      NextButton.Caption := '&Update';
    end;
    // Only comes up when Paddlefish is open. Leaving it open would end in half an update, so that isn't offered.
    wpPreparing: begin
      PreparingErrorBitmapImage.Visible := False;
      PreparingLabel.Visible := False;
      PreparingMemo.Visible := False;
      PreparingYesRadio.Visible := False;
      PreparingNoRadio.Visible := False;
      BackButton.Visible := False;
      NextButton.Caption := '&Update';
    end;
    wpInstalling: if PrevAppDir <> '' then PageNameLabel.Caption := 'Updating Paddlefish';
    wpFinished: begin
      Place(FinishedLabel, 250, 22);
      Place(RunList, 284, 56);
      RunList.Left := ScaleX(Side - 5);
      RunList.Invalidate; // Or Windows moves it with the piece of river that was behind it.
      NextButton.Left := CancelButton.Left;
    end;
  end;
end;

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
