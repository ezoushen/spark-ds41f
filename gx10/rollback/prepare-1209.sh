#!/usr/bin/env bash
set -euo pipefail

# Run on each GX10. Keep the release image intact and mount only the two tested files.
cd "$HOME/projects/spark-ds41f"
git diff --exit-code --quiet spark-ds41f-1209 -- config/cluster.json packages/spark_ds41 || {
  echo "Recipe or package has changed since 1209. Recheck the fixes before deploying." >&2
  exit 1
}
pkg=packages/spark_ds41/spark_ds41
target=.work/ds41f-1209-fixes
profile=config/ds41f-1209-fixes.local.json
mkdir -p .work
stage=$(mktemp -d .work/ds41f-1209.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT

git show "473ae68a30df4d00a5d06f8515bb3767e3719c68:$pkg/sampling/tilelang_copy.py" > "$stage/tilelang_copy.py"
# Only the scheduler changes from 3463700407, 200176e9e2 and 32094f8ec4, applied to 1209.
git diff 79ee539121ec3ef1f50385ee53ae94e5d46fa51c 32094f8ec47b7d8413d534a502d864e841e59993 -- "$pkg/scheduler/mixin.py" |
  patch --batch -F0 -s -o "$stage/mixin.py" "$pkg/scheduler/mixin.py"
(cd "$stage" && sha256sum -c - <<'SUMS'
c8a75c40e63f186a879b7448345df90e6334e8ded05a297cb5f979a318270541  tilelang_copy.py
d0ebd860ab6f742949beb9fd61122d0a8ccfcca8e2741e2ba89f92f87d0769d9  mixin.py
SUMS
)

cat > "$stage/profile.json" <<'JSON'
{
  "extends": {"config": "config/cluster.json", "shape": "tp4-ring"},
  "set": {"container": {"mounts": [
    ["{checkout}/cache", "/cache", "rw"],
    ["{checkout}/.work/ds41f-1209-fixes/tilelang_copy.py", "/usr/local/lib/python3.14/dist-packages/spark_ds41/sampling/tilelang_copy.py", "ro"],
    ["{checkout}/.work/ds41f-1209-fixes/mixin.py", "/usr/local/lib/python3.14/dist-packages/spark_ds41/scheduler/mixin.py", "ro"]
  ]}}
}
JSON
mkdir -p "$target"
mv "$stage"/{mixin,tilelang_copy}.py "$target/"
mv "$stage/profile.json" "$profile"
./bin/spark --cluster-config "$profile" doctor
