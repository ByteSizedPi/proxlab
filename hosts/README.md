# Host files

Files that live on the hosts themselves, outside Docker and Komodo. Nothing
deploys them. Copy them by hand with the steps below, and keep this folder in
step with the hosts.

| File | Host path |
|---|---|
| `pve/cluster.fw` | `/etc/pve/firewall/cluster.fw` on pve |
| `pve/host.fw` | `/etc/pve/nodes/pve/host.fw` on pve |
| `pve-prod/host-input.nft` | `/etc/nftables.d/host-input.nft` on pve-prod |
| `pve-prod/host-input.service` | `/etc/systemd/system/host-input.service` on pve-prod |

## Firewalls (audit findings 2 and 9, 2026-12-19)

Before you start:

1. Open the iDRAC console of pve in a browser (`https://10.42.0.161`) and log
   in. It reaches pve when the network does not.
2. Make sure `ssh pve-ts` and `ssh pve-prod-ts` work. Both firewalls accept the
   tailnet, so the tailnet stays a way in.
3. Give jj-laptop a DHCP reservation for `10.42.0.145` on the AX10. Both
   firewalls allow SSH over the LAN from that address only.

### pve-prod

Each step uses a 5-minute dead-man timer. If the firewall locks you out, the
timer removes the table. Cancel the timer only after the checks pass.

```sh
# On jj-laptop
scp hosts/pve-prod/host-input.nft hosts/pve-prod/host-input.service pve-prod:/tmp/

# On pve-prod
sudo install -D -m 644 /tmp/host-input.nft /etc/nftables.d/host-input.nft
sudo install -m 644 /tmp/host-input.service /etc/systemd/system/host-input.service
sudo systemd-run --unit=fw-deadman --on-active=5m /usr/sbin/nft delete table inet host_input
sudo systemctl daemon-reload
sudo systemctl start host-input
```

Check from a NEW terminal on jj-laptop, while the old session stays open:

```sh
ssh pve-prod true && echo ssh-lan-ok
ssh pve-prod-ts true && echo ssh-tailnet-ok
curl -so /dev/null -w '%{http_code}\n' https://komodo.admin.jjventer.co.za/   # 200
curl -so /dev/null -w '%{http_code}\n' https://jellyfin.home.jjventer.co.za/  # 302
nc -zw3 10.42.0.11 445 || echo smb-lan-closed
```

If all pass:

```sh
sudo systemctl stop fw-deadman.timer
sudo systemctl enable host-input
```

Rollback: `sudo systemctl disable --now host-input`.

### pve

The running pve-firewall service reads `/etc/pve/firewall/` every 10 seconds.
A `cluster.fw` with `enable: 1` is live within 10 seconds of the copy. So
copy it with `enable: 0` first, and look at the compiled rules.

```sh
# On jj-laptop
scp hosts/pve/cluster.fw hosts/pve/host.fw pve:/root/

# On pve
sed 's/^enable: 1$/enable: 0/' /root/cluster.fw > /etc/pve/firewall/cluster.fw
cp /root/host.fw /etc/pve/nodes/pve/host.fw
pve-firewall compile | grep -E 'management|tailscale0|41641' | head
```

Then turn it on with a dead-man timer:

```sh
systemd-run --unit=fw-deadman --on-active=5m pve-firewall stop
cp /root/cluster.fw /etc/pve/firewall/cluster.fw
sleep 15; pve-firewall status   # enabled/running
```

Check from a NEW terminal on jj-laptop:

```sh
ssh pve true && echo ssh-lan-ok
ssh pve-ts true && echo ssh-tailnet-ok
curl -so /dev/null -w '%{http_code}\n' https://proxmox.admin.jjventer.co.za/  # 200
nc -zw3 10.42.0.10 111 || echo rpcbind-lan-closed
dig +short @10.42.0.12 debian.org   # LXC 100 still answers (guests are not filtered)
tailscale ping -c 1 pve-tailscale-lxc   # LXC 101 still answers
```

Also check from a LAN host that is NOT in the management set. Each port
must print `blocked`:

```sh
pct exec 100 -- sh -c 'for p in 8006 22 3128; do timeout 3 bash -c "</dev/tcp/10.42.0.10/$p" 2>/dev/null && echo "$p OPEN" || echo "$p blocked"; done'
```

If all pass: `systemctl stop fw-deadman.timer`.

Applied 2026-12-19. The first attempt left 8006, 22 and 3128 open to the
whole LAN, because pve-firewall adds its `local_network` alias to the
management set. The `[ALIASES]` entry in `cluster.fw` fixes that.
`pve-firewall compile` shows nothing while the firewall is disabled, so the
compile step above only shows that the files parse.

pve-prod: applied 2026-12-19. Its only drops in a 40-second log were the
AX10's TP-Link discovery broadcasts (UDP 20002) and IGMP queries.

If you are locked out: in the iDRAC console, run `pve-firewall stop`, then set
`enable: 0` in `/etc/pve/firewall/cluster.fw`.
