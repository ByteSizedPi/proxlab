# Host files

Files that live on the hosts themselves, outside Docker and Komodo. Nothing
deploys them. Copy them by hand with the steps below, and keep this folder in
step with the hosts.

| File | Host path |
|---|---|
| `pve/cluster.fw` | `/etc/pve/firewall/cluster.fw` on pve |
| `pve/host.fw` | `/etc/pve/nodes/pve/host.fw` on pve |
| `pve/100.fw` | `/etc/pve/firewall/100.fw` on pve (LXC 100, adguard) |
| `pve-prod/host-input.nft` | `/etc/nftables.d/host-input.nft` on pve-prod |
| `pve-prod/host-input.service` | `/etc/systemd/system/host-input.service` on pve-prod |
| `pve-prod/daemon.json` | `/etc/docker/daemon.json` on pve-prod |
| `jjserver/adguard/compose.yaml` | `/home/jjserver/adguard/compose.yaml` on jjserver, started with `docker compose up -d` |

## Docker address pool (audit finding 8, 2026-12-19)

`pve-prod/daemon.json` makes Docker cut new networks as `/24`s from
`172.16.0.0/12`. Without it, Docker gives each network a whole `/16` from
`172.17` to `172.31`. That is 15 networks, and the 16th onwards came from
`192.168.0.0/16`, the range many home and hotel networks use. A laptop or a
VPN on such a network then cannot reach that container network, and the
container cannot reach the laptop.

Why these values:

- The pool stays inside `172.16.0.0/12`, so the Traefik allowlists in
  `stacks/platform/traefik/dynamic/middlewares.yml` still match every network.
- `bip` keeps `docker0` on `172.17.0.1`. Komodo Periphery listens on
  `172.17.0.1:8120`, and `host.docker.internal` resolves there. Without
  `bip`, Docker could give `docker0` the first `/24` of the pool.
- A pool applies only to networks created after the change. `ingress`
  (`172.22.0.0/16`) and `tunnel` (`172.31.0.0/24`) keep their subnets, and
  the addresses that stacks name inside them stay valid.

Applying it restarts every container (`live-restore` is off). To move an old
network into the pool, take its stack down and up again.

## Firewalls (audit findings 2 and 9, 2026-12-19)

Before you start:

1. Open the iDRAC console of pve in a browser (`https://10.42.0.14`) and log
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
dig +short @10.42.0.12 debian.org   # LXC 100 still answers (100.fw allows DNS from all)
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

### LXC 100 (adguard)

`100.fw` keeps DNS open to everyone and limits the plain-HTTP web UI and SSH
to pve-prod and jj-laptop. pve-firewall ignores the file until the
container's `net0` has `firewall=1`. Setting that flag on the running
container did not drop DNS: 40 queries in 20 seconds all got an answer.

```sh
# On jj-laptop
scp hosts/pve/100.fw pve:/root/

# On pve
systemd-run --unit=fw100-deadman --on-active=5m sh -c 'sed -i "s/^enable: 1$/enable: 0/" /etc/pve/firewall/100.fw'
cp /root/100.fw /etc/pve/firewall/100.fw
pct set 100 --net0 name=eth0,bridge=vmbr0,firewall=1,gw=10.42.0.1,hwaddr=BC:24:11:5E:1D:23,ip=10.42.0.12/24,type=veth
```

Check:

```sh
# From LXC 101 (outside the set): no web UI, DNS still works
pct exec 101 -- curl -so /dev/null -w '%{http_code}\n' --max-time 5 http://10.42.0.12/   # 000
pct exec 101 -- getent hosts cloudflare.com
# From jj-laptop and pve-prod: the UI answers 302
curl -so /dev/null -w '%{http_code}\n' http://10.42.0.12/
# The next adguard-sync run logs "Sync done"
ssh pve-prod 'docker logs --since 11m adguard-sync 2>&1 | grep -E "Sync done|ERROR"'
```

If all pass: `systemctl stop fw100-deadman.timer`. Applied 2026-12-19.

If DNS breaks: run `pct set 100 --net0` again without `firewall=1`. That
takes the container out of the firewall bridge.
