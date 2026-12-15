#!/usr/bin/env bash
# Configure the ConnectX-7 direct link between two GB10 boxes.
#   sudo ./cluster-link.sh <node-index 1|2>
#   sudo PAIR=2 ./cluster-link.sh <1|2>   # second pair: gx10-3 (1) and gx10-4 (2)
#   sudo PAIR=3 ./cluster-link.sh <1|2>   # ring link: gx10-1 (1) and gx10-3 (2), port 1
#   sudo PAIR=4 ./cluster-link.sh <1|2>   # ring link: gx10-2 (1) and gx10-4 (2), port 1
#
# One QSFP56 cable, but the CX-7 presents TWO PCIe functions (one per Grace die),
# each an independent RoCE rail over that same 200 Gb/s port. NCCL merges them.
# Each rail gets its OWN /24 -- same-subnet multi-homing causes ARP flux.
# Since 2026-12-12 the four boxes are cabled as a ring, gx10-1 - gx10-2 - gx10-4 - gx10-3 - gx10-1:
# port 0 (the f0np0 rails) joins pairs 1 and 2, port 1 (the f1np1 rails) joins pairs 3 and 4.
set -euo pipefail
N="${1:?usage: cluster-link.sh <1|2>}"
[[ "$N" =~ ^[12]$ ]] || { echo "node index must be 1 or 2"; exit 2; }
PAIR="${PAIR:-1}"
case "$PAIR" in
  1) PORT=0 S1=10.88.251 S2=10.88.252 H1=gx10-1 H2=gx10-2 ;;
  2) PORT=0 S1=10.88.253 S2=10.88.254 H1=gx10-3 H2=gx10-4 ;;
  3) PORT=1 S1=10.88.247 S2=10.88.248 H1=gx10-1 H2=gx10-3 ;;
  4) PORT=1 S1=10.88.249 S2=10.88.250 H1=gx10-2 H2=gx10-4 ;;
  *) echo "PAIR must be 1, 2, 3 or 4"; exit 2 ;;
esac
# Port 0 keeps the original profile, alias and /etc/hosts tag names; port 1 gets its own, so neither run removes
# the other's.
if [ "$PORT" = 0 ]; then CON_PREFIX=cx7-rail; ALIAS=""; TAG="# cx7-cluster"
else CON_PREFIX=cx7-p1-rail; ALIAS="-p1"; TAG="# cx7-cluster-p$PAIR"; fi
MTU=9000
TZ_WANT="${TZ_WANT:-Asia/Taipei}"
say() { printf '\n\033[1m== %s\033[0m\n' "$*"; }

# Discover the ACTIVE rails of this pair's port rather than hardcoding names: PCI
# enumeration can differ per box.
mapfile -t RAILS < <(
  for d in /sys/class/infiniband/*; do
    grep -q ACTIVE "$d/ports/1/state" 2>/dev/null || continue
    ls "$d/device/net" 2>/dev/null
  done | grep -E "f${PORT}np${PORT}\$" | LC_ALL=C sort
)
[ "${#RAILS[@]}" -eq 2 ] || { echo "expected 2 ACTIVE RoCE rails on port $PORT, found ${#RAILS[@]}: ${RAILS[*]:-none}"; exit 1; }

say "timezone -> $TZ_WANT"
timedatectl set-timezone "$TZ_WANT"

say "rails: ${RAILS[*]}"
i=0
for IF in "${RAILS[@]}"; do
  i=$((i+1))
  SUBNET=$([ "$i" = 1 ] && echo "$S1" || echo "$S2")
  ADDR="${SUBNET}.${N}/24"
  CON="${CON_PREFIX}${i}"
  # Drop the auto-generated DHCP profile ("Wired connection N") that leaves the link in
  # "connecting (getting IP configuration)" forever on a cable with no DHCP server. It is
  # bound to the rail by interface name, and is often not active when this runs.
  while IFS=: read -r uuid dev name; do
    [ "$name" = "$CON" ] && continue
    if [ "$dev" = "$IF" ] || [ "$(nmcli -g connection.interface-name con show "$uuid" 2>/dev/null)" = "$IF" ]; then
      nmcli con delete "$uuid" >/dev/null 2>&1 || true
    fi
  done < <(nmcli -t -f UUID,DEVICE,NAME con show)

  nmcli con delete "$CON" >/dev/null 2>&1 || true
  nmcli con add type ethernet con-name "$CON" ifname "$IF" \
    ipv4.method manual ipv4.addresses "$ADDR" \
    ipv4.never-default yes ipv6.method link-local ipv6.never-default yes \
    802-3-ethernet.mtu "$MTU" connection.autoconnect yes \
    connection.autoconnect-retries 0 >/dev/null
  nmcli con up "$CON" >/dev/null
  printf "  %-16s %-18s mtu=%s  %s\n" "$IF" "$ADDR" "$MTU" "$CON"
done

say "known_hosts for the peer rails"
PEER_OCTET=$([ "$N" = 1 ] && echo 2 || echo 1)
sudo -u "${SUDO_USER:-$USER}" bash -c '
  for ip in '"$S1.$PEER_OCTET"' '"$S2.$PEER_OCTET"'; do
    ssh-keyscan -H -T 3 "$ip" >> ~/.ssh/known_hosts 2>/dev/null
  done
  sort -u ~/.ssh/known_hosts -o ~/.ssh/known_hosts' 2>/dev/null || true
echo "  seeded (peer must already be configured; re-run after both nodes are up)"

say "/etc/hosts"
sed -i "/${TAG}\$/d" /etc/hosts
cat >> /etc/hosts <<HOSTS
$S1.1 $H1$ALIAS-r1 $TAG
$S2.1 $H1$ALIAS-r2 $TAG
$S1.2 $H2$ALIAS-r1 $TAG
$S2.2 $H2$ALIAS-r2 $TAG
HOSTS
echo "  4 entries"

say "state"
for IF in "${RAILS[@]}"; do ip -4 -br addr show "$IF"; done
echo "run validate-link.sh on node 1 once BOTH nodes are configured."
