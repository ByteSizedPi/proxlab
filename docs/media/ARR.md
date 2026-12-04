# The arr stack: standard vs custom

A review of the media stack against one rule: **change settings and let tools
integrate the way they are meant to, instead of writing scripts around them.**
Custom code breaks on upgrades and is hard to rebuild on a new machine.

Written 2026-11-30. Update the status column as items are done.

## Fixed on 2026-11-30

| Item | Change |
|---|---|
| Sonarr language rule | `Language: Not English` replaced by the TRaSH default `Language: Not Original`, the rule Radarr already uses. Non-English shows with dual-audio releases download again (Fool Night: 0 -> 35 of 107 releases accepted). See `recyclarr.yml`. |
| Config-only commits did not deploy | `config_files` on 11 stacks in `komodo/resources/stacks.toml`. The gitops procedure now restarts only the service whose file changed. No more "touch compose" commits. |
| Public indexers | 6 dead or useless indexers disabled, minimum seeders 1 -> 3. See `INDEXERS.md`. |
| ezstream | Its Sonarr/Radarr webhooks, the exited `postgres` container (`db_main`), its two volumes and network removed. Its source in `~/dev/ezstream` on pve-prod was left alone. |
| Docker leftovers | Three empty anonymous volumes from 2026-09-10 removed. |
| Silo | Requests to Radarr/Sonarr and autoscan webhooks. See `stacks/media/silo/compose.yaml`. |
| Allowed Hosts | Sonarr and Radarr accept only `<app>.admin.jjventer.co.za`, `<app>`, `localhost`, `127.0.0.1` (Settings > General). Takes effect only after a restart. A wrong Host header now gets 400; Prowlarr, Silo, Recyclarr, Seerr, Bazarr, Maintainerr, Homepage and Gatus were checked after the restart. A new app must reach them by one of these names. |

## Open items, in order

### 1. Get a private tracker (biggest single improvement)

Most custom Recyclarr rules exist because every source is public. See
`INDEXERS.md`. Once a private tracker carries most grabs, go back to the
plain TRaSH templates: drop the lowered Bluray minimums, the x265 -2000 /
`min_format_score -2000` pair, and the custom quality lists.

### 2. Versions: stay on `:latest` with Komodo auto-update — DECIDED 2026-11-30

Pinning was tried and reverted the same day (a2f14ef). These apps ship
important fixes often, and Komodo `auto_update` keeps them current without
a commit per release. Accepted cost: a major version can still arrive
unattended, as Jellyfin 12.0 did on 2026-09-08. Read the release notes when
Komodo reports a big jump.

### 3. Movies: 4K with a 720p companion — DECIDED 2026-11-30

The design stays: movies download as "Movies - 4K when available" (falls
back to 1080p, upgrades to 4K), and Tdarr writes a 720p H.264 companion that
any device plays (see `TRANSCODING.md`). Series default to 1080p with 4K
chosen per show. Seerr and Silo both send movie requests to the 4K profile.

### 4. Italian release profile — KEEP

Checked 2026-11-30: every Jellyfin user (admin, family-test, jj) already had
`AudioLanguagePreference = eng` and `PlayDefaultAudioTrack = false` before
the Italian dual-audio problem. A player preference cannot help a client
that ignores it and plays the first track, so Sonarr release profile 1
("Block Italian dual-audio releases") stays.

Jellyfin 12 API note: it answers 401 to the old `X-Emby-Token` header. Send
`Authorization: MediaBrowser Token="<key>"` instead.

### 5. Delete the unused Sonarr profile — DONE 2026-11-30

"Series - 1080p, any language" (id 8) deleted.

### 6. Jellyfin and Silo both stay — DECIDED 2026-11-30

The Samsung TV (Tizen) only has a Jellyfin app, so Jellyfin stays for the
household. Silo stays on trial and is retired if it does not win JJ over.
Jellyfin-specific custom pieces (companion scripts, Tdarr flow, UI
injection) therefore stay too. Maintainerr keeps reading Jellyfin watch
data, so deleting still works.

Silo's database backup: Silo dumps it itself daily at 12:00 (keeps 7) into
appdata, which restic includes; its live `postgres/` folder is excluded
(`backup/restic-backup.sh`, 2026-11-30).

### 7. qBittorrent restart sidecar — KEEP

`qbittorrent-watch` restarts qBittorrent when it loses its peers after
gluetun reconnects. Binding qBittorrent to `tun0` was the suggested config
fix, but it was already set (checked 2026-11-30) when the 2026-11-27
failure happened. The sidecar covers a real gap; it is small and uses the
standard library only.

### 8. Renovate — NOT DOING

Decided 2026-11-30: Komodo auto-update stays the update mechanism (item 2).

### 9. Grow the VM root disk — DONE 2026-11-30

`scsi0` resized 64 -> 128 GiB in Proxmox, then `growpart /dev/sdc 1` and
`resize2fs /dev/sdc1` online, no reboot. `/` went from 83% used (11 GB free)
to 42% (71 GB free).

### 10. One dashboard, one metrics tool

Homepage and Homarr are both dashboards; Netdata and Beszel both collect
host and container metrics, with Gatus for uptime. Each needs its own
socket proxy, credentials and upgrades. Keep one of each (Homepage + Beszel
+ Gatus is the lightest set), and remove the rest.

### 11. Narrow the Silo API key

`scripts/silo.local.env` holds an unscoped account key used for this setup.
Silo supports scoped keys (`GET /api/v2/api-keys/scopes`). Replace it with
one limited to the admin request and autoscan scopes, or delete it until
it is needed.

### 12. Silo trial

No end date (decided 2026-11-30). Retire it by removing the stack, its
Radarr/Sonarr "Silo" webhooks, and `${CONFIG_ROOT}/silo` plus
`${DATA_ROOT}/silo`.

## Maintainerr "Leaving soon" rules

The rules live in Maintainerr's database, not in this repo. Back it up
before changing them (`maintainerr.sqlite.bak-<date>` next to the live file).

**Shows** (rule group 2). All must be true:

1. Someone has watched at least one episode (Jellyfin).
2. Everyone who watched an episode is in "users that watched every
   episode".
3. Watched episodes = episodes in Jellyfin. Added 2026-12-04: "every
   episode" in check 2 only counts episodes *someone* has watched, so on its
   own it also matches a show that was left half-watched.
4. Sonarr: 0 missing episodes in the show. Added 2026-12-04, so a show
   waiting for monitored episodes that are not downloaded yet stays.
5. Favorited by nobody.
6. No episode watched in the last 3 days.

Deleted through Sonarr 14 days after it enters the collection.

**Limit:** Maintainerr only sees what is on disk and monitored. A show
whose later seasons are not monitored in Sonarr looks finished once the
downloaded season is watched. On 2026-12-04 that put Solar Opposites (1
season, 10 episodes) and Peep Show (1 series, 6 episodes) in Leaving soon.
Both were excluded in Maintainerr (Exclusions, rule group 2). To keep a
show like that: favorite it in Jellyfin, exclude it in Maintainerr, or
monitor its next season in Sonarr.

## Standard and fine as is

- **Recyclarr** with the TRaSH templates: the right tool. Keep it.
- **Decluttarr**: standard. Its `message_patterns` list is deliberate (see
  the comments in its config, including the 2026-09-22 removal).
- **Bazarr**: standard providers and settings. Its only custom part is the
  companion subtitle hook.
- **Prowlarr -> Sonarr/Radarr sync**, **gluetun + AirVPN forwarded port**:
  standard.
- **Backups**: restic to jjserver and B2, nightly, succeeding. Silo's
  database is covered by its own daily dump (see item 6).
