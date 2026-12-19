# Hardware notes: pve (PowerEdge R720)

Host `pve` at `10.42.0.10`. Changes made outside the Komodo stacks go here.

## 2026-08-05 — loud fans traced to two dead iDRAC temperature sensors

### Symptom

The fans went loud with no warning. Jellyfin was the suspect, because a
trickplay job was running in `pve-prod` at the time. Jellyfin was not the
cause.

### Measurements

Nothing in either OS explained the noise:

| Sensor | Reading |
|---|---|
| CPU package 0 | 33 C |
| CPU package 1 | 45 C |
| Drives 0 and 1 (behind the PERC) | 24 C and 23 C, trip point 60 C |
| I350 NIC | 40 C |
| System draw | 158 W |
| `pve` load average | 1.58 |

The IPMI side told a different story:

```
Fan1  8280 RPM    Fan4  8760 RPM
Fan2  8160 RPM    Fan5  9960 RPM
Fan3  8280 RPM    Fan6  9840 RPM

Inlet Temp   04h | ok | 7.1 | 14 degrees C
Exhaust Temp 01h | ok | 7.1 | 21 degrees C
Temp         0Eh | ns | 3.1 | No Reading
Temp         0Fh | ns | 3.2 | No Reading
```

### Cause

Sensors `0Eh` and `0Fh` are the two processor temperature sensors, entity
`3.1` and `3.2`. Both report `No Reading`. iDRAC has lost its PECI path to the
CPU thermal sensors, and with no CPU temperature to work from it fails safe and
drives the fans hard.

The CPUs themselves are fine. The Linux `coretemp` driver reads the on-die
sensors without trouble (33 C and 45 C above). Only the BMC's reading path is
broken.

A 14 C inlet against a 21 C exhaust is a 7 C rise. The chassis is heavily
overcooled for the load it carries.

### Second finding: PSU 2 has no mains

```
Status         62h | ok | 10.1 | Presence detected
Status         63h | ok | 10.2 | Presence detected, Power Supply AC lost
PS Redundancy  74h | ns |  7.1 | No Reading
```

PSU 2 is seated but has no AC, so the machine has no PSU redundancy. The System
Event Log shows `Power Supply AC lost` asserting on most days since 27 June
2026, at times spread across the day (05:11, 08:38, 13:19, 16:32, 17:43). The
most recent assertion is 08:36:20 on 5 August 2026, which is the same second
the host booted.

I have not established whether the repeated AC loss is load shedding, a failed
PSU, or a loose cable.

**Update after the iDRAC reset:** the `AC lost` flag on PSU 2 cleared and did
not return. It was stale BMC state, not a live power fault. `PS Redundancy`
still reads `No Reading`. No new SEL entry has appeared since 08:36:20 on
5 August 2026.

### Outcome of the iDRAC cold reset, 2026-08-05

`ipmitool mc reset cold` did **not** fix the processor sensors. After the BMC
finished its sensor scan:

```
Inlet Temp   04h | ok | 7.1 | 14 degrees C     (recovered)
Exhaust Temp 01h | ok | 7.1 | 21 degrees C     (recovered)
Temp         0Eh | ns | 3.1 | No Reading       (still dead)
Temp         0Fh | ns | 3.2 | No Reading       (still dead)

Fan1 9960 RPM   Fan2 9720 RPM   Fan3 9840 RPM
Fan4 9480 RPM   Fan5 9840 RPM   Fan6 9840 RPM
```

The fans got **louder**, not quieter. They were 8160-9960 RPM before the reset
and are 9480-9960 RPM after it. All six now sit near the top of their range.

Linux `coretemp` still reads the CPUs without trouble, at 33 C and 43 C, so the
processors and their on-die sensors remain healthy. Only iDRAC's PECI path is
broken.

iDRAC firmware is 2.65, which is the last release for iDRAC7. There is no
firmware update to apply.

Both processor sensors failing at the same moment points at iDRAC rather than
at the CPUs. The trigger was the unclean power-loss reboot at 08:36:20.

**Next thing to try: a full AC power drain.** A BMC cold reset leaves the BMC
powered, so it does not clear all latched state. Shut the host down, unplug
both PSU cables, hold the power button for 30 seconds to drain flea power, wait
a minute, then reconnect. This clears state that `mc reset cold` cannot. It
fits the existing nightly shutdown.

### RESOLVED by the power drain, 2026-08-06

The drain worked. The host came back up at 10:04:58 and both processor sensors
report again:

```
Temp 0Eh | ok | 3.1 | 37 degrees C     was: No Reading
Temp 0Fh | ok | 3.2 | 37 degrees C     was: No Reading
```

iDRAC's readings now agree with what Linux `coretemp` sees independently
(36 C and 37 C), so the PECI path is genuinely correct rather than returning
filler values.

Fan speeds under restored automatic control, measured 4 minutes after boot:

| | Broken | Fixed |
|---|---|---|
| Fan1 | 9960 RPM | 3360 RPM |
| Fan2 | 9720 RPM | 3240 RPM |
| Fan3 | 9840 RPM | 3240 RPM |
| Fan4 | 9600 RPM | 3840 RPM |
| Fan5 | 9960 RPM | 5040 RPM |
| Fan6 | 9840 RPM | 4920 RPM |

Fans 5 and 6 sitting higher than 1 to 4 is normal asymmetry on this chassis.

Manual fan control was cleared by the power cycle. `ipmitool raw 0x30 0x30 0x01
0x01` was run afterwards to confirm automatic mode explicitly.

**The recipe, for next time.** If the fans go loud after an unclean power loss,
check `ipmitool sdr type temperature` for `0Eh` and `0Fh` reading `No Reading`.
`ipmitool mc reset cold` does **not** fix it and made the fans louder. A full AC
drain does. The BMC needs about 3 to 5 minutes after boot to repopulate its
sensor scan, and reading it earlier shows `No Reading` on everything, which
looks like failure but is not.

### Still outstanding: PSU 2 has no cable

The second cable was not connected during the drain. `AC lost` re-asserted at
09:56:31 on 6 August 2026 when power was restored, and `PS Redundancy` still
reads `No Reading`. The machine runs on one supply. The second supply is
present in bay 10.2 and needs only a C13 cable.

**Superseded 2026-09-10:** PSU 2 now has a cable and mains power, but it
reports a power-good failure. See "PSU 2 has mains, but reports a power-good
failure" at the end of this file.

## Change log

### ipmitool installed on `pve`, 2026-08-05

```
apt-get install -y ipmitool
```

Pulled in `openipmi` and `libsnmp40t64`. `ipmievd.service` was left disabled.

Installed because `pve` has `/dev/ipmi0` and a detected BMC but had no IPMI
userspace tool, so the fan speeds and the System Event Log could not be read.

To remove: `apt purge ipmitool openipmi`.

### Manual fan control set to 20%, 2026-08-05 16:20 SAST

**This is a temporary measure and it is currently active.**

```
ipmitool raw 0x30 0x30 0x01 0x00        # take manual control
ipmitool raw 0x30 0x30 0x02 0xff 0x14   # all fans to 20%
```

Result, measured right after:

| | Before | After |
|---|---|---|
| Fan1 | 9960 RPM | 5040 RPM |
| Fan2 | 9720 RPM | 4800 RPM |
| Fan3 | 9840 RPM | 4920 RPM |
| Fan4 | 9600 RPM | 4680 RPM |
| Fan5 | 9960 RPM | 5040 RPM |
| Fan6 | 9840 RPM | 5040 RPM |

The fans keep spooling down for a few minutes after the command. They settled
at about 3300 RPM, roughly a third of where they started.

CPU package 1 rose from 45 C to 48 C on the reduced airflow and held there.
Package 0 stayed at 34 C. Inlet 14 C, exhaust 21 C.

**The thermal safety net is off.** Sensors `0Eh` and `0Fh` are still dead, so
iDRAC has no CPU temperature and cannot raise the fans if a processor heats up.
Watch `coretemp` through the OS instead:

```
ssh pve 'sensors 2>/dev/null || grep -H . /sys/class/hwmon/hwmon*/temp1_input'
```

To hand control back to iDRAC at any time:

```
ipmitool raw 0x30 0x30 0x01 0x01
```

The setting does not survive a reboot or an iDRAC reset, so the planned power
drain clears it automatically.

### SSH key auth from jj-laptop to `pve`, 2026-08-05

`pve` prompted for the root password on every connection. The laptop's existing
`~/.ssh/id_ed25519` key was installed:

```
ssh-copy-id -i ~/.ssh/id_ed25519.pub pve
```

On Proxmox, `/root/.ssh/authorized_keys` is a symlink to
`/etc/pve/priv/authorized_keys` on the pmxcfs filesystem. The append worked
through the symlink. The file now holds two keys: Proxmox's own `root@pve` RSA
key and the laptop's ed25519 key.

The `Host pve` block in `~/.ssh/config` on jj-laptop gained:

```
  IdentityFile ~/.ssh/id_ed25519
  IdentitiesOnly yes
```

Verified with `ssh -o BatchMode=yes pve`, which disables password fallback.

`pve-prod` already accepted the same key, so it needed no change.

Note: the key has no passphrase, and no ssh-agent runs on jj-laptop. Anyone
with read access to `~/.ssh/id_ed25519` gets root on `pve`.

### Useful commands on this host

```
ipmitool sdr type fan             # fan RPM
ipmitool sdr type temperature     # inlet, exhaust, per-CPU
ipmitool sel list                 # System Event Log
ipmitool mc reset cold            # reset iDRAC, ~2 min, does not reboot the host
```

Manual fan control, if the automatic curve stays broken:

```
ipmitool raw 0x30 0x30 0x01 0x00        # take manual control
ipmitool raw 0x30 0x30 0x02 0xff 0x14   # set all fans to 20%
ipmitool raw 0x30 0x30 0x01 0x01        # hand back to automatic
```

Manual control does not survive a reboot or an iDRAC reset. It also removes the
machine's own thermal protection, so use it only with the caveat below.

**Caveat.** Manual control silences the symptom and keeps the broken sensors
broken. With `0Eh` and `0Fh` dead, iDRAC cannot raise the fans if a CPU gets
hot. Fix the sensors first. Fall back to manual control only if the iDRAC reset
does not restore them.

---

## pve-prod: GitHub SSH key and host rename (2026-08-07)

### GitHub deploy access

`pve-prod` had no SSH keypair, only `authorized_keys`. Private clones from
GitHub failed with `Permission denied (publickey)`.

Generated on the host:

```
ssh-keygen -t ed25519 -N "" -C "jj@app-prod" -f ~/.ssh/id_ed25519
```

The public key was added to the `ByteSizedPi` GitHub account by hand as an
Authentication key. Verified with `ssh -T git@github.com` on the host, which
returns `Hi ByteSizedPi!`.

The key has **no passphrase**, so unattended `git pull` works. Anyone with read
access to `/home/jj/.ssh/id_ed25519` on `pve-prod` can read every private repo
on that account.

The key comment still reads `jj@app-prod` because it was generated before the
rename below. Cosmetic only.

### Host rename: app-prod to pve-prod

The host answered as `app-prod` while `~/.ssh/config` on jj-laptop, the docs,
and most comments called it `pve-prod`. Three names for one machine. Converged
on `pve-prod`.

Changed on the host:

```
sudo hostnamectl set-hostname pve-prod
sudo sed -i "s/^127\.0\.1\.1.*/127.0.1.1 pve-prod pve-prod/" /etc/hosts
sudo tailscale set --hostname=pve-prod
```

`/etc/hosts` was backed up to `/etc/hosts.bak-2026-08-07` first.

The Tailscale rename changes the MagicDNS name from `app-prod.tail2d486a.ts.net`
to `pve-prod.tail2d486a.ts.net`. On jj-laptop the `app-prod-ts` block in
`~/.ssh/config` became `pve-prod-ts` with the new HostName. The old name was
removed from `known_hosts` with `ssh-keygen -R`, and the new one was added after
confirming both paths present the same ED25519 fingerprint
`SHA256:02sPbL/9TOJYlLsOC6GVpliSQmvy1wjeQn+fAxnI6yc`.

Also renamed in this repo: the Komodo Server resource name in
`komodo/resources/servers.toml` and 18 `server =` lines in
`komodo/resources/stacks.toml`, the Homepage `server:` keys in
`stacks/platform/homepage/config/`, and every prose reference. 70 occurrences
across 17 files.

⚠️ **The Komodo Server resource must be renamed in the Komodo UI before this
repo change is pushed.** The sync matches resources by name. A push with a new
name creates a *new* Server resource, and the Periphery public key is not part
of `ServerConfig`, so the new resource would have no key and every stack would
bind to an unreachable server.

### RESOLVED 2026-08-15, and the warning above was incomplete

The rename sat uncommitted for eight days and was attempted twice. Both
attempts produced a *second* Server resource rather than a renamed one, and
the reason is a setting the warning above does not mention.

**`connect_as` in `/etc/komodo/periphery.config.toml`.** Periphery announces
itself to Core under that name. It read `connect_as = "app-prod"`. Renaming
the Server resource in the Komodo UI therefore only ever renamed one half of
the pair, and Periphery immediately re-registered the old name, recreating it.

State found on 2026-08-15, which is what the double rename produced:

```
pve-prod  id=6a6b457b...  address=host.docker.internal:8120   stacks bound: 0
app-prod  id=6a804a36...  address=host.docker.internal:8120   stacks bound: 16
```

The ObjectIds show `pve-prod` was the OLDER of the two by 15 days, so the
orphan was the earlier attempt and a later sync from the repo (which still
said `app-prod` at HEAD) recreated `app-prod` and moved all 16 stacks to it.

Also worth correcting: the warning says the new resource "would have no key".
Not true here. Periphery has neither `passkeys` nor `allowed_ips` set, so it
is **unauthenticated** — its own config says *"If neither these nor passkeys
provided, inbound connections will not be authenticated."* The two resources
were functionally interchangeable. The real breakage risk was the orphaned
binding, not authentication.

The fix, in this order:

```
1. delete the orphan Server resource      (verify 0 stacks bound first)
2. rename the live resource, keeping _id  (stacks bind by _id, not by name)
3. connect_as = "pve-prod" in /etc/komodo/periphery.config.toml
4. systemctl restart periphery
5. only then push the repo
```

Steps 1 and 2 were done directly against Mongo so the `_id` was provably
preserved and all 16 bindings survived. Verified after: one Server named
`pve-prod`, `_id` unchanged at `6a804a3660437f721694ba6e`, 16 stacks bound.

`/etc/komodo/periphery.config.toml` backed up to
`periphery.config.toml.bak-2026-08-15`.

## Periphery was wide open. Hardened 2026-08-15.

Found while doing the rename above. Periphery drives Docker on `pve-prod` as
root, and it was reachable by anything on the LAN with no authentication at
all. Demonstrated rather than assumed — a TCP connection to `10.42.0.11:8120`
opened from `jj-laptop`.

Its own config states the problem: *"If neither these nor passkeys provided,
inbound connections will not be authenticated."* Neither was set.

### What the connection actually looks like

```
Core        172.19.0.3          network komodo_default
Periphery   listening :8120
host.docker.internal -> 172.17.0.1   (docker0, via extra_hosts host-gateway)
established:  172.17.0.1:8120  <-  172.19.0.3
```

Core reaches Periphery only over the Docker bridge. Nothing legitimate ever
arrives from the LAN, which is what makes the fix cheap.

### The change

```toml
bind_ip     = "172.17.0.1"        # was "[::]"
allowed_ips = ["172.19.0.0/16"]   # was []
```

`bind_ip` stops Periphery listening on the LAN at all. `allowed_ips` is a
second, independent layer: it is an application-level check, so a blocked
caller still completes the TCP handshake and is then refused. Both were
verified:

```
jj-laptop -> 10.42.0.11:8120                 CLOSED (was open)
prowlarr  (172.22.0.2)  -> 401 {"error":"requesting ip 172.22.0.2 not allowed"}
komodo-core (172.19.0.3) -> 400 (reached the handler, i.e. allowed)
```

The 400 from Core is a normal API error, which is the point — it proves the
request got past the IP check rather than being rejected at the door.

`/etc/komodo/periphery.config.toml.pre-hardening` holds the previous file.

### ⚠️ The updater would have silently reverted this

`scripts/update-komodo.sh` runs the upstream `setup-periphery.py`, which
**rewrites `periphery.config.toml` with its own defaults**. The next
`komodo-update.timer` run would have reset `bind_ip` to `[::]` and emptied
`allowed_ips`, re-opening the host to the LAN, and nothing would have reported
it.

The script now saves the config, lets the installer write its own, restores
ours, and prints a diff so genuinely new upstream settings stay visible. It
then refuses to restart Periphery at all if either hardening line is missing.
Failing loudly beats starting an unauthenticated root-privileged agent.

### Authentication added the same day, via public keys not passkeys

`bind_ip` and `allowed_ips` are network controls. They restrict *who can
reach* Periphery, not *who it will believe*. Anything landing on
`komodo_default` could still call it unauthenticated.

A shared `passkey` was tried first and **proved enforced** by deliberately
setting a wrong one on Core:

```
WARN CoreLogin{direction="CoreToPeriphery"}:V1PasskeyCoreLoginFlow:
     Authenticating using Passkeys. Set 'core_public_key'
     (PERIPHERY_CORE_PUBLIC_KEY) instead to enhance security.
WARN Core failed to login to connection | Invalid passkey
```

Periphery's own warning, and its config file, say to use keys instead:
*"Deprecated. Legacy v1 compatibility. Users should upgrade to private /
public key authentication."* So passkeys were replaced immediately.

**The final state is mutual public-key authentication.** Each side holds only
the other's PUBLIC key, so compromising either leaks nothing that could
impersonate the other — which a shared passkey cannot claim.

```
/etc/komodo/periphery.config.toml
    core_public_keys = "MCowBQYDK2VuAyEANMg88T9GLcVr7AyFeupn8d51NS7h/6ttpMHsGWVtyh8="

komodo/compose.env  (gitignored; documented in compose.env.example)
    KOMODO_PERIPHERY_PUBLIC_KEYS=MCowBQYDK2VuAyEAXP4UT63e+T1wcrm7JJ8vwS1YgCmXl3+5KxO+1N3kCHM=
```

Both keys are printed at startup and are not secrets:

```
docker logs komodo-core-1 | grep "Public Key"
journalctl -u periphery      | grep "Public Key"
```

The Server resource's `passkey` field was cleared once keys were working.

Verified after: Core startup logs `periphery_public_keys: Some([...])`,
Periphery logs `core_public_keys: Some([...]), passkeys: None`, one
established connection, zero auth errors.

`scripts/update-komodo.sh` now guards all three keys — `bind_ip`,
`allowed_ips` and `core_public_keys` — and separately refuses to start if
`bind_ip` has been reset to `[::]`.

`/etc/komodo/periphery.config.toml.pre-pubkey` holds the passkey-era file.

Also note `allowed_ips` hardcodes `172.19.0.0/16`, the subnet Docker currently
assigns to `komodo_default`. If that network is ever recreated with a different
subnet, Core will be refused and every stack becomes unmanageable. The fix is
one line in `periphery.config.toml` followed by `systemctl restart periphery`.
Pinning the subnet in Komodo's own compose would remove the risk.

**Still outstanding.** The Cloudflare API token is still labelled
`traefik-acme-dns01-app-prod` in the Cloudflare dashboard. The label is
cosmetic and `BOOTSTRAP.md` now says `pve-prod`. Rename it in Cloudflare to
remove the drift.

---

## `pve`: six 1.2 TB SAS drives added as a RAID6 array (2026-08-14)

### What the controller looks like

`pve` has one PERC H710P Mini, firmware 21.3.5-0002, 1024 MB cache. The
battery is healthy: `Battery State: Optimal`, 99% charge, `isSOHGood: Yes`.
Write-back caching is therefore safe on this controller.

`Enable JBOD: No`. The H710P has no passthrough mode, so ZFS on bare disks is
not available without a crossflash or a separate HBA. All six PCIe slots read
`Current Usage: Available`, so an HBA can be added later.

### The backplane is ONE enclosure, not two

```
Number of enclosures on adapter 0 -- 1
Enclosure 0: Device ID 32, Number of Slots 24, type SES, Status Normal
```

The front bays look like two groups, but they are one backplane behind one
expander. **Slot position does not affect which drives can join an array.**

Occupied slots after this change:

| Slots | Drives | Use |
|---|---|---|
| 0, 1 | 2 x Seagate ST1800MM0129, 1.8 TB, 10.5k | VD 0, RAID1, 1.636 TB, the OS mirror |
| 8 to 13 | 6 x Toshiba AL14SEB120NY, 1.2 TB, 10k | VD 1, RAID6, 4.364 TB |

### The drives are DIF formatted and the PERC accepts them anyway

`smartctl` reports this on all six Toshiba drives and on neither Seagate:

```
Formatted with type 2 protection
8 bytes of protection information per logical block
```

The drives carry T10 protection information, so each sector is physically 520
bytes. The PERC reports `PI Eligibility: No` and still marks every drive
`Unconfigured(good), Spun Up`. The controller ignores the protection bytes
rather than refusing the drive. **No `sg_format` reformat was needed.**

Check this first on any future used SAS drive. A controller that refuses DIF
drives needs `sg_format --format --size=512 --fmtpinfo=0` per drive, which
takes 2 to 4 hours each and needs an HBA, because the PERC does not expose
unconfigured drives as `/dev/sg*`.

### One foreign config was cleared

Slot 11 arrived carrying the previous owner's metadata, a single-drive RAID0:

```
There are 1 foreign configuration(s) on controller 0.
Foreign configuration 0: DISK GROUP 0, Virtual Drive 0 (Target Id: 1)
Physical Disk 0: Slot 11, Device Id 11, TOSHIBA ... 87A0A0VLFL0E
```

Cleared with `megacli -CfgForeign -Clear -a0`. All six then read
`Foreign State: None`.

### Why RAID6 and not RAID5

All six drives are one cohort:

```
Manufactured in week 32 of year 2017
Accumulated power on time: 33341 hours   (33342 on slot 11)
Accumulated start-stop cycles: 97 to 98
Elements in grown defect list: 0
```

They were built in the same week and ran the same 33,341 hours in the same
array, agreeing to within 21 minutes. Zero grown defects is good, but 33,341
hours is about 76% of the 44,000-hour rated life of a 10k SAS drive. When one
wears out, the other five are at the same point in their life, and a RAID5
rebuild reads all five survivors.

`pve` also shuts down nightly, so a rebuild that does not finish in one day
resumes across a power cycle and stretches the exposure window into days.

RAID6 costs 1.2 TB against RAID5 and tolerates any two drives failing. The
media library was 300 GB at the time of this change, so 4.364 TB is 16 times
the space actually in use. The capacity loss is theoretical and the risk is
not.

### The array as built

```
megacli -CfgLdAdd -r6[32:8,32:9,32:10,32:11,32:12,32:13] \
        WB RA Direct NoCachedBadBBU -strpsz256 -a0
```

| Setting | Value | Reason |
|---|---|---|
| RAID level | 6 | See above |
| Size | 4.364 TB, `/dev/sdb` | 4 data drives of 1.09 TiB |
| Strip size | 256 KB | Media is large and sequential. VD 0 uses 64 KB. |
| Write policy | WriteBack | The BBU is Optimal, so this is safe |
| Read policy | ReadAhead | Sequential reads dominate |
| Bad BBU | NoCachedBadBBU | Falls back to write-through if the battery fails |
| Disk cache | Disk's Default (off) | The BBU protects controller cache, not disk cache |

Background initialization started automatically at a 30% rate. The array is
usable while it runs. It resumes after a reboot.

### Proxmox storage

```
pvcreate /dev/sdb
vgcreate tank /dev/sdb
lvcreate --type thin-pool -l 100%FREE -n tankdata tank
lvchange -Zn tank/tankdata
pvesm add lvmthin tank --vgname tank --thinpool tankdata --content images,rootdir
```

Storage id `tank`, 4.36 TiB, LVM-thin, chunk size 4.00 MiB.

**Zeroing is disabled (`-Zn`), which is a deliberate change from the Proxmox
default.** With 4 MiB chunks, zeroing writes 4 MiB of zeros before the first
write to every chunk, which roughly doubles write amplification while the
library grows. The pool serves one VM on a single-user host, so the stale-data
exposure that zeroing prevents does not apply here. Re-enable it with
`lvchange -Zy tank/tankdata` if the pool ever serves more than VM 110.

The pool is thin, so any virtual disk carved from it must be attached with
`discard=on` AND the guest must run `fstrim.timer`. Both halves are needed or
the volume grows forever and deleting media never returns pool space. Same
lesson as `vm-110-disk-1` on `local-lvm`.

### Change log: packages installed on `pve`, 2026-08-14

```
apt-get install -y sg3-utils
curl -sLO https://hwraid.le-vert.net/debian/pool-trixie/megacli/megacli_8.07.14-4+Debian.13.trixie_amd64.deb
apt-get install -y ./megacli_8.07.14-4+Debian.13.trixie_amd64.deb
```

`megacli` is the only way to read the PERC's own view of the drives from the
OS. Proxmox ships no MegaRAID tool, and the `megaraid_sas` driver hides the
SES enclosure, so `/sys/class/enclosure` is empty and `lsblk` shows only the
virtual drives. `sg3-utils` provides `sg_format` for the DIF case above, which
was not needed this time.

To remove: `apt purge megacli sg3-utils`.

### Useful commands

```
megacli -AdpAllInfo -a0                    # controller, cache, RAID levels
megacli -AdpBbuCmd -GetBbuStatus -a0       # battery health
megacli -EncInfo -a0                       # enclosures and slot count
megacli -PDList -a0                        # every physical drive and its state
megacli -LDInfo -Lall -a0                  # virtual drives
megacli -CfgForeign -Scan -a0              # previous owner's metadata
megacli -LDBI -ShowProg -Lall -a0          # background init progress
smartctl -x /dev/bus/0 -d megaraid,N       # SMART for physical drive N
```

`N` is the Device Id from `-PDList`, not the slot number. `smartctl --scan`
lists the valid ones.

### Final layout on VM 110 after the migration

| Slot | Volume | Size | Guest | Filesystem |
|---|---|---|---|---|
| `scsi0` | `local-lvm:vm-110-disk-0` | 64 G | `/` | OS, stays on the 1.6 TB mirror |
| `scsi2` | `tank:vm-110-disk-1` | 600 G | `/mnt/safe` | ext4, `-i 262144`, 2,457,600 inodes |
| `scsi3` | `tank:vm-110-disk-2` | 3000 G | `/mnt/data` | ext4, `-T largefile`, 3,072,000 inodes |
| `unused0` | `local-lvm:vm-110-disk-1` | 1 T | — | pre-migration original, fallback |
| `unused1` | `tank:vm-110-disk-0` | 3 T | — | the 201M-inode filesystem, fallback |

`CONFIG_ROOT` stays on the 64 G root disk. SQLite databases belong on local
storage, and the OS mirror is already redundant.

Both fallbacks were kept deliberately. Delete them only after the new
filesystem has run normally for a day:

```
qm disk unlink 110 --idlist unused1        # 258 GB back to tank
qm disk unlink 110 --idlist unused0        # 300 GB back to local-lvm
```

Verification that gated the swap, all three matching the pre-copy baseline
exactly: 1,012 files, 310 hardlinked files, 276,853,830,138 bytes, and each
hardlink pair sharing one inode across `media/` and `torrents/`.

### Trap 1: `qm disk move` silently drops discard passthrough

After `qm disk move 110 scsi1 tank`, the guest reported `fstrim` success while
the thin volume stayed 100% allocated. 746 GB was stranded.

`qm config 110` said `discard=on` and the thin pool said `Discards: passdown`,
so both looked correct. The live QEMU blockdev was the problem:

```
drive-scsi1: {"driver": "zeroinit", "file": {"driver": "raw", "file":
             {"driver": "host_device", "filename": "/dev/tank/vm-110-disk-0"}}}
```

Drive-mirror rebuilt the blockdev, left its `zeroinit` filter in place, and
dropped `"discard": "unmap"`, which the boot-time blockdev had at all three
levels. A freshly hot-plugged disk (`scsi2`) had the correct clean chain, which
is how the difference was isolated.

**A `reboot` inside the guest does not fix it.** The guest OS restarts while the
same QEMU process keeps the same blockdev. Use `qm reboot 110` on `pve`, which
does a shutdown and start and applies pending changes. After the restart the
`zeroinit` filter was gone and one `fstrim` returned 746.5 GB.

Check after any disk move:

```
echo "info block" | qm monitor <vmid> | grep -A4 drive-scsiN   # want no zeroinit
```

### Trap 2: `resize2fs` scales the inode table, and it is very expensive

Growing `/mnt/data` from 1 TB to 3 TB with `resize2fs` took the inode count
from 67 million to **201,326,592**, to hold **1,012 files**. At 256 bytes per
inode that is 51.5 GB of disk reserved for inode tables. Block accounting
confirmed it: 322 GB of blocks in use against 259 GB of real data.

The default `mke2fs` inode ratio is one inode per 16 KB, which suits a general
filesystem and is absurd for media. `resize2fs` keeps that ratio when it grows.

The rebuilt filesystem uses `-T largefile` (one inode per 1 MB):

```
mkfs.ext4 -m 0 -T largefile -E lazy_itable_init=0,lazy_journal_init=0 -L data /dev/sdd
```

3,072,000 inodes instead of 201,326,592, a 786 MB table instead of 51.5 GB, and
still 3,000 times more inodes than the library uses.

`/mnt/safe` holds photos rather than video, so it was built with `-i 262144`
(one inode per 256 KB): 2,457,600 inodes for a 600 GB volume, and 9 GB of
usable space recovered against the default ratio.

### Trap 3: rebooting during `ext4lazyinit` corrupts the new block groups

The `qm reboot` above landed while `ext4lazyinit` was still initialising the
block groups that `resize2fs` had just added:

```
EXT4-fs error (device sdb): ext4_validate_block_bitmap:423: comm ext4lazyinit:
    bg 20480: bad block bitmap checksum
    bg 24575: bad block bitmap checksum
Filesystem state: clean with errors      FS Error count: 2
```

Both groups were `[INODE_UNINIT, ITABLE_ZEROED]`, so no file data was affected,
and `Errors behavior: Continue` kept the filesystem read-write. It was still a
corrupt filesystem.

After an online grow, either let lazy init finish before rebooting, or pass
`-E lazy_itable_init=0` at `mkfs` time so there is nothing to initialise later.
The rebuild does the latter.

### 2026-08-15 14:04 — the single-PSU risk finally cost an outage

The host died mid-afternoon on a Saturday, which is not the nightly shutdown.
It was an abrupt power loss, established from the journal rather than guessed:

```
boot -1   Sat 12:05:42 -> 14:00:27      last log line, then nothing
SEL       14:04:05  Power Supply AC lost
boot  0   14:11:21
```

No `Stopping`, no `Reached target Shutdown`, no `Powering off`. The journal
simply stops. That is a cut, not a shutdown. The AX10 router in the same room
stayed up throughout, so the room had mains — a small router on a switching
adapter rides through a dip that a PowerEdge on **one** PSU does not.

**Nothing was lost.** The BBU did its job:

```
BBU        Optimal, 100%, isSOHGood: Yes
VD0 RAID1  Optimal, Bad Blocks: No
VD1 RAID6  Optimal, Bad Blocks: No
/mnt/data  Filesystem state: clean
/mnt/safe  Filesystem state: clean
```

Device letters swapped across the reboot (`/mnt/data` moved from `sdd` to
`sdc`, `/mnt/safe` to `sdb`) and `fstab` handled it silently because it mounts
by UUID. Worth remembering the next time a disk is added or removed.

#### A red herring worth recording

The SEL also showed two drive bays flapping all afternoon:

```
13:11 #0xad Deasserted / Asserted   13:24 #0xab ...   13:29 both ...
13:50 #0xab ...                     14:01 #0xab ...   (7 times in 50 min)
```

That looks alarming on a RAID6 array which tolerates exactly two failures. It
is **not** real. MegaRAID's own event log has zero `Removed: PD` events, every
drive reads `Online, Spun Up`, and `Media Error Count` is 0 across all eight.
The repeated `Inserted: PD` lines are normal per-boot logging — they appear
129 times against 134 firmware initialisations.

So the flapping is iDRAC's backplane presence sensor, not the drives. This
machine has form: both CPU temperature sensors died on 5 August and needed a
full AC drain to recover. Check MegaRAID before believing the SEL about disks.

(The `Unexpected sense ... Sense: 5/24/00` entries on slots 0 and 1 are an
INQUIRY with a field the Seagates reject. Harmless, and the origin of their
`Other Error Count: 2`.)

### Still outstanding

**PSU 2 still has no C13 cable, and it has now caused a real outage.**
`Power Supply AC lost` has asserted on most days since 27 June 2026, and
`PS Redundancy` still reads `No Reading`. The machine now spins eight drives
off a single supply. One cable is the fix and it is the cheapest reliability
improvement available in this build.

**Superseded 2026-09-10:** the cable is in, and PSU 2 has had mains since about
15 or 16 August. It still does not give redundancy, because its power-good
signal reads failed. See the last section of this file.

**The Nokia-to-AX10 roof cable is the network bottleneck, and it is not
fixable.** Diagnosed 2026-08-14 in this order, recorded because the first two
conclusions were wrong:

1. `ethtool eno1` on jjserver showed 100 Mb/s with the link partner advertising
   only up to `100baseT/Full`. Six CRC errors in 177 million packets, so the
   link was electrically clean, which is the signature of a cable with only two
   working pairs: 100BASE-TX uses two pairs and runs perfectly, 1000BASE-T needs
   four, fails to train, and the PHY downshifts and stops advertising gigabit.
2. The Nokia G-240W-J was suspected. **Wrong.** Two different ports gave the
   same result, and the datasheet gives it 4 x 10/100/1000 Base-T ports.
3. Replacing jjserver's patch cable fixed *that* link: 100 Mb/s to
   **1000 Mb/s**, partner now advertising `1000baseT/Full`. Permanent win, and
   it is the link the restic sync to jjserver will use.
4. Throughput stayed at 11 MB/s. `tailscaled` at 75% CPU on jjserver's Intel
   i5-2500 was suspected. **Wrong.** A clean A/B with the transfer stopped gave
   11.4 MB/s direct over the LAN versus 11.0 MB/s over the tailnet. Tailscale
   costs 4%.
5. 11.4 MB/s is 91 Mbit, which is 100BASE-TX line rate. Both measurable ends
   are gigabit (`jjserver eno1` and `pve nic0`). The only unmeasured hop is the
   Nokia to the AX10 WAN port, and the Archer AX10 has a gigabit WAN port.

The cable is a single self-installed run through the roof from the main house
to the bedroom. No wall plates and no patch leads, so there is no cheap segment
to swap. If it is over the 100 m 1000BASE-T limit, no re-termination helps.

**Consequence beyond the homelab:** every device on `10.42.0.0/24` reaches the
internet through that cable, so the whole bedroom network is capped near
94 Mbit regardless of the fibre plan. The main house, wired straight into the
Nokia, is not.

Lesson for the next time throughput looks wrong: measure each hop, and do not
trust a CPU figure that is a symptom of pushing traffic rather than a cause.

**RESOLVED 2026-12-08: the roof cable was replaced.** The old run was CAT5e
with a fault (it never trained gigabit). The new run is 60 m CAT6. The Nokia
reports 1000 Mb/s full duplex on that port. `scripts/roof-cable-test.sh`
measured both cables (reports in `docs/network/roof-cable-old.txt` and
`docs/network/roof-cable-new.txt`):

| Test | Old cable | New cable |
|---|---|---|
| jjserver -> pve-prod, 300 MB SSH stream | 91.7 Mbit/s | 719.5 Mbit/s |
| pve-prod -> jjserver, 300 MB SSH stream | 92.0 Mbit/s | 741.9 Mbit/s |
| Internet download, pve-prod | 88 to 89 Mbit/s | 90 to 92 Mbit/s |
| Internet download, jjserver (no roof cable) | 92 to 93 Mbit/s | 92 to 93 Mbit/s |

The internet line itself gives about 93 Mbit/s down and 48 Mbit/s up, so the
new cable changes LAN speed between the house and the bedroom, not internet
speed. One SSH stream from a VM probably limits the 720 to 740 Mbit/s figure.
iperf3 was not used, because a published Docker port on jjserver bypasses ufw.

**REVERTED before 2026-12-19: back on the original cable.** JJ took the new
run out and reconnected the old CAT5e cable. On 2026-12-19, 100 MB SSH streams
between pve-prod and jjserver measured 86 Mbit/s (to jjserver) and 87 Mbit/s
(from jjserver): the 100 Mbit/s limit of the old cable again. Internet speed
does not change, because the ISP line (about 93/48 Mbit/s) is slower than
both cables. The cost is LAN traffic across the roof only, for example restic
backups from pve-prod to jjserver.

---

## `pve`: PSU 2 has mains, but reports a power-good failure (2026-09-10)

Found while measuring the power draw. This supersedes both "PSU 2 has no cable"
notes above. PSU 2 has had mains power since about 15 or 16 August, but its
output does not report good. The machine therefore still depends on PSU 1 alone.

### Power draw

| When | Draw | Load | Source |
|---|---|---|---|
| 2026-08-05 | 158 W | `pve` load 1.58 | iDRAC, see the fan section above |
| 2026-09-10 14:22 SAST | 364 to 367 W | 720p encode job on `pve-prod`, `pve` load 21 | iDRAC `Pwr Consumption` and DCMI |
| 2026-09-10, about 14:30 SAST | 168 W | not recorded | iDRAC `Pwr Consumption` |
| Highest ever recorded | 431 W, 2026-08-25 17:42 SAST | not recorded | `ipmitool delloem powermonitor` |

At the 14:22 reading, RAPL gave 92 W for CPU package 0 and 95 W for package 1,
measured over 5 seconds. The two E5-2670 CPUs used 187 W, about half of the
total, at about 80 percent of their 115 W rating. The rest is memory, drives,
fans, the board and PSU losses. Those parts were not measured one by one.

`ipmitool delloem powermonitor` also reports 58.8 kWh of cumulative energy
since 2022-07-25. That is much too low for a host that runs about 13 hours a
day, so do not use that counter to estimate cost.

### PSU state, read on 2026-09-10

```
PS1, PS2 FRU       PWR SPLY,1100W,RDNT,LTON   part 0NTCWPA00   (identical)
Voltage 1 / 2      226 V / 226 V
Current 1 / 2      1.6 A / 0.2 A     (at 364 W)
Status 62h (PS1)   Presence detected
Status 63h (PS2)   Presence detected
PS1 PG Fail 2Dh    State Deasserted  (good)
PS2 PG Fail 2Ch    State Asserted    (failed)
PS Redundancy 74h  No Reading, Event Status Unavailable
```

The two supplies are the same model and rating, so a rating mismatch does not
explain the fault.

### What the System Event Log shows

| Period | Events |
|---|---|
| 27 June to 15 August 2026 | `Power Supply AC lost` on PS2, on most boots. The last one is 14:04:05 on 15 August, the outage recorded above. |
| 15 August, 14:38:52 | One `Config Error` on PS2 (sensor 63h). The event data is `06ffff`, so the BMC gives no reason. |
| 16 August 17:15:07 to 10 September | 63 `PS2 PG Fail` events. The sensor often asserts and deasserts in pairs 5 seconds apart. The last event is an assertion at 11:05:50 on 10 September. |

No `AC lost` event has been logged since 15 August.

### What this means

These points are inferred from the readings above, not observed directly.

- PSU 2 got its C13 cable between 14:04 on 15 August and 17:15 on 16 August.
  The `AC lost` events stop and the `PG Fail` events start inside that window.
  This file did not record the change.
- The input side of PSU 2 works. The BMC reads 226 V on it, and its status
  sensor shows no `AC lost`.
- The output side does not report good. `PG Fail` is the supply's own
  power-good signal. It has read failed for most of the time since 16 August,
  and it reads failed now.
- So the single-PSU risk from the 15 August outage is still open, although the
  cable is in.

I do not know if PSU 2 is faulty or asleep. Dell's Hot Spare feature puts the
second supply to sleep at low load, and 0.2 A (about 45 VA) fits a supply in
standby. But a working hot-spare pair should report `PS Redundancy` as
`Fully Redundant`, not `No Reading`.

### Next checks

1. Open Power > Power Supplies in the iDRAC web UI. Read the status of each
   supply and the Hot Spare setting.
2. If PSU 2 shows failed, swap PSU 1 and PSU 2 between bays during the nightly
   shutdown.
3. If the fault follows the supply, replace the supply. If the fault stays in
   bay 2, suspect the bay or the cable.
4. After any change, run `ipmitool sdr elist | grep -E "PG Fail|Redundancy"`.
   The target is both `PG Fail` sensors `Deasserted` and `PS Redundancy` at
   `Fully Redundant`.

### Trap: verbose `sdr` output lists enabled states, not current states

`ipmitool -v sdr entity 10.2` prints `Failure detected`, `Predictive failure`,
`Power Supply AC lost` and `Config Error` under PSU 2's status sensor. Most of
those lines are the lists of states the sensor CAN assert. A grep for `[` in
that output mixes them with the current state. The current state is the
`Sensor Reading` and the plain `ipmitool sdr elist` line, which show only
`Presence detected`. Do not read the verbose list as a live fault.

### Commands

```
ipmitool sdr type "Power Supply"                    # presence, status, redundancy
ipmitool sdr elist | grep -E "PG Fail|Current|Voltage|Pwr"
ipmitool sensor get "Pwr Consumption"               # whole-server watts now
ipmitool dcmi power reading                         # the same, through DCMI
ipmitool delloem powermonitor                       # peak watts, energy counter
ipmitool fru | grep -A8 "PS[12]"                    # PSU model and rating
ipmitool sel elist | grep -iE "power supply|PG Fail"
```

---

## 2026-10-04 11:03 — host frozen by an uncorrectable memory error

### Symptom

The whole R720xd went silent at about 11:03 SAST, under backup load (restic
chunking 247 GiB for the jjserver leg). `pve`, `pve-prod` and both LXCs
stopped answering ARP on the LAN. Power, fans and drive LEDs stayed on. The
iDRAC LED was blue. Every reboot afterwards seemed to hang, because POST
stopped at **"Strike the F1 key to continue"** and waited. After F1, the
Lifecycle Controller spent several minutes on "Collecting System Inventory"
before GRUB.

### Cause, from the SEL (read locally with `ipmitool sel elist` on `pve`)

```
353 | 11:03:13 AM | Unknown MSR Info Log |  | Asserted
354 | 11:03:13 AM | Unknown MSR Info Log |  | Asserted
355 | 11:03:13 AM | Memory ECC Uncorr Err | Uncorrectable ECC ( DIMMA1) | Asserted
356 | 11:03:14 AM | Unknown MSR Info Log |  | Asserted
... six more MSR Info Log entries to 11:03:15
```

An uncorrectable ECC error is a fatal machine check. The firmware halts the
machine instead of letting corrupt data through, which is why nothing reached
the journal (it ends at 10:53:51, the 5-minute journald sync loses the last
minutes) and pstore is empty. No thermal trip and no power event at 11:03.
It was the first memory event in the SEL. EDAC counters were 0 after reboot.

### A 32 GB module has been mapped out

```
kernel Memory line   2026-10-01: 122323296K/134153004K   (128 GB)
                     2026-10-04 12:11: 91391180K/100598572K   (96 GB)
dmidecode now: DIMM_A1, DIMM_B1, DIMM_B3 = 32 GB each. Every other slot
               "No Module Installed".
```

The BIOS disabled one module at POST, which is also why POST stopped at the
F1 prompt. The SEL names **A1**, yet A1 is still in the map, so the disabled
module is a different slot (by symmetry with B3, probably A3). **Which
physical module is faulty is not yet known.** Check the Lifecycle Log (F10 at
boot, or racadm once iDRAC has a network) and the BIOS Memory Settings page.

### Boot loop, and the module that was removed (14:00 to 14:43)

After the first recovery, every boot alternated between 96 GB and 128 GB. When
the flaky module trained, the Lifecycle Controller saw "new" memory, ran power
characterisation, and rebooted. When it failed, POST stopped at "Memory
initialization warning detected" and F1. An intermittent module.

Physical layout found with the lid off: **A1, B1, B2, B3** (one module on
CPU 1, three on CPU 2, as received from the previous owner). The 96 GB boots
had A1, B1, B3 active, so **B2 was the module that dropped out**. It was
removed and labelled "faulty, removed 2026-10-04".

The remaining three were rearranged for one module per channel on the first
(white) slots, and to separate module faults from slot faults:

| Slot | Module | History |
|---|---|---|
| A1 | ex-B3 | no errors |
| A2 | ex-A1 | **the module the 11:03 UE named.** Taped "suspect" |
| B1 | ex-B1 | no errors |

If a UE recurs and names **A2**, the module is bad. If it names **A1** again,
the slot or CPU 1's memory channel is. Booted clean at 14:41 with 96 GB, EDAC
counters 0, no new memory events.

The Dell Lifecycle Controller "Hardware Diagnostics" (ePSA) failed: its
package is missing and installing it needs a networked firmware update.
memtest86+ 7.20 is already installed, and GRUB already has "Memory test
(memtest86+x64.efi)" entries.

### Still to do

1. ~~Run memtest86+ for one full pass.~~ Done, clean (see Follow-up).
2. ~~Identify and replace the faulty module.~~ Not needed for now. The module
   is back in after a clean memtest (see Follow-up).
3. ~~Save, then clear, the SEL.~~ Done 2026-10-05.
4. ~~Give iDRAC a network address.~~ Done, `10.42.0.161` from DHCP. Since
   2026-12-19 it is static at `10.42.0.14`, set on the iDRAC itself
   (`ipmitool lan set 1 ipsrc static`, `ipaddr 10.42.0.14`), in the
   infrastructure range of the address plan.

### Follow-up, 2026-10-05 to 2026-10-07

- **A second uncorrectable error is in the SEL**, at 14:51:43 on 4 October,
  naming **DIMMB1**. A PCIe fatal error on bus 01 came 3 seconds before it.
  It happened about 30 seconds after the lid closed, so probably on the first
  power-on after the modules were moved. No memory events since.
- **SEL saved and cleared** at 08:11 on 5 October. The dump is
  `docs/sel/pve-sel-2026-10-05.txt`.
- **memtest86+ ran for about a day with no errors.**
- **B2's module is back in, in slot A3.** Layout now: A1, A2, A3, B1, 32 GB
  each, 128 GB. The memtest result did not support keeping it out. If POST
  starts to alternate between 96 GB and 128 GB again, this module is the first
  suspect, because a module that fails training never reaches memtest.
- **iDRAC is on the LAN** at `10.42.0.161` (`CN=idrac-HJDGGZ1`; static `10.42.0.14` since 2026-12-19). The web UI
  returned 404 on `/start.html` on 7 October. SSH and HTTPS ports are open.

### Trap: `grub-reboot` repeats forever on this host

After the memtest run, every boot went back into memtest. `grub-reboot` had
set `next_entry`, and GRUB clears that entry at boot only if it can write
`/boot/grub/grubenv`. GRUB does not write to LVM, and `/boot/grub` is on
`/dev/mapper/pve-root`. So the one-time entry never cleared.

Fixed on 7 October with `grub-editenv - unset next_entry` (backup in
`/root/grubenv.bak-2026-10-07`). For a future memtest run, pick the entry by
hand in the GRUB menu. Do not use `grub-reboot` here.

## pve-prod: admin zone closed to the LAN (2026-11-03)

### Finding

Traefik, Komodo Core (9120) and a hand-started Postgres (5432) published on
every interface. From `pve` over the LAN, without Tailscale, every
`*.admin.jjventer.co.za` name answered with its login page (Host header sent to
`10.42.0.11`), and `http://10.42.0.11:9120` served the Komodo UI. The app
logins held: the qBittorrent API answered `Forbidden` and the Sonarr API `401`.

### Changes

- Traefik publishes 80/443 per address: `100.91.183.47` (tailnet) goes to the
  admin entrypoints, `10.42.0.11` (LAN) goes to `homeweb`/`homesecure`, which
  only the Jellyfin and Seerr `home` routers join. The admin entrypoint also
  carries the `admin-only` ipAllowList. See `stacks/platform/traefik/compose.yaml`.
- Komodo Core publishes 9120 on `100.91.183.47` (break-glass) and `172.17.0.1`
  (Traefik and the webhook tunnel) only. See `komodo/compose.yaml`.
- `/etc/sysctl.d/90-nonlocal-bind.conf`, so the tailnet binds survive boot
  when Docker starts before tailscaled:

  ```
  # Lets Docker publish ports on the tailnet address (100.91.183.47) before
  # tailscaled has assigned it at boot. Traefik and Komodo Core bind it.
  # Source of truth: ~/server/docs/HARDWARE.md, 2026-11-03.
  net.ipv4.ip_nonlocal_bind = 1
  ```

### ezstream dev database stopped

`postgres` (compose project `db_main`, started by hand from
`/home/jj/dev/ezstream/db_main`) published 5432 to the LAN. It is not in this
repo or Komodo. Stopped and set to `restart=no` with
`docker update --restart=no postgres`. Files untouched. ezstream is a dev
project and belongs on its own dev network, not on pve-prod's LAN or tailnet
address. To run it again before that exists, bind it to `127.0.0.1:5432`.

## pve: read-only API token for Homarr (2026-11-23)

Homarr's Proxmox integration needs an API token. Created on `pve`:

```
pveum user add homarr@pve --comment "Homarr dashboard, read-only (2026-11-23)"
pveum acl modify / --users homarr@pve --roles PVEAuditor
pveum user token add homarr@pve homarr --privsep 0 --comment "Homarr"
```

`PVEAuditor` grants only `*.Audit` privileges (read). The token secret was
pasted into Homarr's UI and is stored only there and in Proxmox. To revoke:
`pveum user token remove homarr@pve homarr` (or `pveum user delete homarr@pve`).

The same pass created two more credentials on pve-prod for Homarr: a Jellyfin
API key named `Homarr` (Dashboard > API Keys) and an ntfy token labelled
`homarr` for the read-only user `phone`.

## pve: slot 12 of the RAID6 array set offline (2026-12-19)

The Toshiba AL14SEB120NY in PERC slot 12 (enclosure 32, VD 1 `tank`, serial
ends `A0XBFL0E`) was failing. In the morning it had 1865 media errors and 19
predictive failures. By 13:00 UTC it had 3138 and 33. The controller still
reported it Online and the array Optimal, so it kept retrying slow reads on it.

The effect was on everything that used `tank`. IO pressure on pve-prod
(`/proc/pressure/io`, `full`) was about 70%. Services stalled for 3 to 23 s at
random. Gatus reported admin-zone checks failing with DNS timeouts. The network
was not the cause.

Set offline at 13:07 UTC:

```sh
megacli -PDOffline -PhysDrv [32:12] -a0
```

One minute later, IO pressure `full avg10` was 0.13% and Komodo answered in
45 to 73 ms. The array state is now "Partially Degraded". RAID6 survives one
more drive failure, and the other five drives (slots 8 to 11 and 13) showed 0
media errors and 0 predictive failures at that time.

**Open: replace the drive.** No hot spare exists, and a new drive will take a
month or two to find. Until then, a second drive failure leaves `tank` with no
redundancy. Check the other drives now and then:

```sh
megacli -PDList -aALL -NoLog | grep -E "^Slot Number|^Media Error|^Predictive|^Firmware state"
megacli -LDInfo -L1 -a0 -NoLog | grep "^State"   # Partially Degraded is expected
```

Replacement: a 1.2 TB SAS drive, 10k rpm or faster, in slot 12. The PERC
should start the rebuild by itself. If it does not, run
`megacli -PDRbld -Start -PhysDrv [32:12] -a0`.
