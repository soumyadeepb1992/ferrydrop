# Installs FerryDrop on Windows twice, as a new version would, starts it, and
# uninstalls it. Prints a picture of the screen as base64.
#
# Usage: check-windows-installer.ps1 <installer>
param([string]$Installer)
$ErrorActionPreference = 'Stop'
$folder = "$env:LOCALAPPDATA\Programs\FerryDrop"
$shortcut = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\FerryDrop.lnk"

function Invoke-Quietly([string]$Program) {
  $process = Start-Process $Program '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' -Wait -PassThru
  if ($process.ExitCode -ne 0) { throw "$Program ended with $($process.ExitCode)" }
}

foreach ($round in 1, 2) {
  # The second time, the app is still open and has to be closed.
  Invoke-Quietly (Resolve-Path $Installer).Path
  foreach ($path in "$folder\ferrydrop.exe", "$folder\msvcp140.dll", $shortcut) {
    if (-not (Test-Path $path)) { throw "Not installed: $path" }
  }
  $app = Start-Process "$folder\ferrydrop.exe" -PassThru
  $listening = $null
  for ($i = 0; $i -lt 30 -and -not $listening; $i++) {
    Start-Sleep 1
    $listening = Get-NetTCPConnection -State Listen -LocalPort 47653 -ErrorAction SilentlyContinue |
      Where-Object OwningProcess -eq $app.Id
  }
  $app.Refresh()
  if ($app.HasExited) { throw "FerryDrop closed itself with $($app.ExitCode)" }
  "Round ${round}: '$($app.MainWindowTitle)' is open"
  if (-not $listening) { throw 'FerryDrop is not ready to receive' }
}

Start-Sleep 5
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$size = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$picture = [System.Drawing.Bitmap]::new($size.Width, $size.Height)
[System.Drawing.Graphics]::FromImage($picture).CopyFromScreen(0, 0, 0, 0, $picture.Size)
$data = [System.IO.MemoryStream]::new()
$picture.Save($data, [System.Drawing.Imaging.ImageFormat]::Png)
'::group::Picture of the screen'
[Convert]::ToBase64String($data.ToArray())
'::endgroup::'

Stop-Process $app
$app.WaitForExit()
Invoke-Quietly "$folder\unins000.exe"
# The uninstaller continues in a copy of itself, so that it can delete the file.
for ($i = 0; $i -lt 20 -and (Test-Path $folder); $i++) { Start-Sleep 1 }
if ((Test-Path $folder) -or (Test-Path $shortcut)) { throw 'Not uninstalled completely' }
'Installed, updated, opened and uninstalled.'
