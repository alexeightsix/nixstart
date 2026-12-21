# Opens the most recently saved Ableton Live set (.als) in Live 12 Suite.
# If Live is already running with a set open, it is brought to the front instead.
param([switch]$WhatIf)
"$(Get-Date -Format s) run" | Add-Content (Join-Path $PSScriptRoot 'launch.log')

$live = 'C:\ProgramData\Ableton\Live 12 Suite\Program\Ableton Live 12 Suite.exe'
$roots = @(
    [Environment]::GetFolderPath('MyDocuments'),
    [Environment]::GetFolderPath('Desktop'),
    (Join-Path $env:USERPROFILE 'Downloads')
)

$running = Get-Process -Name 'Ableton Live 12 Suite' -ErrorAction SilentlyContinue |
    Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
# A running Live showing an unchanged blank set ("Untitled", no "*") still gets
# the last set loaded; any other open set is just brought to the front.
if ($running -and $running.MainWindowTitle -notlike 'Untitled - *' -and -not $WhatIf) {
    (New-Object -ComObject WScript.Shell).AppActivate($running.Id) | Out-Null
    return
}

# Skip Live's automatic backups, the User Library and pack/factory content.
$latest = Get-ChildItem -Path $roots -Recurse -Filter *.als -File -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notmatch '\\Backup\\|\\User Library\\|\\Factory Packs\\|\\Ableton\\Live Recordings\\' } |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1

if ($WhatIf) { if ($latest) { "$($latest.LastWriteTime)  $($latest.FullName)" } else { 'No set found' }; return }

if ($latest) { Start-Process -FilePath $live -ArgumentList ('"{0}"' -f $latest.FullName) }
else { Start-Process -FilePath $live }

