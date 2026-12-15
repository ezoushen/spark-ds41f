#!/usr/bin/env bash
set -euo pipefail

cd "$HOME/GLM-5.3-Flash-1210-DGX-Spark"

world=$(docker inspect -f '{{if .State.Running}}{{range .Config.Env}}{{println .}}{{end}}{{end}}' glm53-spark 2>/dev/null \
  | sed -n 's/^TF_GLM_WORLD=//p' || true)
if [[ "$world" == 2 ]]; then
  echo "The two-Spark GLM lane (gx10-3 + gx10-4) is serving; use its launcher to stop it." >&2
  exit 1
fi
exec ./stop.sh
