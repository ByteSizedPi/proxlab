"""Restart qBittorrent when it loses its peer connections.

Runs in gluetun's network namespace (network_mode: service:gluetun), so it
reaches the WebUI on localhost:8080. qBittorrent skips the login for
localhost (bypass_local_auth), so no password is needed.

Failure seen on 2026-11-27: gluetun restarted the WireGuard tunnel, and
qBittorrent kept "firewalled" with 0 DHT nodes until a restart. A check
fails when dht_nodes is 0 or connection_status is not "connected".

After FAIL_LIMIT failed checks in a row, the script calls
/api/v2/app/shutdown. s6 in the linuxserver image starts qbittorrent-nox
again in the same container, so no Docker socket is needed. The network
namespace belongs to gluetun, so a process restart rebinds the same sockets
that a container restart does.

ntfy: srv-log (priority 2) when a restart fixed it, srv-urgent (priority 4)
when the restart did not help. Python stdlib only.
"""

import json
import os
import time
import urllib.request

QBT = "http://localhost:8080/api/v2"
NTFY = "http://ntfy"
INTERVAL = int(os.environ.get("INTERVAL", "300"))
FAIL_LIMIT = int(os.environ.get("FAIL_LIMIT", "3"))
# Time for qBittorrent to start and fill its DHT table after a restart.
GRACE = int(os.environ.get("GRACE", "300"))
TOKEN = open("/run/ntfy-token").read().strip()


def log(msg):
    print(time.strftime("%Y-%m-%d %H:%M:%S"), msg, flush=True)


def notify(topic, priority, title, body):
    req = urllib.request.Request(
        f"{NTFY}/{topic}",
        data=body.encode(),
        headers={
            "Authorization": f"Bearer {TOKEN}",
            "Title": title,
            "Priority": str(priority),
            "Tags": "qbittorrent",
        },
    )
    try:
        urllib.request.urlopen(req, timeout=10).read()
    except Exception as e:  # ntfy down must not stop the watcher
        log(f"ntfy failed: {e}")


def status():
    """Return (ok, description). A failed API call counts as not ok."""
    try:
        with urllib.request.urlopen(f"{QBT}/transfer/info", timeout=10) as r:
            info = json.load(r)
    except Exception as e:
        return False, f"API error: {e}"
    desc = f"{info.get('connection_status')}, {info.get('dht_nodes')} DHT nodes"
    ok = info.get("connection_status") == "connected" and info.get("dht_nodes", 0) > 0
    return ok, desc


def restart():
    req = urllib.request.Request(f"{QBT}/app/shutdown", data=b"", method="POST")
    try:
        urllib.request.urlopen(req, timeout=10).read()
    except Exception as e:
        log(f"shutdown call: {e}")


def main():
    log(f"start: interval {INTERVAL}s, restart after {FAIL_LIMIT} failed checks")
    time.sleep(GRACE)
    fails = 0
    restarted = False  # True while we wait to see if our restart helped
    alerted = False    # True after the srv-urgent alert for this outage
    while True:
        ok, desc = status()
        if ok:
            log(f"ok: {desc}")
            if restarted:
                log(f"recovered after restart: {desc}")
                notify("srv-log", 2, "qBittorrent restarted",
                       f"qBittorrent had no peer connection. The watcher restarted it. Now: {desc}.")
            fails, restarted, alerted = 0, False, False
        else:
            fails += 1
            log(f"check failed ({fails}/{FAIL_LIMIT}): {desc}")
            if fails >= FAIL_LIMIT:
                if restarted and not alerted:
                    # One restart did not fix it. Alert once, then keep
                    # trying a restart every FAIL_LIMIT checks.
                    alerted = True
                    notify("srv-urgent", 4, "qBittorrent still offline",
                           f"A restart did not fix qBittorrent: {desc}. Check gluetun and the VPN.")
                log("restarting qBittorrent")
                restart()
                restarted = True
                fails = 0
                time.sleep(GRACE)
                continue
        time.sleep(INTERVAL)


if __name__ == "__main__":
    main()
