#!/usr/bin/env bash
# Run the gufo binary built by build.sh inside the pinned Nix container, with MODEL_DIR mounted at /models/model.
#   MODEL_DIR=~/models/muse-glimmer-1.5-30b-int4-q4-k ./g.sh prompt --model /models/model --muse-w4a8 --muse-prefill-mmq --muse-draft-max 15 --muse-draft-adaptive -t 0 -p "Hello"
#
# MODEL_DIR     folder containing the Muse Glimmer 1.5 GGUF, DFlash-2 GGUF, and tokenizer files
# GUFO_DIR      where build.sh built gufo (default ./gufo)
# NIX_VOLUME    Docker volume holding the Nix store (default gufo-nix-store)
# NAME          container name
# DETACH        1 runs detached with --restart unless-stopped (default 0)
# DOCKER_EXTRA  extra docker run flags
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODEL_DIR="$(realpath -m "${MODEL_DIR:-${HOME}/models/muse-glimmer-1.5-30b-int4-q4-k}")"
GUFO_DIR="$(realpath -m "${GUFO_DIR:-${HERE}/gufo}")"
NIX_IMAGE="nixos/nix@sha256:746280551ddc1c72177d1a597c05eacac86dfaa18d5d649bf86411278bcd5470"
NIX_VOLUME="${NIX_VOLUME:-gufo-nix-store}"
BUILD="${BUILD:-build/strix-halo}"

[[ -x "${GUFO_DIR}/${BUILD}/gufo" ]] || { echo "no gufo binary in ${GUFO_DIR}/${BUILD}; run ./build.sh first" >&2; exit 1; }
[[ -d "${MODEL_DIR}" ]] || { echo "MODEL_DIR: directory not found (${MODEL_DIR})" >&2; exit 1; }

kfd_gid="$(stat -c '%g' /dev/kfd)"
groups=(--group-add "${kfd_gid}")
if [[ -e /dev/dri/renderD128 ]]; then
    dri_gid="$(stat -c '%g' /dev/dri/renderD128)"
    [[ "${dri_gid}" == "${kfd_gid}" ]] || groups+=(--group-add "${dri_gid}")
fi

mode=(--rm)
[[ -t 0 ]] && mode+=(-i)
if [[ "${DETACH:-0}" == 1 ]]; then
    docker rm -f "${NAME:-muse-glimmer-strix-halo}" >/dev/null 2>&1 || true
    mode=(-d --restart unless-stopped)
fi

exec docker run "${mode[@]}" --name "${NAME:-muse-glimmer-strix-halo-$$}" --network host \
    --device /dev/kfd --device /dev/dri "${groups[@]}" --ipc=host --ulimit memlock=-1:-1 \
    -v "${NIX_VOLUME}:/nix:ro" -v "${GUFO_DIR}:/work:ro" -v "${MODEL_DIR}:/models/model:ro" \
    -e MUSE_STRIX_TIMING ${DOCKER_EXTRA:-} \
    "${NIX_IMAGE}" \
    sh -euc '. /work/'"${BUILD}"'/rocr_env.sh; export LD_LIBRARY_PATH="${GUFO_ROCR_LIB}"; export GUFO_EXTENSIONS_DIR=/tmp/no-extensions; mkdir -p "$GUFO_EXTENSIONS_DIR"; exec /work/'"${BUILD}"'/gufo "$@"' -- "$@"
