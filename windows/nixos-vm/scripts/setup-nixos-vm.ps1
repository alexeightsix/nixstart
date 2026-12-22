#Requires -RunAsAdministrator
# Creates a Hyper-V VM for NixOS on its own NAT network and forwards LAN port 22 to it.
# Run once from an elevated PowerShell:  powershell -ExecutionPolicy Bypass -File .\setup-nixos-vm.ps1

$ErrorActionPreference = 'Stop'

$VmName     = 'vm'
$SwitchName = 'NixNAT'
$NatName    = 'NixNAT'
$Prefix     = '192.168.100'          # VM network: 192.168.100.0/24
$HostIp     = "$Prefix.1"            # gateway on the Windows side
$VmIp       = "$Prefix.10"           # static IP set inside NixOS
$HostPort   = 22                     # port on the Windows PC's LAN address
$Iso        = Join-Path $env:USERPROFILE 'Downloads\nixos-minimal-26.11.3145.278fc0985ac9-x86_64-linux.iso'
$ExpectedSha = '3d00283f656aa9617b4352c0d18f61ee23670832a3ef9c7a52534445517c47bb'

function Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }

# 1. ISO present and intact
Step 'Checking ISO'
if (-not (Test-Path $Iso)) { throw "ISO not found at $Iso" }
$sha = (Get-FileHash $Iso -Algorithm SHA256).Hash.ToLower()
if ($sha -ne $ExpectedSha) { throw "SHA-256 mismatch: got $sha" }
Write-Host "    SHA-256 OK"

# 2. Host port 22 must be free (Windows OpenSSH Server would clash)
Step "Checking that port $HostPort is free on the host"
$busy = Get-NetTCPConnection -LocalPort $HostPort -State Listen -ErrorAction SilentlyContinue
if ($busy) {
    $owner = ($busy | Select-Object -First 1).OwningProcess
    throw "Port $HostPort is already in use by PID $owner ($((Get-Process -Id $owner).ProcessName)). Stop that service or change `$HostPort."
}

# 3. Internal switch + NAT
Step "Creating switch $SwitchName and NAT $Prefix.0/24"
if (-not (Get-VMSwitch -Name $SwitchName -ErrorAction SilentlyContinue)) {
    New-VMSwitch -Name $SwitchName -SwitchType Internal | Out-Null
}
$ifIndex = (Get-NetAdapter -Name "vEthernet ($SwitchName)").ifIndex
if (-not (Get-NetIPAddress -InterfaceIndex $ifIndex -IPAddress $HostIp -ErrorAction SilentlyContinue)) {
    New-NetIPAddress -InterfaceIndex $ifIndex -IPAddress $HostIp -PrefixLength 24 | Out-Null
}
if (-not (Get-NetNat -Name $NatName -ErrorAction SilentlyContinue)) {
    New-NetNat -Name $NatName -InternalIPInterfaceAddressPrefix "$Prefix.0/24" | Out-Null
}

# 4. VM: Gen 2, Secure Boot off, 4 GB dynamic RAM, 8 vCPU, 64 GB dynamic disk (skipped if it exists)
Step "Creating VM $VmName"
if (Get-VM -Name $VmName -ErrorAction SilentlyContinue) {
    Write-Host "    VM '$VmName' already exists - keeping it"
} else {
    $vhdDir = (Get-VMHost).VirtualHardDiskPath
    $vhd = Join-Path $vhdDir "$VmName.vhdx"
    New-VM -Name $VmName -Generation 2 -MemoryStartupBytes 4GB -NewVHDPath $vhd -NewVHDSizeBytes 64GB -SwitchName $SwitchName | Out-Null
}
if ((Get-VM -Name $VmName).State -eq 'Off') {
    Set-VM -Name $VmName -ProcessorCount 8 -DynamicMemory -MemoryMinimumBytes 1GB -MemoryMaximumBytes 12GB -AutomaticCheckpointsEnabled $false -AutomaticStartAction Start -AutomaticStartDelay 0 -AutomaticStopAction ShutDown
    Set-VMFirmware -VMName $VmName -EnableSecureBoot Off
}
Get-VMNetworkAdapter -VMName $VmName | Connect-VMNetworkAdapter -SwitchName $SwitchName
if (-not (Get-VMDvdDrive -VMName $VmName)) { Add-VMDvdDrive -VMName $VmName -Path $Iso }
$disk = Get-VMHardDiskDrive -VMName $VmName | Where-Object { $_.Path -like '*.vhdx' } | Select-Object -First 1
if ((Get-VM -Name $VmName).State -eq 'Off') {
    Set-VMFirmware -VMName $VmName -BootOrder (Get-VMDvdDrive -VMName $VmName), $disk
}
Enable-VMIntegrationService -VMName $VmName -Name 'Guest Service Interface'

# 4b. Pass the ext3 backup drive (WD Blue SA510 1TB) through to the VM.
#     Taking it offline in Windows does not modify its data; NixOS mounts it read-only.
Step 'Passing the backup drive through to the VM'
$backup = @(Get-Disk | Where-Object { $_.FriendlyName -like '*WD Blue SA510*' })
if ($backup.Count -ne 1) { throw "Expected exactly one 'WD Blue SA510' disk, found $($backup.Count). Not touching any disk." }
$backup = $backup[0]
if ($backup.IsBoot -or $backup.IsSystem) { throw "Disk $($backup.Number) is a boot/system disk. Refusing." }
$letters = Get-Partition -DiskNumber $backup.Number -ErrorAction SilentlyContinue | Where-Object DriveLetter
if ($letters) { throw "Disk $($backup.Number) has a Windows drive letter ($($letters.DriveLetter -join ',')). Refusing." }
Write-Host "    Disk $($backup.Number): $($backup.FriendlyName), $([math]::Round($backup.Size/1GB)) GB, serial $($backup.SerialNumber)"
if (-not $backup.IsOffline) { Set-Disk -Number $backup.Number -IsOffline $true }
if (Get-VMHardDiskDrive -VMName $VmName | Where-Object { $_.DiskNumber -eq $backup.Number }) {
    Write-Host "    Already attached"
} else {
    Add-VMHardDiskDrive -VMName $VmName -ControllerType SCSI -DiskNumber $backup.Number
}

# 5. Forward LAN:22 -> VM:22, LAN-only firewall rule
Step "Forwarding host port $HostPort to ${VmIp}:22"
Get-NetNatStaticMapping -NatName $NatName -ErrorAction SilentlyContinue |
    Where-Object { $_.ExternalPort -eq $HostPort } | Remove-NetNatStaticMapping -Confirm:$false
Add-NetNatStaticMapping -NatName $NatName -Protocol TCP -ExternalIPAddress 0.0.0.0 -ExternalPort $HostPort -InternalIPAddress $VmIp -InternalPort 22 | Out-Null
if (-not (Get-NetFirewallRule -DisplayName 'NixOS VM SSH' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName 'NixOS VM SSH' -Direction Inbound -Protocol TCP -LocalPort $HostPort -RemoteAddress LocalSubnet -Profile Any -Action Allow | Out-Null
}

# 6. Boot it
Step 'Starting VM'
if ((Get-VM -Name $VmName).State -ne 'Running') { Start-VM -Name $VmName }
Get-VM -Name $VmName | Format-Table Name, State, CPUUsage, MemoryAssigned, Uptime -AutoSize
Get-VMHardDiskDrive -VMName $VmName | Format-Table ControllerType, Path, DiskNumber -AutoSize
Get-NetNatStaticMapping -NatName $NatName | Format-Table ExternalPort, InternalIPAddress, InternalPort -AutoSize
Write-Host ""
Write-Host "Done. VM '$VmName' is booting the NixOS installer." -ForegroundColor Green
Write-Host "Inside NixOS it will use $VmIp (gateway $HostIp). SSH from your LAN: ssh vm@<this PC's LAN IP>"
