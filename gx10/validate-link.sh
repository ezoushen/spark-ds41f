#!/usr/bin/env bash
# Validate the CX-7 fabric between the two GB10 boxes. Run on node 1.
#
# Bandwidth is the gate that matters. A link negotiates 200 Gb/s and still moves
# ~13 Gb/s when the CX-7 firmware power throttle is active, with no error
# anywhere -- only a real transfer exposes it. Both rails are driven at once
# because they share one physical QSFP port; testing them serially hides
# contention.
set -uo pipefail
PEER_OCTET="${PEER_OCTET:-2}"   # last octet of the other node on each rail subnet
PORT="${PORT:-0}"               # CX-7 port of the link: 0 = pairs 1 and 2, 1 = ring pairs 3 and 4
DUR="${DUR:-8}"
FAIL=0
hd() { printf '\n\033[1m%s\033[0m\n' "$*"; }
ck() { if awk "BEGIN{exit !($2 $3 $4)}" 2>/dev/null; then printf '  \033[32mPASS\033[0m %-26s %s\n' "$1" "$2"
       else printf '  \033[31mFAIL\033[0m %-26s %s (want %s %s)\n' "$1" "$2" "$3" "$4"; FAIL=1; fi; }
cleanup() { pkill -x ib_write_bw 2>/dev/null; pkill -x ib_write_lat 2>/dev/null
            ssh -n -o BatchMode=yes "${PEER[0]:-}" 'pkill -x ib_write_bw; pkill -x ib_write_lat' 2>/dev/null; }
trap cleanup EXIT

mapfile -t R < <(for d in /sys/class/infiniband/*; do
  grep -q ACTIVE "$d/ports/1/state" 2>/dev/null && compgen -G "$d/device/net/*f${PORT}np${PORT}" >/dev/null \
    && basename "$d"; done | LC_ALL=C sort)
[ "${#R[@]}" -eq 2 ] || { echo "expected 2 ACTIVE rails on port $PORT, found ${#R[@]}"; exit 1; }
# RoCEv2 IPv4 GID index is NOT 3 on these boxes -- read it from this port's rail, never assume.
GID=$(show_gids "${R[0]}" 2>/dev/null | awk '/10\.88.*v2/{print $3; exit}')
NET=(); SELF=(); PEER=()
for r in "${R[@]}"; do
  n=$(ls "/sys/class/infiniband/$r/device/net"); NET+=("$n")
  a=$(ip -4 -br addr show "$n" | awk '{print $3}' | cut -d/ -f1)
  [ -n "$a" ] || { echo "no IPv4 on $n -- run cluster-link.sh first"; exit 1; }
  SELF+=("$a"); PEER+=("$(echo "$a" | sed "s/\.[0-9]*$/.${PEER_OCTET}/")")
done

hd "Rails"
for i in "${!R[@]}"; do printf '  %-14s %-14s %-20s %s -> %s\n' "${R[$i]}" "${NET[$i]}" \
  "$(cat /sys/class/infiniband/${R[$i]}/ports/1/rate)" "${SELF[$i]}" "${PEER[$i]}"; done
printf '  RoCEv2 IPv4 GID index: %s\n' "$GID"

hd "L3 + jumbo frames (MTU 9000 => 8972B payload, DF set)"
for p in "${PEER[@]}"; do
  if ping -c2 -M do -s 8972 -W2 "$p" >/dev/null 2>&1; then printf '  \033[32mPASS\033[0m 8972B DF -> %s\n' "$p"
  else printf '  \033[31mFAIL\033[0m 8972B DF -> %s\n' "$p"; FAIL=1; fi
done

# Each direction is its own gate. On 2026-12-12 gx10-3 received at 196 Gb/s and sent at 26.5 Gb/s on both
# ports, and the receive-only run this script used to make had reported FABRIC OK for that pair.
bw() { # $1 = in (the peer sends to this node) or out (this node sends to the peer)
  local out i=0 total=0 bw
  cleanup; sleep 1
  if [ "$1" = in ]; then
    ib_write_bw -d "${R[0]}" -F --report_gbits -D "$DUR" -s 1048576 -q 4 -p 18515 -x "$GID" </dev/null >/dev/null 2>&1 &
    ib_write_bw -d "${R[1]}" -F --report_gbits -D "$DUR" -s 1048576 -q 4 -p 18516 -x "$GID" </dev/null >/dev/null 2>&1 &
    sleep 3
    out=$(ssh -n -o BatchMode=yes "${PEER[0]}" "
      ib_write_bw -d ${R[0]} -F --report_gbits -D $DUR -s 1048576 -q 4 -p 18515 -x $GID ${SELF[0]} >/tmp/c1.log 2>&1 &
      ib_write_bw -d ${R[1]} -F --report_gbits -D $DUR -s 1048576 -q 4 -p 18516 -x $GID ${SELF[1]} >/tmp/c2.log 2>&1 &
      wait; grep -h '^ 1048576' /tmp/c1.log /tmp/c2.log; rm -f /tmp/c1.log /tmp/c2.log")
    wait 2>/dev/null
  else
    ssh -n -o BatchMode=yes "${PEER[0]}" "
      ib_write_bw -d ${R[0]} -F --report_gbits -D $DUR -s 1048576 -q 4 -p 18515 -x $GID >/dev/null 2>&1 &
      ib_write_bw -d ${R[1]} -F --report_gbits -D $DUR -s 1048576 -q 4 -p 18516 -x $GID >/dev/null 2>&1 &
      wait" &
    sleep 3
    ib_write_bw -d "${R[0]}" -F --report_gbits -D "$DUR" -s 1048576 -q 4 -p 18515 -x "$GID" "${PEER[0]}" </dev/null >/tmp/vl-c1.log 2>&1 &
    ib_write_bw -d "${R[1]}" -F --report_gbits -D "$DUR" -s 1048576 -q 4 -p 18516 -x "$GID" "${PEER[1]}" </dev/null >/tmp/vl-c2.log 2>&1 &
    wait 2>/dev/null
    out=$(grep -h '^ 1048576' /tmp/vl-c1.log /tmp/vl-c2.log); rm -f /tmp/vl-c1.log /tmp/vl-c2.log
  fi
  while read -r _ _ _ bw _; do ck "$1 ${R[$i]}" "$bw" ">=" 90; i=$((i+1)); total=$(awk "BEGIN{print $total+$bw}"); done <<< "$out"
  printf '  %s aggregate: \033[1m%s Gb/s\033[0m\n' "$1" "$total"
  ck "$1 aggregate" "$total" ">=" 180
}
hd "RDMA bandwidth, both rails concurrently, each direction (>=90 Gb/s each)"
bw in
bw out

hd "RDMA latency (<= 5 us typical)"
cleanup; sleep 1
ib_write_lat -d "${R[0]}" -F -s 2 -n 5000 -p 18520 -x "$GID" >/dev/null 2>&1 &
sleep 3
lat=$(ssh -n -o BatchMode=yes "${PEER[0]}" "ib_write_lat -d ${R[0]} -F -s 2 -n 5000 -p 18520 -x $GID ${SELF[0]}" 2>/dev/null \
      | awk '/^ 2 /{print $5}' | tail -1)
wait 2>/dev/null
ck "typical (us)" "${lat:-999}" "<=" 5

if [ "$FAIL" = 0 ]; then printf '\n\033[32mFABRIC OK\033[0m\n'; else printf '\n\033[31mFABRIC CHECKS FAILED\033[0m\n'; fi
exit "$FAIL"
