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

### 2. Pin major versions of the stateful apps

Every arr app, Jellyfin, Silo and Tdarr run `:latest`, and Komodo
`auto_update` deploys new digests unattended. That is how Jellyfin jumped
from 10.11 to 12.0 on 2026-09-08 (see `TRANSCODING.md`). Patch updates are
fine to automate; major versions are not. Pin a major or minor tag for
Jellyfin, Silo (pre-1.0, breaking changes expected) and Tdarr, and upgrade
those by a commit.

### 3. Make 1080p the default for movies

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

### 5. Delete the unused Sonarr profile

"Series - 1080p, any language" (id 8) has no series since the language fix.
Delete it in Sonarr > Settings > Profiles.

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

### 7. qBittorrent restart sidecar

`qbittorrent-watch` restarts qBittorrent when it loses its peers after
gluetun reconnects (2026-11-27). The configuration answer is to bind
qBittorrent to the tunnel interface (Options > Advanced > Network interface
= `tun0`), so it rebinds after a reconnect. Try that; if it holds for a few
weeks, remove the sidecar.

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
