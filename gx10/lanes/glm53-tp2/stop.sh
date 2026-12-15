#!/usr/bin/env bash
set -euo pipefail

cd "$HOME/GLM-5.3-Flash-1210-DGX-Spark"

world=$(docker inspect -f '{{if .State.Running}}{{range .Config.Env}}{{println .}}{{end}}{{end}}' glm53-spark 2>/dev/null \
  | sed -n 's/^TF_GLM_WORLD=//p' || true)
if [[ "$world" == 1 ]]; then
  echo "The single-Spark GLM lane is serving on this host; use its launcher to stop it." >&2
  exit 1
fi
# Tells the launcher's start.sh that this stop is deliberate, so it does not restart the lane.
touch "$HOME/lanes/glm53-tp2/stop-requested"
exec ./stop-tp2.sh
