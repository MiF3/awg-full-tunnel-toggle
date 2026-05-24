# AWG Full Tunnel Toggle

Small Windows helper for OpenWrt routers with an existing AWG/AmneziaWG interface.

It lets a user toggle **all traffic from the current Windows PC** through the router's `AWG` tunnel. Other devices in the home network are not affected.

## What It Does

When enabled, the tool:

- detects the current Windows PC LAN IP automatically;
- adds a policy route on the router for that IP only;
- routes that PC through the `AWG` interface;
- adds temporary `nftables` forward/NAT rules;
- temporarily sets local Windows DNS to `1.1.1.1` and `8.8.8.8`;
- flushes Windows DNS cache.

When disabled, it:

- removes the policy route;
- removes temporary `nftables` rules;
- removes `AWG` from the router WAN firewall zone;
- restores Windows DNS to DHCP/automatic;
- flushes Windows DNS cache.

## Requirements

- Windows PC connected to the OpenWrt router.
- SSH access to the router as `root`.
- Existing router IP:
  ```text
  192.168.32.1
  ```
- Existing router tunnel interface:
  ```text
  AWG
  ```
- OpenWrt with `ip`, `nft`, `uci`, and `/etc/init.d/firewall`.

## Usage

Download only:

- `awg-full-tunnel-menu.bat`

The batch file downloads the latest `awg-full-tunnel-menu.ps1` from this repository at launch.

Run:

```text
awg-full-tunnel-menu.bat
```

The tool will ask for administrator permissions because it changes local Windows DNS settings.

Menu:

```text
1. Enable full tunnel for this PC
2. Disable full tunnel for this PC
3. Router debug status
4. Refresh
0. Exit
```

## Configuration

Edit the top of `awg-full-tunnel-menu.ps1` if your router differs:

```powershell
$Router = "192.168.32.1"
$RouterUser = "root"
$Table = "200"
$NftTable = "awg_fulltoggle"
$LanCidr = "192.168.32.0/24"
$LanDev = "br-lan"
$AwgDev = "AWG"
$DnsServers = @("1.1.1.1", "8.8.8.8")
```

## Notes

This is intentionally a per-PC toggle. It does not force the whole home network through AWG.

If the tool is interrupted after enabling, run it again and choose:

```text
2. Disable full tunnel for this PC
```

## License

MIT
