# MPK Pad Editor backend: serves the editor page on http://localhost:47832/ and
# reads/writes Akai MPK mini 3 programs over MIDI SysEx (see Mpk3.cs).
# Exits on its own once the page has been closed for a while.
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$port = 47832
Add-Type -Path (Join-Path $root 'Mpk3.cs')

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$port/")
try { $listener.Start() } catch { exit 1 }   # already running

$cache = @{}            # program number -> 254-byte message
$backedUp = $false
$lastPing = [DateTime]::Now
$everPinged = $false

# Mpk3 keeps one MIDI connection open and serializes reads and writes itself.
function Invoke-Quiet([scriptblock]$Action) { & $Action }

function Get-Program([int]$n, [switch]$Fresh) {
    if ($Fresh -or -not $cache.ContainsKey($n)) { $cache[$n] = Invoke-Quiet { [Mpk3]::Read($n) } }
    $cache[$n]
}

function ConvertTo-ProgramInfo([int]$n, [byte[]]$m) {
    $name = [Text.Encoding]::ASCII.GetString($m, 8, 16).Trim([char]0, ' ')
    $pads = foreach ($i in 0..15) { [int]$m[44 + 3 * $i] }
    $knobs = foreach ($i in 0..7) {
        $o = 92 + 20 * $i
        [ordered]@{ cc = [int]$m[$o + 1]; name = [Text.Encoding]::ASCII.GetString($m, $o + 4, 16).Trim([char]0, ' ') }
    }
    [ordered]@{ num = $n; name = $name; padChannel = [int]$m[24] + 1; keyChannel = [int]$m[26] + 1
        octave = [int]$m[27]; transpose = [int]$m[252] - 12; pads = @($pads); knobs = @($knobs) }
}

function Save-Backup {
    $dir = Join-Path $root 'backups'
    New-Item -ItemType Directory -Force $dir | Out-Null
    $all = [ordered]@{}
    foreach ($n in 0..8) {
        try { $all["$n"] = ([BitConverter]::ToString((Get-Program $n -Fresh))).Replace('-', '') } catch { $all["$n"] = $null }
    }
    $file = Join-Path $dir ("mpk-programs-{0:yyyyMMdd-HHmmss}.json" -f [DateTime]::Now)
    [IO.File]::WriteAllText($file, ($all | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
    $file
}

function Send-Response($ctx, [int]$status, $body, [string]$type = 'application/json') {
    if ($body -isnot [string] -and $body -isnot [byte[]]) { $body = $body | ConvertTo-Json -Depth 6 -Compress }
    $bytes = if ($body -is [byte[]]) { $body } else { [Text.Encoding]::UTF8.GetBytes([string]$body) }
    $ctx.Response.StatusCode = $status
    $ctx.Response.ContentType = "$type; charset=utf-8"
    $ctx.Response.Headers['Cache-Control'] = 'no-store'
    $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $ctx.Response.Close()
}

$evLog = New-Object System.Collections.ArrayList
$evSeq = 0

$task = $listener.GetContextAsync()
while ($listener.IsListening) {
    if (-not $task.Wait(1000)) {
        $idle = ([DateTime]::Now - $lastPing).TotalSeconds
        if (($everPinged -and $idle -gt 20) -or (-not $everPinged -and $idle -gt 180)) { break }
        continue
    }
    $ctx = $task.Result
    $task = $listener.GetContextAsync()
    $req = $ctx.Request
    $path = $req.Url.AbsolutePath
    try {
        switch -Regex ($path) {
            '^/$' { Send-Response $ctx 200 ([IO.File]::ReadAllBytes((Join-Path $root 'index.html'))) 'text/html'; break }
            '^/kit\.json$' { Send-Response $ctx 200 ([IO.File]::ReadAllBytes((Join-Path $root 'kit.json'))); break }
            '^/api/ping$' { $lastPing = [DateTime]::Now; $everPinged = $true; Send-Response $ctx 200 '{"ok":true}'; break }
            '^/api/events$' {
                # Every open window gets every event: events are numbered and kept
                # briefly, and each window asks for the ones after the last it saw.
                $lastPing = [DateTime]::Now; $everPinged = $true
                foreach ($e in [Mpk3]::Drain()) { $script:evSeq++; [void]$evLog.Add(@($script:evSeq) + $e) }
                if ($evLog.Count -gt 500) { $evLog.RemoveRange(0, $evLog.Count - 500) }
                # since=-1 (a window's first poll) or a number from before a restart: start from now.
                $since = -1; [void][int]::TryParse($req.QueryString['since'], [ref]$since)
                if ($since -lt 0 -or $since -gt $script:evSeq) { $since = $script:evSeq }
                $new = @($evLog | Where-Object { $_[0] -gt $since } | ForEach-Object { '[' + (($_ | Select-Object -Skip 1) -join ',') + ']' })
                Send-Response $ctx 200 ('{"seq":' + $script:evSeq + ',"events":[' + ($new -join ',') + ']}')
                break
            }
            '^/api/state$' {
                $lastPing = [DateTime]::Now
                $ram = Get-Program 0 -Fresh
                $progs = @(); $active = $null
                foreach ($n in 1..8) {
                    try {
                        $m = Get-Program $n -Fresh
                        $progs += [ordered]@{ num = $n; name = (ConvertTo-ProgramInfo $n $m).name }
                        if (-not $active -and [BitConverter]::ToString($m, 8, 245) -eq [BitConverter]::ToString($ram, 8, 245)) { $active = $n }
                    } catch { $progs += [ordered]@{ num = $n; name = '(no reply)' } }
                }
                Send-Response $ctx 200 ([ordered]@{ active = $active; programs = $progs; current = (ConvertTo-ProgramInfo 0 $ram) })
                break
            }
            '^/api/program/(\d)$' {
                $n = [int]$Matches[1]
                if ($req.HttpMethod -eq 'GET') {
                    # /api/state has just read every program, so the cached copy is current.
                    Send-Response $ctx 200 (ConvertTo-ProgramInfo $n (Get-Program $n)); break
                }
                # POST: { pads: [16 notes], alsoRam: bool }
                $body = (New-Object IO.StreamReader($req.InputStream)).ReadToEnd() | ConvertFrom-Json
                $notes = @($body.pads)
                if ($notes.Count -ne 16 -or ($notes | Where-Object { $_ -lt 0 -or $_ -gt 127 })) { Send-Response $ctx 400 '{"error":"need 16 notes 0-127"}'; break }
                if ($n -lt 1 -or $n -gt 8) { Send-Response $ctx 400 '{"error":"program 1-8"}'; break }
                $backup = $null
                if (-not $backedUp) { $backup = Save-Backup; $backedUp = $true }
                $m = [byte[]](Get-Program $n -Fresh).Clone()
                for ($i = 0; $i -lt 16; $i++) { $m[44 + 3 * $i] = [byte]$notes[$i] }
                Invoke-Quiet {
                    [Mpk3]::Write($n, $m)
                    if ($body.alsoRam) { Start-Sleep -Milliseconds 150; [Mpk3]::Write(0, $m) }
                }
                Start-Sleep -Milliseconds 250
                $check = ConvertTo-ProgramInfo $n (Get-Program $n -Fresh)
                $ok = (($check.pads -join ',') -eq ($notes -join ','))
                Send-Response $ctx 200 ([ordered]@{ ok = $ok; program = $check; backup = $backup })
                break
            }
            default { Send-Response $ctx 404 '{"error":"not found"}' }
        }
    } catch {
        try { Send-Response $ctx 500 ([ordered]@{ error = $_.Exception.Message }) } catch {}
    }
}
[Mpk3]::Close()
$listener.Stop()
