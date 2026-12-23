# Installs Paddlefish the way people get it, opens a PDF the way a double click would, and removes it again. Says how long
# a start takes and what it uses. Fails if something is missing, in the way or left behind. Pictures: build/smoke/.
#
#   flutter build windows --release; iscc /DVersion=1.0.0 tool/windows/setup.iss; tool/smoke/windows.ps1
$ErrorActionPreference = 'Stop'
Set-Location "$PSScriptRoot/../.."
New-Item -ItemType Directory -Force build/smoke | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace Smoke -Name Window -MemberDefinition @'
public struct Box { public int Left, Top, Right, Bottom; }
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out Box box);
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

# Twice: the second time is an update.
foreach ($time in 1, 2) { Run "$PWD\build\windows\Paddlefish-Setup.exe" }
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

    $screen = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $picture = [Drawing.Bitmap]::new($screen.Width, $screen.Height)
    [Drawing.Graphics]::FromImage($picture).CopyFromScreen($screen.Location, [Drawing.Point]::Empty, $screen.Size)
    $picture.Save("$PWD/build/smoke/windows-$run.png")

    $box = [Smoke.Window+Box]::new()
    [Smoke.Window]::GetWindowRect($app.MainWindowHandle, [ref]$box) | Out-Null
    $room = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    if ($box.Left -lt $room.Left -or $box.Top -lt $room.Top -or $box.Right -gt $room.Right -or $box.Bottom -gt $room.Bottom) {
        throw "The window ($($box.Left), $($box.Top) to $($box.Right), $($box.Bottom)) reaches past the screen ($room)."
    }

    $app.CloseMainWindow() | Out-Null
    if (-not $app.WaitForExit(10000)) { throw 'It did not close.' }
}

Run "$folder\unins000.exe"
# It goes on in a copy of itself, as a program can't delete its own file.
for ($i = 0; $i -lt 50 -and (Test-Path $folder); $i++) { Start-Sleep -Milliseconds 200 }
foreach ($path in @($folder) + $ours) { if (Test-Path $path) { throw "$path is still there." } }
foreach ($key in $shared.Keys) { if (Has $key $shared[$key]) { throw "$key still names Paddlefish." } }
if (-not (Test-Path "$env:APPDATA\Paddlefish")) { throw 'The list of documents went without asking.' }
'Removed, and nothing left behind but the list of documents.'
