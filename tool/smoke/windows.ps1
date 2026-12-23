# Starts the release build with a PDF, the way a double click would. Says how long that took and what it uses, and fails
# if the app ended or can't be closed. Pictures: build/smoke/.
#
#   flutter build windows --release; tool/smoke/windows.ps1
$ErrorActionPreference = 'Stop'
Set-Location "$PSScriptRoot/../.."
New-Item -ItemType Directory -Force build/smoke | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$exe = 'build/windows/x64/runner/Release/paddlefish.exe'
$document = (Resolve-Path test/fixtures/report.pdf).Path

foreach ($run in 'first', 'second', 'third') {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $app = Start-Process $exe -ArgumentList "`"$document`"" -PassThru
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

    $screen = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $picture = [Drawing.Bitmap]::new($screen.Width, $screen.Height)
    [Drawing.Graphics]::FromImage($picture).CopyFromScreen($screen.Location, [Drawing.Point]::Empty, $screen.Size)
    $picture.Save("$PWD/build/smoke/windows-$run.png")

    $app.CloseMainWindow() | Out-Null
    if (-not $app.WaitForExit(10000)) { throw 'It did not close.' }
}
