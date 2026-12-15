#!/usr/bin/env bash
set -euo pipefail

cd "$HOME/GLM-5.3-Flash-1210-DGX-Spark"

# A crashed lane is started again, at most MAX_RESTARTS times in WINDOW_S seconds. stop.sh leaves
# STOP_FLAG first, so a deliberate stop is never restarted. start-tp2.sh archives the exited ranks'
# logs under logs/ before it starts them again.
LANE_DIR="$HOME/lanes/glm53-tp2"
STOP_FLAG="$LANE_DIR/stop-requested"
RESTART_LOG="$LANE_DIR/restarts.log"
MAX_RESTARTS="${MAX_RESTARTS:-3}"
WINDOW_S="${WINDOW_S:-1800}"

rm -f "$STOP_FLAG"

# The DeepSeek ring (../ds41f-ring, head gx10-1) uses both boxes: stop it through its own launcher first.
if [[ "$(docker inspect -f '{{.State.Running}}' spark-ds41f 2>/dev/null || true)" == true ]]; then
  echo "Stopping the DeepSeek ring (head gx10-1) to free gx10-3 and gx10-4"
  ssh -n -o BatchMode=yes -o ConnectTimeout=8 10.88.247.1 '$HOME/lanes/ds41f-ring/stop.sh'
fi

restarts=()
while :; do
  # Both lanes run a container named glm53-spark, and the recipe's start.sh attaches to whichever is running.
  world=$(docker inspect -f '{{if .State.Running}}{{range .Config.Env}}{{println .}}{{end}}{{end}}' glm53-spark 2>/dev/null \
    | sed -n 's/^TF_GLM_WORLD=//p' || true)
  if [[ "$world" == 1 ]]; then
    echo "The single-Spark GLM lane is serving on this host; stop it first." >&2
    exit 1
  fi

  ./start-tp2.sh
  if [[ "${DRY_RUN:-0}" == 1 ]]; then exit 0; fi

  # sparkDash tracks the launcher process rather than the detached Docker server.
  container=$(docker inspect --format '{{if .State.Running}}{{.Id}}{{end}}' glm53-spark)
  if [[ -z "$container" ]]; then
    echo "glm53-spark is not running after startup" >&2
    exit 1
  fi
  echo "Watching glm53-spark (rank 0 of 2) at http://127.0.0.1:8888/v1"
  status=$(docker wait "$container")
  if [[ -e "$STOP_FLAG" ]]; then exit "$status"; fi

  now=$(date +%s)
  recent=()
  for t in "${restarts[@]}"; do
    if (( now - t < WINDOW_S )); then recent+=("$t"); fi
  done
  restarts=("${recent[@]}")
  reason=$(docker logs --tail 20 "$container" 2>&1 | grep -E '^error:' | tail -n 1 || true)
  if (( ${#restarts[@]} >= MAX_RESTARTS )); then
    echo "$(date -Is) rank 0 exited $status (${reason:-no error line}); $MAX_RESTARTS restarts in ${WINDOW_S}s already, giving up" \
      | tee -a "$RESTART_LOG" >&2
    exit "$status"
  fi
  restarts+=("$now")
  echo "$(date -Is) rank 0 exited $status (${reason:-no error line}); restart ${#restarts[@]} of $MAX_RESTARTS in ${WINDOW_S}s" \
    | tee -a "$RESTART_LOG" >&2
done
