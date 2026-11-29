# ADR 0001: Public ingress goes through Traefik

- **Status:** Accepted, 2026-11-24. Implemented 2026-11-29.
- **Deciders:** JJ

## Context

The ISP blocks inbound connections, so the only public service, Jellyfin at
`jellyfin.jjventer.co.za`, is published through a Cloudflare tunnel. From
2026-11-03 the tunnel sent requests straight to `http://jellyfin:8096` on the
`tunnel` Docker network.

That path skipped Traefik, which fronts every other service. The result:

1. Public requests left no access log, only Jellyfin's own log.
2. A security layer on Traefik (CrowdSec, rate limits, headers) could not see
   or block public traffic. Public traffic is the only traffic from
   unknown clients, because the admin zone is reachable only from the LAN
   and the tailnet.
3. There were two ingress paths with different rules.

The next planned control is CrowdSec, which needs one place to read requests
and one place to enforce decisions.

## Decision

All public HTTP traffic enters through Traefik.

```
visitor -> Cloudflare edge (TLS) -> cloudflared -> traefik:8880 (entrypoint "tunnel") -> jellyfin:8096
```

- Traefik joins the `tunnel` network at the fixed address 172.31.0.4.
- A separate entrypoint, `tunnel` on :8880, has no host port. It is not a
  default entrypoint, so only routers that name it are public. Today that is
  only `jellyfin-public`.
- The `tunnel` entrypoint trusts `X-Forwarded-For` only from cloudflared
  (172.31.0.2/32), so Traefik's access log and Jellyfin see the visitor's
  address.
- After the cut-over, Jellyfin leaves the `tunnel` network. cloudflared can
  then reach only Traefik.

## Consequences

- One ingress point with JSON access logs, the input for CrowdSec (ADR to
  follow).
- A mistake in Traefik's public router now takes Jellyfin offline for
  public viewers. Gatus checks the public URL every 5 minutes.
- An admin router cannot become public by accident. That needs both an
  explicit `entrypoints=tunnel` label and a public hostname in the Cloudflare
  tunnel config.
- One extra hop inside Docker. The latency cost is too small to measure
  against the internet path.

## Implementation record

- 2026-11-28: Traefik `tunnel` entrypoint (:8880) deployed.
- 2026-11-29 09:48: the Cloudflare dashboard route for
  `jellyfin.jjventer.co.za` changed from `http://jellyfin:8096` to
  `http://traefik:8880`.
- 2026-11-29, verified: a request through Cloudflare got HTTP 200. The
  Traefik access log showed `ClientAddr` 172.31.0.2 (cloudflared) and
  `ClientHost` the real public address. A failed login through Cloudflare
  made Jellyfin log the same public address.
- 2026-11-29: Jellyfin removed from the `tunnel` network (phase 1b). Only
  cloudflared and Traefik remain on it.

## Alternatives rejected

- **Keep the direct route, protect at Cloudflare only (WAF rules, Access).**
  Cloudflare Access cannot sit in front of Jellyfin, because the TV and phone
  apps cannot complete its login. WAF rules alone have no view of failed
  Jellyfin logins.
- **CrowdSec with a Cloudflare Worker bouncer, no Traefik in the path.** Free
  Worker limits count every video segment request, and enforcement would
  depend on a second vendor feature.
- **A VPS as the public front door (docs/ARCHITECTURE.md).** Still the
  long-term plan, and this decision prepares for it: the VPS would then
  forward to the same `tunnel` entrypoint.
