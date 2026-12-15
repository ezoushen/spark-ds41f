#!/usr/bin/env bash
set -euo pipefail

# DeepSeek V4.1 Flash (native weights) on all four GX10s: christopherowen/spark-ds41f tp4-ring, head gx10-1,
# OpenAI API on :8000. Start frees the boxes (GLM through its own stop script), puts the control-plane routes
# back, starts the ring, and then stays alive as its supervisor, so sparkDash shows RUNNING while the ring serves.
# A rank that stops is restarted with the whole ring, at most MAX_RESTARTS times in WINDOW_S seconds. stop.sh
# leaves STOP_FLAG first, so a deliberate stop is never restarted.

LANE_DIR="$HOME/lanes/ds41f-ring"
STOP_FLAG="$LANE_DIR/stop-requested"
RESTART_LOG="$LANE_DIR/restarts.log"
MAX_RESTARTS="${MAX_RESTARTS:-3}"
WINDOW_S="${WINDOW_S:-1800}"
SSH=(ssh -n -o BatchMode=yes -o ConnectTimeout=8)

# Workers in rank order around the cables (gx10-1 -> gx10-2 -> gx10-4 -> gx10-3), reached over the CX7 links so
# that a Wi-Fi drop is not mistaken for a dead rank. GLM's head is gx10-3.
WORKERS=(10.88.251.2 10.88.254.2 10.88.247.2)
GLM_HEAD=10.88.247.2

# Control traffic (Gloo, NCCL bootstrap, ZMQ) uses CX7 port 0 of every box: .251.1/.251.2 on the gx10-1/2 cable,
# .254.2/.254.1 on the gx10-4/3 cable. The pairs without a cable between them go through a neighbour, so gx10-3
# and gx10-4 forward between the links (Docker sets FORWARD to DROP). The routes are gone after a reboot, so every
# start puts them back; `src` keeps the reply on the same path.
FORWARD='sudo -n iptables -C DOCKER-USER -s 10.88.0.0/16 -d 10.88.0.0/16 -j ACCEPT 2>/dev/null ||
         sudo -n iptables -I DOCKER-USER -s 10.88.0.0/16 -d 10.88.0.0/16 -j ACCEPT'
ROUTES_LOCAL='sudo -n ip route replace 10.88.254.1/32 via 10.88.247.2 src 10.88.251.1 &&
              sudo -n ip route replace 10.88.254.2/32 via 10.88.247.2 src 10.88.251.1'
declare -A ROUTES=(
  [10.88.251.2]='sudo -n ip route replace 10.88.254.2/32 via 10.88.249.2 src 10.88.251.2 &&
                   sudo -n ip route replace 10.88.254.1/32 via 10.88.249.2 src 10.88.251.2'
  [10.88.254.2]="sudo -n ip route replace 10.88.251.2/32 via 10.88.249.1 src 10.88.254.2 &&
                   sudo -n ip route replace 10.88.251.1/32 via 10.88.254.1 src 10.88.254.2 && $FORWARD"
  [10.88.247.2]="sudo -n ip route replace 10.88.251.1/32 via 10.88.247.1 src 10.88.254.1 &&
                   sudo -n ip route replace 10.88.251.2/32 via 10.88.254.2 src 10.88.254.1 && $FORWARD"
)
CONTROL_IPS="10.88.251.1 10.88.251.2 10.88.254.2 10.88.254.1"

routes() {
  bash -c "$ROUTES_LOCAL"
  for w in "${WORKERS[@]}"; do "${SSH[@]}" "$w" "${ROUTES[$w]}"; done
  local n bad=0
  for n in local "${WORKERS[@]}"; do
    local check="for ip in $CONTROL_IPS; do ping -c1 -W2 -q \$ip >/dev/null || echo \$ip; done"
    local missing
    if [[ $n == local ]]; then missing=$(bash -c "$check"); else missing=$("${SSH[@]}" "$n" "$check"); fi
    if [[ -n $missing ]]; then echo "control plane: $n cannot reach $missing" >&2; bad=1; fi
  done
  return "$bad"
}

glm_world() {
  "${SSH[@]}" "$GLM_HEAD" "docker inspect -f '{{if .State.Running}}{{range .Config.Env}}{{println .}}{{end}}{{end}}' \
    glm53-spark 2>/dev/null | sed -n 's/^TF_GLM_WORLD=//p'" || true
}

free_boxes() {
  case "$(glm_world)" in
    2) echo "Stopping GLM TP=2 on gx10-3 + gx10-4"; "${SSH[@]}" "$GLM_HEAD" '$HOME/lanes/glm53-tp2/stop.sh' ;;
    1) echo "Stopping single-Spark GLM on gx10-3"; "${SSH[@]}" "$GLM_HEAD" '$HOME/lanes/glm53-single/stop.sh' ;;
  esac
  # Anything else that holds GPU memory is another lane: name it rather than stop it.
  local n others=""
  for n in local "${WORKERS[@]}"; do
    local names
    if [[ $n == local ]]; then
      names=$(docker ps --format '{{.Names}}')
      # The CPU-only Mediaware converter stays up across model switches.
      names=$(grep -vx 'gx10-mediaware-docling' <<<"$names" || true)
    else
      names=$("${SSH[@]}" "$n" "docker ps --format '{{.Names}}'")
    fi
    names=$(grep -vxE 'spark-ds41f|buildx_buildkit_.*|glm53-tp2-nfs' <<<"$names" || true)
    [[ -z $names ]] || others+="$n: $(tr '\n' ' ' <<<"$names")"$'\n'
  done
  if [[ -n $others ]]; then
    printf 'Other containers are running; stop their lanes first:\n%s' "$others" >&2
    return 1
  fi
}

# running | down | unknown (the box did not answer)
rank_state() {
  local out
  if [[ $1 == local ]]; then out=$(docker inspect -f '{{.State.Running}}' spark-ds41f 2>/dev/null || true)
  else out=$("${SSH[@]}" "$1" "docker inspect -f '{{.State.Running}}' spark-ds41f 2>/dev/null || echo missing") || { echo unknown; return; }
  fi
  [[ $out == true ]] && echo running || echo down
}

ring_down() { # prints the ranks that are down; unknown counts as up
  local n
  for n in local "${WORKERS[@]}"; do [[ $(rank_state "$n") == down ]] && echo "$n"; done
  return 0
}

# A successful --replace deletes the old containers and their Docker logs. Keep
# the last incident private on the head. A failed capture must not block recovery.
save_crash() (
  umask 077
  local dir="$LANE_DIR/last-crash" n
  mkdir -p "$dir" || return 1
  local dump='docker inspect -f "{{.Id}} {{json .State}}" spark-ds41f
              docker logs --timestamps --tail 2000 spark-ds41f'
  for n in local "${WORKERS[@]}"; do
    (
      if [[ $n == local ]]; then timeout -k 1 6 bash -c "$dump"
      else timeout -k 1 6 "${SSH[@]}" "$n" "$dump"; fi
    ) 2>&1 | tail -c 2097152 > "$dir/$n.log" &
  done
  wait
)

start_ring() {
  (cd "$HOME/projects/spark-ds41f" && ./bin/spark --cluster-config config/ds41f-1214-ring.local.json cluster start --replace --apply)
}

rm -f "$STOP_FLAG"
free_boxes
routes
if [[ -z $(ring_down) ]] && curl -fsS -m 5 http://127.0.0.1:8000/v1/models >/dev/null 2>&1; then
  echo "The ring is already serving; watching it"
else
  start_ring
fi
if [[ "${DRY_RUN:-0}" == 1 ]]; then exit 0; fi

echo "Watching the ring (spark-ds41f, 4 ranks) at http://127.0.0.1:8000/v1"
restarts=()
misses=0
while :; do
  sleep 15
  if [[ -e $STOP_FLAG ]]; then exit 0; fi
  down=$(ring_down)
  if [[ -z $down ]]; then misses=0; continue; fi
  # Two checks in a row, so a rank that is being replaced or a slow docker call is not a crash.
  misses=$((misses + 1))
  if (( misses < 2 )); then continue; fi
  if [[ -e $STOP_FLAG ]]; then exit 0; fi
  save_crash || echo "Could not save crash logs" >&2
  if [[ -e $STOP_FLAG ]]; then exit 0; fi

  now=$(date +%s)
  recent=()
  for t in "${restarts[@]}"; do
    if (( now - t < WINDOW_S )); then recent+=("$t"); fi
  done
  restarts=("${recent[@]}")
  what="rank(s) down: $(tr '\n' ' ' <<<"$down")"
  if (( ${#restarts[@]} >= MAX_RESTARTS )); then
    echo "$(date -Is) $what; $MAX_RESTARTS restarts in ${WINDOW_S}s already, giving up" | tee -a "$RESTART_LOG" >&2
    exit 1
  fi
  restarts+=("$now")
  echo "$(date -Is) $what; restart ${#restarts[@]} of $MAX_RESTARTS in ${WINDOW_S}s" | tee -a "$RESTART_LOG" >&2
  routes
  start_ring
  misses=0
done
