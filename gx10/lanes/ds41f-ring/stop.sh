#!/usr/bin/env bash
set -euo pipefail

# Tells start.sh that this stop is deliberate, so it does not restart the ring.
touch "$HOME/lanes/ds41f-ring/stop-requested"
cd "$HOME/projects/spark-ds41f"
# Stops the exact containers on all four boxes and their memory guards; the containers are kept.
exec ./bin/spark --cluster-config config/ds41f-1214-ring.local.json cluster stop --apply
