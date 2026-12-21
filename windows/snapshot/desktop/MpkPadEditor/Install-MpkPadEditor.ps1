# Installs MPK Pad Editor: copies the files to %LOCALAPPDATA%\MpkPadEditor,
# builds MpkPadEditor.exe (a windowless stub that runs Open-MpkPadEditor.ps1)
# and adds a Start menu entry, which Vicinae also finds.
# The .exe name has no spaces and the shortcut has no arguments, because
# Vicinae launches a shortcut's target without its arguments.
$ErrorActionPreference = 'Stop'
$dest = Join-Path $env:LOCALAPPDATA 'MpkPadEditor'
New-Item -ItemType Directory -Force $dest | Out-Null
foreach ($f in 'Mpk3.cs', 'server.ps1', 'index.html', 'loading.html', 'kit.json', 'Open-MpkPadEditor.ps1') {
    Copy-Item (Join-Path $PSScriptRoot $f) $dest -Force
}

$src = @'
using System; using System.Diagnostics; using System.IO;
static class P { [STAThread] static void Main() {
  string ps1 = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "Open-MpkPadEditor.ps1");
  var si = new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe"),
    "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + ps1 + "\"");
  si.UseShellExecute = false; si.CreateNoWindow = true; Process.Start(si); } }
'@
$cp = New-Object System.CodeDom.Compiler.CompilerParameters
[void]$cp.ReferencedAssemblies.Add('System.dll')
$cp.GenerateExecutable = $true
$cp.OutputAssembly = Join-Path $dest 'MpkPadEditor.exe'
$cp.CompilerOptions = '/target:winexe'
$result = (New-Object Microsoft.CSharp.CSharpCodeProvider).CompileAssemblyFromSource($cp, $src)
if ($result.Errors.Count) { throw ($result.Errors | Out-String) }

$lnk = Join-Path ([Environment]::GetFolderPath('Programs')) 'MPK Pad Editor.lnk'
$s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
$s.TargetPath = $cp.OutputAssembly
$s.WorkingDirectory = $dest
$s.IconLocation = "$env:WINDIR\System32\imageres.dll,103"
$s.Description = 'Edit the Akai MPK mini 3 pad notes'
$s.Save()
"Installed $($cp.OutputAssembly) and $lnk"
