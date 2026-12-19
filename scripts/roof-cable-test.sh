#!/usr/bin/env bash
#
# Measure the roof cable (Nokia in the main house -> AX10 WAN in the bedroom).
#
# Run it once on the old cable and once on the new cable. Pass a label:
#
#     scripts/roof-cable-test.sh roof-cable-old
#     scripts/roof-cable-test.sh roof-cable-new
#
# Each run writes docs/network/<label>.txt.
#
# Path under test:
#
#   jjserver (10.0.0.101) -- Nokia -- ROOF CABLE -- AX10 -- pve nic0 -- pve-prod
#
# jjserver is wired straight into the Nokia, so it is the fibre baseline.
# pve-prod sits behind the AX10, so all of its traffic crosses the roof cable.
#
# Tests:
#   1. Link facts on both ends that we can read (jjserver eno1, pve nic0).
#      The AX10 WAN port speed is only visible in the AX10 web UI.
#   2. Idle latency from pve to the Nokia and to jjserver.
#   3. Timed SSH byte streams across the cable: pve-prod <-> jjserver, both
#      directions. This is the number that answers "is it gigabit now".
#      A localhost stream on jjserver is the control. It shows the SSH
#      ceiling of jjserver's CPU, so a low result is the cable, not SSH.
#   4. Latency to the Nokia while the cable is saturated (bufferbloat).
#   5. Internet download and upload from jjserver and from pve-prod
#      (Cloudflare speed endpoints). The gap is what the cable costs.
#
# Nothing is installed and no port is opened on any host. The streams use
# pve-prod's existing key for jjserver@10.0.0.101, so they pass ufw on
# jjserver the same way the restic SFTP traffic does.

set -uo pipefail

LABEL="${1:-}"
if [[ -z "$LABEL" ]]; then
    echo "usage: $0 <label>    e.g. $0 roof-cable-old" >&2
    exit 1
fi

NEAR="jjserver"          # Nokia side
NEAR_IP="10.0.0.101"
FAR="${FAR:-pve-prod}"   # AX10 side, crosses the cable. FAR=pve-prod-ts off the AX10.
FAR_HOST="${FAR_HOST:-pve}"  # Proxmox host under pve-prod. FAR_HOST=pve-ts off the AX10.
NOKIA="10.0.0.254"
NEAR_SSH="jjserver@$NEAR_IP"   # the LAN path, not the tailnet
CIPHER="aes128-gcm@openssh.com"
STREAM_MB=300
DL_BYTES=25000000        # 25 MB. Cloudflare answers 403 above about 25 MB.
UL_BYTES=25000000        # 25 MB
RUNS=3

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$REPO_ROOT/docs/network/$LABEL.txt"
mkdir -p "$(dirname "$OUT")"
exec > >(tee "$OUT") 2>&1

ssh_q() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$@"; }

# Time one stream on $FAR. $1 = description, $2 = shell pipeline to run there.
stream() {
    echo "$1"
    ssh_q "$FAR" "set -o pipefail; s=\$(date +%s.%N); $2 || exit 1; e=\$(date +%s.%N); \
      awk -v s=\$s -v e=\$e -v mb=$STREAM_MB 'BEGIN{t=e-s; printf \"  %7.1f Mbit/s   (%d MB in %.1f s)\\n\", mb*8.388608/t, mb, t}'" \
      || echo "  ERROR: stream failed"
}

echo "=========================================================="
echo " Roof cable test: $LABEL"
echo " $(date -Is)"
echo "=========================================================="

echo
echo "### 1. Link facts"
echo
echo "jjserver eno1:"
ssh_q "$NEAR" 'ethtool eno1 2>/dev/null | grep -E "Speed|Duplex"; \
  cat /sys/class/net/eno1/statistics/rx_errors | sed "s/^/\trx_errors: /"'
echo "pve nic0:"
ssh_q "$FAR_HOST" 'ethtool nic0 | grep -E "Speed|Duplex"; \
  cat /sys/class/net/nic0/statistics/rx_errors | sed "s/^/\trx_errors: /"'
echo "AX10 WAN port: read it in the AX10 web UI (Internet / WAN status)."

echo
echo "### 2. Idle latency (pve, 20 pings)"
echo
for target in "$NOKIA" "$NEAR_IP"; do
    printf '  %-12s ' "$target"
    ssh_q "$FAR_HOST" "ping -c20 -i0.2 -q $target" | grep -E "loss|rtt" | tr '\n' ' '
    echo
done

echo
echo "### 3. SSH streams across the roof cable ($STREAM_MB MB each)"
echo
echo "control: jjserver AES-128-GCM speed (SSH cipher ceiling, no cable)"
ssh_q "$NEAR" "openssl speed -seconds 2 -evp aes-128-gcm 2>/dev/null | tail -1" \
  | awk '{printf "  %7.0f Mbit/s   (16 KB blocks)\n", $6*1000*8/1e6}'
stream "jjserver -> pve-prod (download through cable)" \
  "ssh -o BatchMode=yes -c $CIPHER $NEAR_SSH 'head -c ${STREAM_MB}M /dev/zero' >/dev/null"
stream "pve-prod -> jjserver (upload through cable)" \
  "head -c ${STREAM_MB}M /dev/zero | ssh -o BatchMode=yes -c $CIPHER $NEAR_SSH 'cat >/dev/null'"

echo
echo "### 4. Latency to the Nokia while the cable is full (download)"
echo
ssh_q "$FAR" "ssh -o BatchMode=yes -c $CIPHER $NEAR_SSH 'head -c ${STREAM_MB}M /dev/zero' >/dev/null" &
load_pid=$!
sleep 2
printf '  under load   '
ssh_q "$FAR_HOST" "ping -c40 -i0.2 -q $NOKIA" | grep -E "loss|rtt" | tr '\n' ' '
echo
wait "$load_pid"

echo
echo "### 5. Internet speed (Cloudflare), $RUNS runs each"
echo
inet() {  # $1 = host
    local host="$1"
    echo "$host:"
    ssh_q "$host" "
      for i in \$(seq $RUNS); do
        d=\$(curl -s -o /dev/null -w '%{speed_download}' 'https://speed.cloudflare.com/__down?bytes=$DL_BYTES')
        u=\$(head -c $UL_BYTES /dev/zero | curl -s -o /dev/null -w '%{speed_upload}' --data-binary @- https://speed.cloudflare.com/__up)
        awk -v d=\$d -v u=\$u 'BEGIN{printf \"  down %7.1f Mbit/s   up %7.1f Mbit/s\n\", d*8/1e6, u*8/1e6}'
      done"
}
inet "$NEAR"
inet "$FAR"

echo
echo "Report: $OUT"
