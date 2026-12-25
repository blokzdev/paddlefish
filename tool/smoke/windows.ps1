# Installs Paddlefish the way people get it, opens a PDF the way a double click would, and removes it again. Says how long
# a start takes and what it uses. Fails if something is missing, in the way or left behind. Pictures: build/smoke/.
#
#   flutter build windows --release; iscc /DVersion=1.0.1 tool/windows/setup.iss; tool/smoke/windows.ps1
$ErrorActionPreference = 'Stop'
Set-Location "$PSScriptRoot/../.."
New-Item -ItemType Directory -Force build/smoke | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace Smoke -Name Window -MemberDefinition @'
public struct Box { public int Left, Top, Right, Bottom; }
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out Box box);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string kind, string title);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string kind, string title);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr a, IntPtr b);
'@
$document = (Resolve-Path test/fixtures/report.pdf).Path
$folder = "$env:LOCALAPPDATA\Programs\Paddlefish"
$ours = 'HKCU:\Software\Paddlefish', 'HKCU:\Software\Classes\Paddlefish.pdf'
$shared = @{ 'HKCU:\Software\Classes\.pdf\OpenWithProgids' = 'Paddlefish.pdf'; 'HKCU:\Software\RegisteredApplications' = 'Paddlefish' }

function Run($program) {
    $done = Start-Process $program -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$PWD\build\smoke\$(Split-Path $program -LeafBase).log" -PassThru -Wait
    if ($done.ExitCode -ne 0) { throw "$program ended with code $($done.ExitCode)." }
}
function Has($key, $name) { (Get-Item $key -ErrorAction Ignore).Property -contains $name }

function Picture($name) {
    $screen = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $picture = [Drawing.Bitmap]::new($screen.Width, $screen.Height)
    [Drawing.Graphics]::FromImage($picture).CopyFromScreen($screen.Location, [Drawing.Point]::Empty, $screen.Size)
    $picture.Save("$PWD/build/smoke/$name.png")
}

# Waits until the installer shows this button, takes a picture of the page and presses it.
function Press($button, $name) {
    for ($i = 0; $i -lt 600; $i++) {
        $setup = [Smoke.Window]::FindWindow('TWizardForm', [NullString]::Value)
        $found = if ($setup -ne 0) { [Smoke.Window]::FindWindowEx($setup, 0, 'TNewButton', $button) } else { 0 }
        if ($found -ne 0 -and [Smoke.Window]::IsWindowVisible($found)) {
            Start-Sleep 1
            Picture "setup-$name"
            [Smoke.Window]::PostMessage($found, 0x00F5, 0, 0) | Out-Null # BM_CLICK
            return
        }
        Start-Sleep -Milliseconds 100
    }
    Picture "setup-$name"
    throw "The installer never offered '$button'."
}

# The app the installer opened at the end.
function Opened {
    for ($i = 0; $i -lt 300; $i++) {
        $app = Get-Process paddlefish -ErrorAction Ignore | Where-Object MainWindowHandle -NE 0
        if ($app) { return $app }
        Start-Sleep -Milliseconds 100
    }
    throw "The installer didn't open Paddlefish."
}

# In every language, only to look at.
foreach ($language in 'de', 'es', 'fr', 'id', 'it', 'nl', 'pl', 'pt', 'tr') {
    Start-Process "$PWD\build\windows\Paddlefish-Setup.exe" -ArgumentList "/LANG=$language"
    for ($i = 0; $i -lt 300 -and [Smoke.Window]::FindWindow('TWizardForm', [NullString]::Value) -eq 0; $i++) { Start-Sleep -Milliseconds 100 }
    if ($i -eq 300) { throw "The installer never showed up in $language." }
    Start-Sleep 1
    Picture "setup-$language"
    Get-Process 'Paddlefish-Setup*' | Stop-Process -Force
    for ($i = 0; $i -lt 50 -and [Smoke.Window]::FindWindow('TWizardForm', [NullString]::Value) -ne 0; $i++) { Start-Sleep -Milliseconds 100 }
}

# The way people do it, first in light. Then an update in dark, while Paddlefish is still open.
$theme = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
Set-ItemProperty $theme AppsUseLightTheme 1
Start-Process "$PWD\build\windows\Paddlefish-Setup.exe"
Press '&Install' 'install'
Press '&Done' 'done'
$first = Opened
Set-ItemProperty $theme AppsUseLightTheme 0
Start-Process "$PWD\build\windows\Paddlefish-Setup.exe" -ArgumentList "/LOG=$PWD\build\smoke\update.log"
Press '&Update' 'update'
Start-Sleep 2
Press '&Update' 'open'
Press '&Done' 'updated'
if (-not $first.HasExited) { throw 'The old Paddlefish is still running after the update.' }
$app = Opened
$app.CloseMainWindow() | Out-Null
if (-not $app.WaitForExit(10000)) { throw 'It did not close.' }
Set-ItemProperty $theme AppsUseLightTheme 1

# And the way an administrator does it.
Run "$PWD\build\windows\Paddlefish-Setup.exe"
foreach ($key in $shared.Keys) { if (-not (Has $key $shared[$key])) { throw "Windows wasn't told in $key." } }
$command = (Get-Item 'HKCU:\Software\Classes\Paddlefish.pdf\shell\open\command').GetValue('')
if ($command -ne "`"$folder\paddlefish.exe`" `"%1`"") { throw "A double click would run $command." }
'Installed: {0:n0} MB. The download has {1:n0} MB.' -f ((Get-ChildItem $folder -Recurse | Measure-Object Length -Sum).Sum / 1MB), ((Get-Item build/windows/Paddlefish-Setup.exe).Length / 1MB)

foreach ($run in 'first', 'second', 'third') {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $app = Start-Process "$folder\paddlefish.exe" -ArgumentList "`"$document`"" -PassThru
    # The window shows itself with its first picture.
    while ($app.MainWindowHandle -eq 0 -and -not $app.HasExited -and $clock.Elapsed.TotalSeconds -lt 60) {
        Start-Sleep -Milliseconds 20
        $app.Refresh()
    }
    $took = $clock.ElapsedMilliseconds
    Start-Sleep 6
    $app.Refresh()
    if ($app.HasExited) { throw "It ended by itself with code $($app.ExitCode)." }
    if ($app.MainWindowHandle -eq 0) { throw 'No window came up.' }
    '{0} start: {1} ms. Memory: {2:n0} MB in use, {3:n0} MB of its own.' -f $run, $took, ($app.WorkingSet64 / 1MB), ($app.PrivateMemorySize64 / 1MB)

    # This machine has the Visual C++ runtime. Not every PC does, so the app must use the one it brings.
    $runtime = $app.Modules | Where-Object ModuleName -Match '^(msvcp|vcruntime|concrt)\d'
    $foreign = $runtime | Where-Object { -not $_.FileName.StartsWith($folder) }
    if (-not $runtime -or $foreign) { throw "It doesn't use its own runtime: $($foreign.FileName -join ', ')." }

    Picture "windows-$run"

    $box = [Smoke.Window+Box]::new()
    [Smoke.Window]::GetWindowRect($app.MainWindowHandle, [ref]$box) | Out-Null
    $room = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    if ($box.Left -lt $room.Left -or $box.Top -lt $room.Top -or $box.Right -gt $room.Right -or $box.Bottom -gt $room.Bottom) {
        throw "The window ($($box.Left), $($box.Top) to $($box.Right), $($box.Bottom)) reaches past the screen ($room)."
    }

    $app.CloseMainWindow() | Out-Null
    if (-not $app.WaitForExit(10000)) { throw 'It did not close.' }
}

# Two at once, as after two double clicks. Neither may forget what the other knows, whichever closes last.
$second = (Resolve-Path test/fixtures/claim.pdf).Path
$both = foreach ($file in $document, $second) {
    Start-Process "$folder\paddlefish.exe" -ArgumentList "`"$file`"" -PassThru
    Start-Sleep 5
}
Picture 'windows-both'
foreach ($app in $both[1], $both[0]) {
    $app.Refresh()
    if ($app.HasExited) { throw 'One of two windows ended by itself.' }
    $app.CloseMainWindow() | Out-Null
    if (-not $app.WaitForExit(10000)) { throw 'One of two windows did not close.' }
}
$list = Get-ChildItem "$env:APPDATA\Paddlefish" -Recurse -Filter library.json | Get-Content -Raw | ConvertFrom-Json
foreach ($file in $document, $second) { if ($list.source.uri -notcontains $file) { throw "The list of documents lost $file." } }

Run "$folder\unins000.exe"
# It goes on in a copy of itself, as a program can't delete its own file.
for ($i = 0; $i -lt 50 -and (Test-Path $folder); $i++) { Start-Sleep -Milliseconds 200 }
foreach ($path in @($folder) + $ours) { if (Test-Path $path) { throw "$path is still there." } }
foreach ($key in $shared.Keys) { if (Has $key $shared[$key]) { throw "$key still names Paddlefish." } }
if (-not (Test-Path "$env:APPDATA\Paddlefish")) { throw 'The list of documents went without asking.' }
'Removed, and nothing left behind but the list of documents.'
