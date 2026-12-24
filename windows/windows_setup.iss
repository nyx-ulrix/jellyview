#define SourcePath ".."

#ifndef APP_VERSION
  #define APP_VERSION "latest"
#endif

[Setup]
AppId={{4B1E0C7A-93D2-4C5F-8E57-6A7D2F0B9C31}
AppName="JellyView"
AppVersion={#APP_VERSION}
AppPublisher="nyx-ulrix"
AppPublisherURL="https://github.com/nyx-ulrix/jellyview"
AppSupportURL="https://github.com/nyx-ulrix/jellyview"
AppUpdatesURL="https://github.com/nyx-ulrix/jellyview"
DefaultDirName={localappdata}\Programs\JellyView
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputBaseFilename=jellyview_setup
Compression=lzma
SolidCompression=yes
WizardStyle=modern

SetupLogging=yes
UninstallLogging=yes
UninstallDisplayName="JellyView"
UninstallDisplayIcon={app}\jellyview.exe
SetupIconFile="{#SourcePath}\windows\runner\resources\app_icon.ico"
LicenseFile="{#SourcePath}\LICENSE"

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourcePath}\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\JellyView"; Filename: "{app}\jellyview.exe"
Name: "{autodesktop}\JellyView"; Filename: "{app}\jellyview.exe"; Tasks: desktopicon

[Registry]
Root: HKA; Subkey: "Software\Classes\jellyview"; ValueType: string; ValueName: ""; ValueData: "URL:JellyView"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\jellyview"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\jellyview\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\jellyview.exe"",0"
Root: HKA; Subkey: "Software\Classes\jellyview\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\jellyview.exe"" ""%1"""

[Run]
Filename: "{app}\jellyview.exe"; Description: "{cm:LaunchProgram,JellyView}"; Flags: nowait postinstall skipifsilent
Filename: "{app}\jellyview.exe"; Flags: nowait skipifnotsilent

[Code]
{ books, photos and installers JellyView left in the temporary folder }
procedure DeleteTempFolders;
var
  Found: TFindRec;
begin
  if FindFirst(GetTempDir + 'jellyview-*', Found) then
  try
    repeat
      if Found.Attributes and FILE_ATTRIBUTE_DIRECTORY <> 0 then
        DelTree(GetTempDir + Found.Name, True, True, True);
    until not FindNext(Found);
  finally
    FindClose(Found);
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  case CurUninstallStep of
    usUninstall:
      begin
        if MsgBox('Would you like to delete the application''s data? This action cannot be undone. Synced files will remain unaffected.', mbConfirmation, MB_YESNO) = IDYES then
        begin
            { settings and sign-in, the logs, then the picture caches }
            if not DelTree(ExpandConstant('{userappdata}\nyx-ulrix\JellyView'), True, True, True) then
                Log('The settings could not be deleted. Skipping...');
            if not DelTree(ExpandConstant('{localappdata}\nyx-ulrix\JellyView'), True, True, True) then
                Log('The logs could not be deleted. Skipping...');
            DelTree(GetTempDir + 'customCacheKey', True, True, True);
            DelTree(GetTempDir + 'libCachedImageData', True, True, True);
            DeleteTempFolders;
        end;
      end;
  end;
end;
