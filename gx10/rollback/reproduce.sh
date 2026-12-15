#!/usr/bin/env bash
# Run on an idle GX10 with prepare-1209.sh already applied. No serving container is modified.
set -euo pipefail
cd "$HOME/projects/spark-ds41f"
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
cp scripts/release_tests/{deepseek_models,tblib_stub}.py "$d/"
git show 32094f8ec:packages/spark_ds41/tests/v1/worker/test_blast_radius.py > "$d/test_blast_radius.py"
git show 32094f8ec:packages/spark_ds41/tests/v1/core/test_sink_draft_zero.py > "$d/test_sink_draft_zero.py"
git show 473ae68a30d:packages/spark_ds41/tests/v1/spec_decode/test_copy_drafts.py > "$d/test_copy_drafts.py"
base=/usr/local/lib/python3.14/dist-packages/spark_ds41
common=(--rm --network none --memory 5g --cpus 3 -v "$d:/checks:ro" -v "$HOME/.cache/huggingface/hub:/hub:ro" -e HF_HUB_OFFLINE=1 -e DS41F_SNAPSHOT=/hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1017/snapshots/1bae0e1088993b9b82de08f59de5be5a34e42170 -e PYTHONPATH=/checks:/opt/spark-ds41f/candidate/vllm --entrypoint python3)
mounts=(-v "$PWD/.work/ds41f-1209-fixes/mixin.py:$base/scheduler/mixin.py:ro" -v "$PWD/.work/ds41f-1209-fixes/tilelang_copy.py:$base/sampling/tilelang_copy.py:ro")
check=(spark-ds41f:1209 -m pytest -p deepseek_models -p tblib_stub -p no:cacheprovider --tb=short -q)

for arm in stock patched; do
  echo "$arm"
  extra=()
  if [[ $arm == patched ]]; then extra=("${mounts[@]}"); fi
  cpu=0
  gpu=0
  docker run "${common[@]}" -e CUDA_VISIBLE_DEVICES="" "${extra[@]}" "${check[@]}" /checks/test_{blast_radius,sink_draft_zero}.py -k 'scheduler_mixin or corrupt_prefill' || cpu=$?
  docker run "${common[@]}" --gpus all "${extra[@]}" "${check[@]}" /checks/test_copy_drafts.py -k 'copy_index_does_not_depend_on_insertion_order' || gpu=$?
  if [[ $arm == stock ]]; then [[ $cpu == 1 && $gpu == 1 ]]; else [[ $cpu == 0 && $gpu == 0 ]]; fi
done
