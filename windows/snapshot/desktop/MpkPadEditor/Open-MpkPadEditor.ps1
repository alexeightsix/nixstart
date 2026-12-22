# Opens MPK Pad Editor in a chromeless Microsoft Edge app window, starting the
# local server if it isn't running. The window opens at once on loading.html,
# which moves to the editor as soon as the server answers.
$url = 'http://localhost:47832/'

# Already open: bring that window forward (Windows switches to its desktop).
if ((New-Object -ComObject WScript.Shell).AppActivate('MPK Pad Editor')) { return }

$up = try { (Invoke-WebRequest "$url`api/ping" -Method Post -UseBasicParsing -TimeoutSec 1).StatusCode -eq 200 } catch { $false }
$open = $url
if (-not $up) {
    $ps = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process $ps -WindowStyle Hidden -ArgumentList @(
        '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
        '-File', ('"{0}"' -f (Join-Path $PSScriptRoot 'server.ps1')))
    $open = ([Uri](Join-Path $PSScriptRoot 'loading.html')).AbsoluteUri
}

$edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
          "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($edge) { Start-Process $edge -ArgumentList "--app=$open", '--window-size=1100,720' }
else { Start-Process $open }
