#!/usr/bin/env bash
# Serve Meta Muse Glimmer 1.5 30B (official QAT INT4 Q4_K + DFlash-2) on AMD Strix Halo (gfx1151).
# Stop with Ctrl-C (or `docker stop muse-glimmer-strix-halo` when DETACH=1).
#
#   MODEL_DIR=~/models/muse-glimmer-1.5-30b-int4-q4-k ./run.sh
#   MODEL_DIR=... PORT=8090 BIND=0.0.0.0 CTX=32768 ./run.sh   # extra gufo flags can follow
#
# MODEL_DIR  folder with Muse-Glimmer-1.5-30B-INT4-Q4_K.gguf, dflash-Muse-Glimmer-1.5-30B-INT4-Q4_K.gguf,
#            tokenizer.json, and tokenizer_config.json (optional: mmproj-Muse-Glimmer-1.5-30B-INT4.gguf)
# PORT       listen port (default 8000); BIND address (default 127.0.0.1; no API key)
# CTX        context length, multiple of 64 (default 32768)
# DRAFT_MAX  DFlash-2 draft length 0..15 (default 15; 0 disables speculative decoding)
# ADAPTIVE   1 enables confidence-based adaptive verify width (default 1)
# W4A8       1 enables per-token INT8 activations + tiled kW4A8 weights (default 1; 0 = FP32)
# MMQ        1 routes prompts >= 96 tokens through the blocked W4A8 prefill GEMM (default 1)
# CHUNK      prefill chunk size in rows, multiple of 64 (default 1024)
# NAME       Docker container name (default muse-glimmer-strix-halo)
# DETACH     1 runs in the background with --restart unless-stopped (default 0)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
args=(serve llm --model /models/model --served-model-name muse-glimmer-1.5
      --host "${BIND:-127.0.0.1}" --port "${PORT:-8000}" --sessions 1 --cache-ram-bytes off
      --muse-ctx "${CTX:-32768}" --muse-draft-max "${DRAFT_MAX:-15}")
[[ "${W4A8:-1}" == 0 ]] || args+=(--muse-w4a8)
[[ "${ADAPTIVE:-1}" == 0 ]] || args+=(--muse-draft-adaptive)
[[ "${MMQ:-1}" == 0 ]] || args+=(--muse-prefill-mmq)
args+=(--muse-prefill-chunk "${CHUNK:-1024}")

NAME="${NAME:-muse-glimmer-strix-halo}" exec "${HERE}/g.sh" "${args[@]}" "$@"
