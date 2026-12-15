#!/usr/bin/env bash
set -euo pipefail

cd "$HOME/GLM-5.3-Flash-1210-DGX-Spark"

# Both lanes run a container named glm53-spark, and the recipe's start.sh attaches to whichever is running.
world=$(docker inspect -f '{{if .State.Running}}{{range .Config.Env}}{{println .}}{{end}}{{end}}' glm53-spark 2>/dev/null \
  | sed -n 's/^TF_GLM_WORLD=//p' || true)
if [[ "$world" == 2 ]]; then
  echo "The two-Spark GLM lane (gx10-3 + gx10-4) is serving; stop it first." >&2
  exit 1
fi

# The DeepSeek ring (../ds41f-ring, head gx10-1) uses this box too: stop it through its own launcher first.
if [[ "$(docker inspect -f '{{.State.Running}}' spark-ds41f 2>/dev/null || true)" == true ]]; then
  echo "Stopping the DeepSeek ring (head gx10-1) to free gx10-3"
  ssh -n -o BatchMode=yes -o ConnectTimeout=8 10.88.247.1 '$HOME/lanes/ds41f-ring/stop.sh'
fi

./start.sh
if [[ "${DRY_RUN:-0}" == 1 ]]; then exit 0; fi

# sparkDash tracks the launcher process rather than the detached Docker server.
container=$(docker inspect --format '{{if .State.Running}}{{.Id}}{{end}}' glm53-spark)
if [[ -z "$container" ]]; then
  echo "glm53-spark is not running after startup" >&2
  exit 1
fi
echo "Watching glm53-spark at http://127.0.0.1:8888/v1"
status=$(docker wait "$container")
exit "$status"
