# Turns the LG TV (webOS) on and off over the network. PC graphics cards can't
# do it over HDMI.
#   tv.ps1 on | off | toggle | hdmi2 | status | pair
# Turning it on also switches it to HDMI 2, the PC. "toggle" exits with 2 when it
# turned the TV off, so the hotkey knows which way it went.
# "on" is Wake-on-LAN, so it needs only the MAC address. The rest needs a one-time
# "pair", accepted on the TV; the key it returns is kept in ~\.config\lgtv\key,
# which must not go into git.
param([ValidateSet('on', 'off', 'toggle', 'hdmi2', 'status', 'pair')][string]$Action = 'toggle')
$ErrorActionPreference = 'Stop'

$Mac = 'D4-8D-26-92-2E-D8'
$LastKnownIp = '192.168.8.131'
$PcInput = 'HDMI_2'
$KeyFile = Join-Path $env:USERPROFILE '.config\lgtv\key'

Add-Type -ReferencedAssemblies System -TypeDefinition @'
using System; using System.Net; using System.Net.Sockets; using System.Net.WebSockets; using System.Text; using System.Threading;
public class LgTv : IDisposable {
    ClientWebSocket ws = new ClientWebSocket();
    public LgTv(string ip) {
        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
        // The TV's certificate is self-signed. This process talks to nothing else.
        ServicePointManager.ServerCertificateValidationCallback = (a, b, c, d) => true;
        if (!ws.ConnectAsync(new Uri("wss://" + ip + ":3001"), CancellationToken.None).Wait(5000)) throw new Exception("The TV did not answer");
    }
    public void Send(string s) { ws.SendAsync(new ArraySegment<byte>(Encoding.UTF8.GetBytes(s)), WebSocketMessageType.Text, true, CancellationToken.None).Wait(5000); }
    public string Receive(int ms) {
        var buf = new byte[65536]; var sb = new StringBuilder();
        while (true) {
            var t = ws.ReceiveAsync(new ArraySegment<byte>(buf), CancellationToken.None);
            if (!t.Wait(ms)) throw new Exception("No reply from the TV");
            if (t.Result.MessageType == WebSocketMessageType.Close) throw new Exception("The TV closed the connection");
            sb.Append(Encoding.UTF8.GetString(buf, 0, t.Result.Count));
            if (t.Result.EndOfMessage) return sb.ToString();
        }
    }
    public void Dispose() { ws.Dispose(); }
    public static bool Listening(string ip) {
        using (var c = new TcpClient()) { try { return c.ConnectAsync(ip, 3001).Wait(700) && c.Connected; } catch { return false; } }
    }
}
'@

# Its address can change; its MAC doesn't.
function Get-TvIp {
    $n = Get-NetNeighbor -AddressFamily IPv4 -LinkLayerAddress $Mac -ErrorAction SilentlyContinue |
        Where-Object State -ne 'Unreachable' | Select-Object -First 1
    if ($n) { $n.IPAddress } else { $LastKnownIp }
}

function Send-Wake {
    $packet = [byte[]]((, [byte]0xFF * 6) + (($Mac -split '-' | ForEach-Object { [Convert]::ToByte($_, 16) }) * 16))
    # From each local address, or Windows may pick the VM or Tailscale network.
    $local = Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -like '192.168.*' -and $_.AddressState -eq 'Preferred' }
    foreach ($a in $local) {
        $u = New-Object Net.Sockets.UdpClient (New-Object Net.IPEndPoint ([Net.IPAddress]::Parse($a.IPAddress)), 0)
        try { $u.EnableBroadcast = $true; foreach ($to in '255.255.255.255', (Get-TvIp)) { [void]$u.Send($packet, $packet.Length, $to, 9) } } catch {} finally { $u.Close() }
    }
}

function Connect-Tv([switch]$Pair) {
    $tv = New-Object LgTv (Get-TvIp)
    $payload = @{
        forcePairing = $false; pairingType = 'PROMPT'
        manifest = @{ manifestVersion = 1; appVersion = '1.1'; permissions = @(
            'LAUNCH', 'CONTROL_POWER', 'READ_POWER_STATE', 'READ_RUNNING_APPS', 'READ_INPUT_DEVICE_LIST', 'CONTROL_INPUT_TV') }
    }
    if (Test-Path $KeyFile) { $payload['client-key'] = (Get-Content $KeyFile -Raw).Trim() }
    elseif (-not $Pair) { throw 'Not paired yet: run tv.ps1 pair' }
    $tv.Send((@{ type = 'register'; id = 'register'; payload = $payload } | ConvertTo-Json -Depth 6 -Compress))
    while ($true) {
        $r = $tv.Receive($(if ($Pair) { 90000 } else { 6000 })) | ConvertFrom-Json
        if ($r.type -eq 'registered') {
            New-Item -ItemType Directory -Force (Split-Path $KeyFile) | Out-Null
            [IO.File]::WriteAllText($KeyFile, $r.payload.'client-key')
            return $tv
        }
        if ($r.type -eq 'error') { throw "The TV refused: $($r.error)" }
        if ($r.payload.pairingType -and -not $Pair) { throw 'The TV wants to pair again: run tv.ps1 pair' }
    }
}

function Invoke-Tv($Tv, [string]$Uri, $Payload = @{}) {
    $Tv.Send((@{ type = 'request'; id = $Uri; uri = "ssap://$Uri"; payload = $Payload } | ConvertTo-Json -Compress))
    do { $r = $Tv.Receive(6000) | ConvertFrom-Json } until ($r.id -eq $Uri)
    if ($r.type -eq 'error') { throw "The TV refused ${Uri}: $($r.error)" }
    $r.payload
}

# "Active" is on. In standby the TV may still accept a connection, then hang up,
# not reply, or report "Active Standby" or "Suspend".
function Get-TvState {
    if (-not [LgTv]::Listening((Get-TvIp))) { return 'Off' }
    $tv = $null
    try {
        $tv = Connect-Tv
        (Invoke-Tv $tv 'com.webos.service.tvpower/power/getPowerState').state
    } catch {
        if ("$_" -match 'pair|refused:') { throw }
        'Standby'
    } finally { if ($tv) { $tv.Dispose() } }
}

function Start-Tv {
    $until = (Get-Date).AddSeconds(25)
    do {
        Send-Wake
        Start-Sleep -Milliseconds 700
        # Unpaired, answering at all is the best sign there is.
        $on = if (Test-Path $KeyFile) { (Get-TvState) -eq 'Active' } else { [LgTv]::Listening((Get-TvIp)) }
    } until ($on -or (Get-Date) -gt $until)
    if (-not $on) { throw 'The TV did not turn on' }
}

function Stop-Tv {
    $tv = Connect-Tv
    try { [void](Invoke-Tv $tv 'system/turnOff') } finally { $tv.Dispose() }
}

# Just after waking, the TV may refuse or go back to its last input, so repeat
# until it says it is there.
function Set-PcInput {
    $app = 'com.webos.app.' + $PcInput.Replace('_', '').ToLower()
    $until = (Get-Date).AddSeconds(20)
    do {
        $tv = $null
        try {
            $tv = Connect-Tv
            if ((Invoke-Tv $tv 'com.webos.applicationManager/getForegroundAppInfo').appId -eq $app) { return }
            [void](Invoke-Tv $tv 'tv/switchInput' @{ inputId = $PcInput })
        } catch { $problem = $_ } finally { if ($tv) { $tv.Dispose() } }
        Start-Sleep -Milliseconds 800
    } until ((Get-Date) -gt $until)
    throw "The TV did not switch to ${PcInput}: $problem"
}

switch ($Action) {
    'pair'   { (Connect-Tv -Pair).Dispose(); 'Paired' }
    'status' { Get-TvState }
    'on'     { Start-Tv; if (Test-Path $KeyFile) { Set-PcInput } }
    'hdmi2'  { Set-PcInput }
    'off'    { if ((Get-TvState) -eq 'Active') { Stop-Tv } }
    'toggle' { if ((Get-TvState) -eq 'Active') { Stop-Tv; exit 2 } else { Start-Tv; if (Test-Path $KeyFile) { Set-PcInput } } }
}
