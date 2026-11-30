# Indexers

Where releases come from, why most of the custom rules in Recyclarr exist,
and the plan for getting better sources without paying yet.

Written 2026-11-30.

## The problem: every source is public

Prowlarr has 25 indexers, all public torrent sites. Public sites carry fakes,
re-encodes, mislabelled audio and dead torrents. Most of the extra rules on
top of the TRaSH guide profiles exist to filter that out: the LQ formats,
the lowered Bluray minimums, the x265 penalty, and the Italian dual-audio
release profile in Sonarr. The arr apps work best with fewer, better sources,
not more rules.

Prowlarr `indexerstats` on 2026-11-30, all time:

| Indexer | Queries | Grabs | Failed queries |
|---|---|---|---|
| torrentdownload | 1078 | 499 | 24 |
| limetorrents | 1377 | 111 | 30 |
| Knaben | 1776 | 89 | 0 (19 failed grabs) |
| NoNaMe Club | 494 | 20 | 0 |
| kickasstorrents-ws | 1128 | 19 | 1 |
| thepiratebay | 1594 | 13 | 0 |
| uindex | 281 | 9 | 2 |
| magnetcat | 93 | 6 | 13 |
| 1337x | 186 | 1 | 0 |
| 16 others | | 0 | |

Three indexers produce 90% of the grabs. On 28-29 November one episode of
Slow Horses was grabbed five times before a good release imported.

## Changed 2026-11-30 (Prowlarr settings, not in this repo)

- **Disabled** (not deleted, re-enable in Prowlarr > Indexers):
  `internetarchive` (38 s average response), `tokyotosho` (every query
  failed), `52bt` (every query failed), `torrentbyte`, `BigFANGroup`
  (Russian releases), `yts` (small re-encodes the TRaSH LQ format rejects).
  All six had 0 grabs.
- **Kept** the anime indexers (nyaasi, SubsPlease, nekobt, bangumi-moe,
  shanaproject) although they had 0 grabs: Sonarr only now accepts
  non-English originals (Fool Night), so they may start to matter. Review
  them in a few months.
- **Minimum seeders 1 -> 3** on the Prowlarr app sync profile "Standard",
  which syncs to every indexer in Sonarr and Radarr. A 1-seeder public
  torrent is usually dead or fake.

### Second pass, same evening

Prowlarr's own indexer test, run on each failing indexer:

| Indexer | Result | Action |
|---|---|---|
| torrentdownloads | Blocked by Cloudflare, no FlareSolverr tag | Tag `flaresolverr` added, test passes |
| extratorrent-st | Blocked by Cloudflare, no FlareSolverr tag | Tag `flaresolverr` added, test passes |
| kickasstorrents-to | Times out even through FlareSolverr | Disabled |
| kickasstorrents-ws | DNS/SSL failure, the domain no longer connects | Disabled |
| 1337x | FlareSolverr times out after 60 s on most attempts; 1 grab ever | Disabled |
| eztv, NoNaMe Club | Pass; the failures were temporary | None |

FlareSolverr itself works (it solves eztv), but it cannot reliably pass
1337x's Cloudflare challenge. That is a known FlareSolverr limit, not a
config error. An indexer that needs FlareSolverr gets the `flaresolverr`
tag in Prowlarr; the proxy is already configured.

## Better sources, in order of value

### 1. A private tracker (free, needs an invite or an open signup)

The free option that changes the most. Releases are checked by staff, fakes
are rare, and torrents are well seeded.

- **How to join:** most are invite-only. General trackers open signups now
  and then. Watch r/OpenSignups and opentrackers.org, and sign up the day
  one opens. IPTorrents and TorrentLeech are the usual first general
  trackers for movies and TV. IPTorrents has periodic open signups; also
  check the tracker's own site, because the review sites are often stale.
- **Ratio:** private trackers require you to upload about as much as you
  download. This setup is already suited to that: qBittorrent runs behind
  AirVPN with a forwarded port, so peers can connect to it (connectable),
  and qBittorrent seeds until ratio 1.0. Raise the ratio limit for
  private-tracker torrents, and keep them seeding for the tracker's minimum
  seed time.
- **Wiring it up:** add the tracker in Prowlarr (it has definitions for
  both) with the passkey or cookie it asks for. Prowlarr syncs it to Sonarr
  and Radarr. Then set its priority above the public sites (lower number =
  preferred) so a private release wins a tie.
- Decluttarr: `private_tracker_handling: remove` is set in its config.
  Change it to `skip` before adding a private tracker, so a stalled private
  torrent is not deleted and counted as a hit-and-run.

### 2. Usenet (costs money, the long-term answer)

Usenet needs two paid parts: a **provider** (the servers that hold the
files) and an **indexer** (the search). Neither is free in practice.

- Indexers with free tiers exist (NZBGeek, NZBFinder, NZB.life), but they
  allow only a handful of downloads a day, and none of them is useful
  without a provider.
- Providers sell monthly plans or one-off "block" accounts (pay per GB).
  Prices drop around Black Friday.
- Sonarr and Radarr add a download client (SABnzbd) next to qBittorrent.
  Same arr setup, no new rules.

Revisit when there is budget. Until then, a private tracker is the
improvement to chase.
