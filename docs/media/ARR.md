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

## Open items, in order

### 1. Get a private tracker (biggest single improvement)

Most custom Recyclarr rules exist because every source is public. See
`INDEXERS.md`. Once a private tracker carries most grabs, go back to the
plain TRaSH templates: drop the lowered Bluray minimums, the x265 -2000 /
`min_format_score -2000` pair, and the custom quality lists.

### 2. Pin versions of the stateful apps — DONE 2026-11-30

None of the three publishes major or minor tags, so each is pinned to the
exact build `:latest` resolved to (same digest, no image change): Silo
`build-3163`, Tdarr `3.10.00`, Jellyfin `12.4ubu2604-ls61` (pushed once
playback was idle). Komodo still flags newer images; upgrade by commit.


Every arr app, Jellyfin, Silo and Tdarr run `:latest`, and Komodo
`auto_update` deploys new digests unattended. That is how Jellyfin jumped
from 10.11 to 12.0 on 2026-09-08 (see `TRANSCODING.md`). Patch updates are
fine to automate; major versions are not. Pin a major or minor tag for
Jellyfin, Silo (pre-1.0, breaking changes expected) and Tdarr, and upgrade
those by a commit.

### 3. Make 1080p the default for movies — Silo done, Seerr open

Seerr's Radarr server uses "Movies - 4K when available" (profile 7) as its
default, which is why every movie is on 4K. Change it in Seerr > Settings >
Services > Radarr to "Movies - 1080p", and add the same Radarr again as a
4K server with profile 7 so "Request in 4K" exists. Existing movies keep
their profile; changing them would not delete any 4K file.


All 14 movies in Radarr sit on "Movies - 4K when available", and
"Movies - 1080p" holds none. Series already default to 1080p with 4K opt-in.
Every 4K or HEVC file needs a Tdarr companion for browsers, so the 4K
default is what feeds the custom transcoding chain. Silo's request routing
already sends the HD tier to "Movies - 1080p". Check Seerr's default Radarr
server profile matches, and choose 4K per title.

### 4. Replace the Italian release profile with a player setting

Sonarr release profile 1 ("Block Italian dual-audio releases") lives only in
Sonarr's database. Its reason is that clients played the Italian track when
it came first. The intended fix is the per-user preferred audio language:

- Jellyfin: every user `AudioLanguagePreference = eng`,
  `PlayDefaultAudioTrack = false`. **Not done yet**: needs a valid Jellyfin
  API key (the one in `scripts/jellyfin-bench.local.env` answers 401).
- Silo: per profile and library, `PATCH /api/v2/library-playback-prefs/{id}`
  with `audio_language` (`en`, or `x-silo-original`). Do this when the
  household moves to Silo.

Then delete the release profile.

### 5. Delete the unused Sonarr profile — DONE 2026-11-30

"Series - 1080p, any language" (id 8) deleted.

### 6. Decide Jellyfin or Silo, then remove what the loser needs

Much of the custom code exists only for Jellyfin:

| Custom piece | Exists for | Goes when |
|---|---|---|
| Tdarr flow + `build_flow.py` + `make-720p-companions.py` | Browsers cannot play HEVC/HDR in Jellyfin web | A GPU is fitted (live transcode becomes cheap), or 4K stops being the default (item 3) |
| `companion-cleanup.sh` (Sonarr/Radarr Custom Script) | Deleting companions the arr apps do not track | Companions go |
| `companion-subs.py` (Bazarr post-processing) | Subtitles on the companion version | Companions go |
| `tdarr-error-watch` sidecar | Tdarr has no error hook | Companions go |
| Jellyfin UI revamp (JavaScript Injector + `ui/`) and `plugins/jellyfin-rating-distribution` | Cosmetics | Jellyfin goes, or accept that each Jellyfin upgrade may break them |
| `artwork/leaving-soon.py` | Maintainerr collection poster | Maintainerr goes |

Blockers before Silo can replace Jellyfin:

- **Deleting.** Silo cannot delete media (read-only library mount, no
  delete-title API). Maintainerr's two "Leaving soon" rules read Jellyfin
  watch data only. Without Jellyfin, nothing deletes watched media.
- **Requests.** Silo covers Seerr's features (per-season requests, 4K tier,
  approvals, limits, issues). Seerr can go once the household uses Silo.

### 7. qBittorrent restart sidecar — KEEP

`qbittorrent-watch` restarts qBittorrent when it loses its peers after
gluetun reconnects. Binding qBittorrent to `tun0` was the suggested config
fix, but it was already set (checked 2026-11-30) when the 2026-11-27
failure happened. The sidecar covers a real gap; it is small and uses the
standard library only.

### 8. Renovate for pinned tags

Pins only stay safe if someone bumps them. Renovate (a free GitHub app,
configured by one `renovate.json` in the repo) opens a pull request for
each new image tag in the compose files. Merging it deploys through the
gitops procedure. This replaces Komodo auto-update for the pinned stacks
and keeps every version in git.

### 9. Grow the VM root disk

`/` (CONFIG_ROOT, the 64 GB VM disk) is 78% full with 14 GB free on
2026-11-30. Jellyfin metadata and trickplay (made for the companions too),
Silo's bundled PostgreSQL, and container images all grow there. Growing the
disk in Proxmox and then the filesystem costs nothing and avoids the
2026-08-31 near miss (see tdarr/compose.yaml).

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

### 12. Give the Silo trial an end date

Running two media servers doubles library scans, metadata and requests.
Pick a date, decide (see item 6), and remove the loser's stack and custom
pieces in one go.

## Standard and fine as is

- **Recyclarr** with the TRaSH templates: the right tool. Keep it.
- **Decluttarr**: standard. Its `message_patterns` list is deliberate (see
  the comments in its config, including the 2026-09-22 removal).
- **Bazarr**: standard providers and settings. Its only custom part is the
  companion subtitle hook.
- **Prowlarr -> Sonarr/Radarr sync**, **gluetun + AirVPN forwarded port**:
  standard.
- **Backups**: restic to jjserver and B2, nightly, succeeding. If Silo stays,
  add a `pg_dump` of its bundled PostgreSQL (see the note in its compose
  file).
