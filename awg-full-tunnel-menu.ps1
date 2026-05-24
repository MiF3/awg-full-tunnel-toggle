$ErrorActionPreference = "Stop"

$Router = "192.168.32.1"
$RouterUser = "root"
$Table = "200"
$NftTable = "awg_fulltoggle"
$LanCidr = "192.168.32.0/24"
$LanDev = "br-lan"
$AwgDev = "AWG"
$DnsServers = @("1.1.1.1", "8.8.8.8")

function Invoke-Router {
    param(
        [Parameter(Mandatory = $true)]
        [string] $Command,
        [string[]] $Arguments = @()
    )

    $sshArgs = @("-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "$RouterUser@$Router", $Command) + $Arguments
    & ssh.exe @sshArgs
}

function Get-CurrentNetwork {
    $cfg = Get-NetIPConfiguration |
        Where-Object {
            $_.IPv4DefaultGateway -and
            $_.IPv4DefaultGateway.NextHop -eq $Router -and
            $_.IPv4Address
        } |
        Select-Object -First 1

    if (-not $cfg) {
        $cfg = Get-NetIPConfiguration |
            Where-Object { $_.IPv4DefaultGateway -and $_.IPv4Address } |
            Select-Object -First 1
    }

    if (-not $cfg) {
        throw "Could not detect active network interface."
    }

    [pscustomobject]@{
        InterfaceAlias = $cfg.InterfaceAlias
        IP = $cfg.IPv4Address[0].IPAddress
    }
}

function Get-TunnelEnabled {
    param([string] $ClientIP)

    & ssh.exe -o BatchMode=yes -o ConnectTimeout=8 "$RouterUser@$Router" "ip rule show | grep -q 'from $ClientIP lookup $Table'" *> $null
    return $LASTEXITCODE -eq 0
}

function Get-DnsStatus {
    param([string] $InterfaceAlias)

    $dns = (Get-DnsClientServerAddress -AddressFamily IPv4 -InterfaceAlias $InterfaceAlias).ServerAddresses
    if ($dns) {
        return ($dns -join ", ")
    }
    return "auto/DHCP"
}

function New-RemoteScript {
    @'
#!/bin/sh
set -eu

ACTION="$1"
CLIENT="$2"
TABLE="200"
NFT_TABLE="awg_fulltoggle"
LAN_CIDR="192.168.32.0/24"
LAN_DEV="br-lan"
AWG_DEV="AWG"

enable_tunnel() {
    ip route replace "$LAN_CIDR" dev "$LAN_DEV" table "$TABLE"
    ip route replace default dev "$AWG_DEV" table "$TABLE"
    ip rule show | grep -q "from $CLIENT lookup $TABLE" || ip rule add priority 10000 from "$CLIENT/32" table "$TABLE"

    nft list table inet "$NFT_TABLE" >/dev/null 2>&1 || nft add table inet "$NFT_TABLE"
    nft list chain inet "$NFT_TABLE" forward >/dev/null 2>&1 || \
        nft add chain inet "$NFT_TABLE" forward '{ type filter hook forward priority -1; policy accept; }'
    nft list chain inet "$NFT_TABLE" postrouting >/dev/null 2>&1 || \
        nft add chain inet "$NFT_TABLE" postrouting '{ type nat hook postrouting priority srcnat; policy accept; }'

    nft list chain inet "$NFT_TABLE" forward | grep -q "ip saddr $CLIENT iifname \"$LAN_DEV\" oifname \"$AWG_DEV\"" || \
        nft add rule inet "$NFT_TABLE" forward ip saddr "$CLIENT" iifname "$LAN_DEV" oifname "$AWG_DEV" counter accept
    nft list chain inet "$NFT_TABLE" forward | grep -q "ip daddr $CLIENT iifname \"$AWG_DEV\" oifname \"$LAN_DEV\"" || \
        nft add rule inet "$NFT_TABLE" forward ip daddr "$CLIENT" iifname "$AWG_DEV" oifname "$LAN_DEV" ct state established,related counter accept
    nft list chain inet "$NFT_TABLE" postrouting | grep -q "ip saddr $CLIENT oifname \"$AWG_DEV\"" || \
        nft add rule inet "$NFT_TABLE" postrouting ip saddr "$CLIENT" oifname "$AWG_DEV" counter masquerade

    uci show firewall.@zone[1].network | grep -q "'$AWG_DEV'" || uci add_list firewall.@zone[1].network="$AWG_DEV"
    uci commit firewall
    /etc/init.d/firewall reload
    ip route flush cache
}

disable_tunnel() {
    ip rule del priority 10000 from "$CLIENT/32" table "$TABLE" 2>/dev/null || true
    ip route flush table "$TABLE" 2>/dev/null || true
    nft delete table inet "$NFT_TABLE" 2>/dev/null || true
    uci del_list firewall.@zone[1].network="$AWG_DEV" 2>/dev/null || true
    uci commit firewall
    /etc/init.d/firewall reload
    ip route flush cache
}

case "$ACTION" in
    enable)
        enable_tunnel
        ;;
    disable)
        disable_tunnel
        ;;
    status)
        echo "--- rules ---"
        ip rule show
        echo "--- table $TABLE ---"
        ip route show table "$TABLE" 2>/dev/null || true
        echo "--- firewall wan networks ---"
        uci show firewall.@zone[1].network
        echo "--- nft ---"
        nft list table inet "$NFT_TABLE" 2>/dev/null || true
        ;;
    *)
        echo "Unknown action: $ACTION" >&2
        exit 2
        ;;
esac
'@
}

function Invoke-TunnelAction {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet("enable", "disable", "status")]
        [string] $Action,
        [Parameter(Mandatory = $true)]
        [string] $ClientIP
    )

    $tmp = Join-Path $env:TEMP "awg-fulltoggle-router.sh"
    New-RemoteScript | Set-Content -LiteralPath $tmp -Encoding ascii

    $remoteTmp = "/tmp/awg-fulltoggle-router.sh"
    & scp.exe -q -o BatchMode=yes -o ConnectTimeout=8 $tmp "$RouterUser@$Router`:$remoteTmp"
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to copy router helper script."
    }

    & ssh.exe -o BatchMode=yes -o ConnectTimeout=8 "$RouterUser@$Router" "sh $remoteTmp $Action $ClientIP; rc=`$?; rm -f $remoteTmp; exit `$rc"
    if ($LASTEXITCODE -ne 0) {
        throw "Router action failed: $Action"
    }
}

function Set-TunnelDns {
    param([string] $InterfaceAlias)

    Set-DnsClientServerAddress -InterfaceAlias $InterfaceAlias -ServerAddresses $DnsServers
    ipconfig /flushdns | Out-Null
}

function Reset-TunnelDns {
    param([string] $InterfaceAlias)

    Set-DnsClientServerAddress -InterfaceAlias $InterfaceAlias -ResetServerAddresses
    ipconfig /flushdns | Out-Null
}

function Test-ExternalIP {
    try {
        return (curl.exe -sS --connect-timeout 8 --max-time 15 "https://api.ipify.org?format=json")
    } catch {
        return "External IP test failed: $($_.Exception.Message)"
    }
}

function Show-Menu {
    Clear-Host
    Write-Host "======================================================="
    Write-Host "             AWG FULL TUNNEL TOGGLE"
    Write-Host "======================================================="
    Write-Host ""

    $net = Get-CurrentNetwork
    $enabled = Get-TunnelEnabled -ClientIP $net.IP
    $dns = Get-DnsStatus -InterfaceAlias $net.InterfaceAlias

    Write-Host "Router:       $Router"
    Write-Host "PC interface: $($net.InterfaceAlias)"
    Write-Host "PC IP:        $($net.IP)"
    Write-Host "DNS mode:     $dns"
    Write-Host ("Tunnel state: " + $(if ($enabled) { "ENABLED" } else { "disabled" }))
    Write-Host ""
    Write-Host "======================================================="
    Write-Host "1. Enable full tunnel for this PC"
    Write-Host "2. Disable full tunnel for this PC"
    Write-Host "3. Router debug status"
    Write-Host "4. Refresh"
    Write-Host "0. Exit"
    Write-Host "======================================================="
    Write-Host ""

    return @($net, (Read-Host "Select option (0-4)"))
}

while ($true) {
    try {
        $result = Show-Menu
        $net = $result[0]
        $choice = $result[1]

        switch ($choice) {
            "1" {
                Clear-Host
                Write-Host "Enabling full tunnel for $($net.IP)..."
                Invoke-TunnelAction -Action enable -ClientIP $net.IP
                Write-Host "Setting local DNS to $($DnsServers -join ', ')..."
                Set-TunnelDns -InterfaceAlias $net.InterfaceAlias
                Write-Host ""
                Write-Host "External IP:"
                Write-Host (Test-ExternalIP)
                Write-Host ""
                Read-Host "Press Enter"
            }
            "2" {
                Clear-Host
                Write-Host "Disabling full tunnel for $($net.IP)..."
                Invoke-TunnelAction -Action disable -ClientIP $net.IP
                Write-Host "Restoring DNS to DHCP/automatic..."
                Reset-TunnelDns -InterfaceAlias $net.InterfaceAlias
                Write-Host ""
                Write-Host "External IP:"
                Write-Host (Test-ExternalIP)
                Write-Host ""
                Read-Host "Press Enter"
            }
            "3" {
                Clear-Host
                Invoke-TunnelAction -Action status -ClientIP $net.IP
                Write-Host ""
                Read-Host "Press Enter"
            }
            "4" {
                continue
            }
            "0" {
                break
            }
            default {
                continue
            }
        }
    } catch {
        Write-Host ""
        Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
        Write-Host ""
        Read-Host "Press Enter"
    }
}
