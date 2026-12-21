# Sets up zsh and the shared command-line tools on Windows. Safe to run again.
# Tools come from shared/tools.json, settings from shared/ (see its README).
#
#   powershell -ExecutionPolicy Bypass -File windows\shell\install.ps1
#
# -LinksOnly skips the installs and only writes the configuration.
param([switch]$LinksOnly)
$ErrorActionPreference = 'Stop'

$repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$shared = Join-Path $repo 'shared'
$msys = 'C:\msys64'
$bash = "$msys\usr\bin\bash.exe"
$tools = Get-Content "$shared\tools.json" -Raw | ConvertFrom-Json

function Invoke-Msys([string]$Command) {
    $env:MSYSTEM = 'UCRT64'; $env:CHERE_INVOKING = '1'
    & $bash -lc $Command
    if ($LASTEXITCODE -ne 0) { throw "MSYS2 command failed: $Command" }
}

function Install-Winget([string]$Id) {
    winget list --id $Id -e --accept-source-agreements | Out-Null
    if ($LASTEXITCODE -eq 0) { return }
    winget install --id $Id -e --source winget --silent --accept-package-agreements --accept-source-agreements
    if ($LASTEXITCODE -ne 0) { Write-Warning "winget could not install $Id" }
}

# UTF-8 without a BOM and with LF, which zsh and git need.
function Write-Text([string]$Path, [string]$Text) {
    [IO.File]::WriteAllText($Path, $Text.Replace("`r`n", "`n"))
}

if (-not $LinksOnly) {
    'Git.Git', 'MSYS2.MSYS2', 'DEVCOM.JetBrainsMonoNerdFont', 'Anthropic.ClaudeCode' | ForEach-Object { Install-Winget $_ }
    $tools | Where-Object { $_.winget } | ForEach-Object { Install-Winget $_.winget }

    # Twice: the first run can stop after updating the MSYS2 runtime itself.
    Invoke-Msys 'pacman -Syu --noconfirm'
    Invoke-Msys 'pacman -Syu --noconfirm'
    $packages = @('zsh', 'procps-ng', 'zip', 'p7zip', 'rsync')
    $packages += $tools | Where-Object { $_.msys2 } | ForEach-Object {
        if ($_.msys) { $_.msys2 } else { "mingw-w64-ucrt-x86_64-$($_.msys2)" }
    }
    Invoke-Msys "pacman -S --needed --noconfirm $($packages -join ' ')"
}

# MSYS2 uses the Windows home, so ~/.ssh, ~/.gitconfig and ~/.claude are the same ones.
$nss = "$msys\etc\nsswitch.conf"
Write-Text $nss ([IO.File]::ReadAllText($nss) -replace '(?m)^db_home:.*$', 'db_home: windows')

# oh-my-zsh, its Dracula theme and syntax highlighting.
$zshData = "$HOME\.local\share\zsh"
New-Item -ItemType Directory -Force "$zshData\custom\themes", "$HOME\.config" | Out-Null
$repos = @{
    'oh-my-zsh'               = 'https://github.com/ohmyzsh/ohmyzsh'
    'dracula'                 = 'https://github.com/dracula/zsh'
    'zsh-syntax-highlighting' = 'https://github.com/zsh-users/zsh-syntax-highlighting'
}
foreach ($name in $repos.Keys) {
    if (-not (Test-Path "$zshData\$name")) {
        git -c core.autocrlf=false clone --quiet --depth 1 $repos[$name] "$zshData\$name"
        if ($LASTEXITCODE -ne 0) { throw "could not clone $($repos[$name])" }
    }
}
Copy-Item "$zshData\dracula\dracula.zsh-theme" "$zshData\custom\themes\" -Force
Copy-Item "$zshData\dracula\lib" "$zshData\custom\themes\" -Recurse -Force

# Neovim's config, live from the checkout.
$nvim = "$HOME\.config\nvim"
if (-not (Test-Path $nvim)) { New-Item -ItemType Junction -Path $nvim -Target "$shared\nvim" | Out-Null }

$unixShared = (& "$msys\usr\bin\cygpath.exe" -u $shared).Trim()
$unixHere = (& "$msys\usr\bin\cygpath.exe" -u $PSScriptRoot).Trim()
$zshrc = "$HOME\.zshrc"
$marker = '# Written by nixstart windows/shell/install.ps1'
if ((Test-Path $zshrc) -and -not (Select-String -Path $zshrc -SimpleMatch $marker -Quiet)) {
    Write-Warning "$zshrc exists and isn't ours; leaving it alone"
} else {
    Write-Text $zshrc "$marker; put your own settings in ~/.zshrc.local`nexport NIXSTART_SHARED='$unixShared'`nsource '$unixHere/zshrc'`n"
}

$include = "$shared\git\config".Replace('\', '/')
if ((git config --global --get-all include.path) -notcontains $include) { git config --global --add include.path $include }

'Done. In Rex, open a new tab; elsewhere run:'
"  $msys\msys2_shell.cmd -defterm -no-start -here -ucrt64 -use-full-path -shell zsh"
