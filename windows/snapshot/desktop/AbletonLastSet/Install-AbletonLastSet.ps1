# Installs the "Ableton Last Set" launcher: copies Open-LastAbletonSet.ps1 to
# %LOCALAPPDATA%\AbletonLastSet, builds AbletonLastSet.exe (a windowless stub
# with Live's icon that runs the script) and adds a Start menu shortcut, which
# Vicinae and Start search pick up.
#
# The shortcut points straight at the .exe with no arguments, and the .exe name
# has no spaces: Vicinae launches a shortcut's target without its arguments and
# failed on a target path containing spaces.
$ErrorActionPreference = 'Stop'
$live = 'C:\ProgramData\Ableton\Live 12 Suite\Program\Ableton Live 12 Suite.exe'
$dest = Join-Path $env:LOCALAPPDATA 'AbletonLastSet'
New-Item -ItemType Directory -Force $dest | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'Open-LastAbletonSet.ps1') $dest -Force

Add-Type -AssemblyName System.Drawing
$icon = Join-Path $dest 'ableton.ico'
$fs = [IO.File]::Create($icon)
[System.Drawing.Icon]::ExtractAssociatedIcon($live).Save($fs)
$fs.Close()

$src = @'
using System; using System.Diagnostics; using System.IO;
static class P { [STAThread] static void Main() {
  string ps1 = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "Open-LastAbletonSet.ps1");
  var si = new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe"),
    "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + ps1 + "\"");
  si.UseShellExecute = false; si.CreateNoWindow = true; Process.Start(si); } }
'@
$exe = Join-Path $dest 'AbletonLastSet.exe'
$cp = New-Object System.CodeDom.Compiler.CompilerParameters
[void]$cp.ReferencedAssemblies.Add('System.dll')
$cp.GenerateExecutable = $true
$cp.OutputAssembly = $exe
$cp.CompilerOptions = "/target:winexe /win32icon:`"$icon`""
$result = (New-Object Microsoft.CSharp.CSharpCodeProvider).CompileAssemblyFromSource($cp, $src)
if ($result.Errors.Count) { throw ($result.Errors | Out-String) }

$lnk = Join-Path ([Environment]::GetFolderPath('Programs')) 'Ableton Last Set.lnk'
$s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
$s.TargetPath = $exe
$s.WorkingDirectory = $dest
$s.IconLocation = "$exe,0"
$s.Description = 'Open the most recently saved Ableton Live set'
$s.Save()
"Installed $exe and $lnk"
