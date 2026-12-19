#!/usr/bin/env bash
# Build gufo with the patched Muse Glimmer 1.5 extension for AMD Strix Halo (gfx1151).
#
#   ./build.sh                 # clone gufo + extension at pinned commits, apply patch, build
#   JOBS=8 ./build.sh          # limit parallel compile jobs (default: nproc)
#
# The build runs inside the pinned nixos/nix container using gufo's Nix/ROCm toolchain
# (fetched from cache.nixos.org and gufo.cachix.org into Docker volume NIX_VOLUME).
# Nothing is installed on the host.
#
# GUFO_DIR    where gufo is cloned (default ./gufo)
# EXT_DIR     where muse-glimmer-gufo-extension is cloned (default ./ext)
# JOBS        parallel compile jobs (default nproc)
# NIX_VOLUME  Docker volume holding the Nix store (default gufo-nix-store)
# TARGETS     CMake targets to build (default gufo)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUFO_REPO="https://github.com/gufo-org/gufo.git"
GUFO_COMMIT="e9410e0c75839786e7c9e194cc5f345b473b94ec"
EXT_REPO="https://github.com/mecattaf/muse-glimmer-gufo-extension.git"
EXT_COMMIT="0d2c869a340f5b42c1cb808a8da3defaa659b69a"
NIX_IMAGE="nixos/nix@sha256:746280551ddc1c72177d1a597c05eacac86dfaa18d5d649bf86411278bcd5470"
NIX_VOLUME="${NIX_VOLUME:-gufo-nix-store}"
GUFO_DIR="$(realpath -m "${GUFO_DIR:-${HERE}/gufo}")"
EXT_DIR="$(realpath -m "${EXT_DIR:-${HERE}/ext}")"
PATCH="${HERE}/patches/muse-glimmer-strix-halo.diff"
JOBS="${JOBS:-$(nproc)}"
BUILD=build/strix-halo
TARGETS="${TARGETS:-gufo}"

[[ -f "${PATCH}" ]] || { echo "missing patch ${PATCH}" >&2; exit 1; }

if [[ ! -d "${GUFO_DIR}/.git" ]]; then
    git clone --quiet "${GUFO_REPO}" "${GUFO_DIR}"
fi
if [[ "$(git -C "${GUFO_DIR}" rev-parse HEAD 2>/dev/null)" != "${GUFO_COMMIT}" ]]; then
    [[ -z "$(git -C "${GUFO_DIR}" status --porcelain --untracked-files=no)" ]] \
        || { echo "${GUFO_DIR} has local changes; use a clean clone" >&2; exit 1; }
    git -C "${GUFO_DIR}" fetch --quiet origin "${GUFO_COMMIT}" 2>/dev/null || true
    git -C "${GUFO_DIR}" checkout --quiet --detach "${GUFO_COMMIT}"
fi

if [[ ! -d "${EXT_DIR}/.git" ]]; then
    git clone --quiet "${EXT_REPO}" "${EXT_DIR}"
fi
PATCH_SHA="$(sha256sum "${PATCH}" | cut -c1-12)"
if [[ "$(git -C "${EXT_DIR}" log -1 --format=%s 2>/dev/null)" != "strix-halo patches ${PATCH_SHA}" ]] \
   || [[ "$(git -C "${EXT_DIR}" rev-parse HEAD~1 2>/dev/null)" != "${EXT_COMMIT}" ]]; then
    [[ -z "$(git -C "${EXT_DIR}" status --porcelain --untracked-files=no)" ]] \
        || { echo "${EXT_DIR} has local changes; use a clean clone" >&2; exit 1; }
    git -C "${EXT_DIR}" fetch --quiet origin "${EXT_COMMIT}" 2>/dev/null || true
    git -C "${EXT_DIR}" checkout --quiet --detach "${EXT_COMMIT}"
    git -C "${EXT_DIR}" apply --index "${PATCH}"
    git -C "${EXT_DIR}" -c user.name=strix-halo -c user.email=strix-halo@localhost \
        commit --quiet -m "strix-halo patches ${PATCH_SHA}"
fi

echo "gufo ${GUFO_COMMIT:0:8} + muse-glimmer ${EXT_COMMIT:0:8} + patches (${PATCH_SHA}) -> ${GUFO_DIR}/${BUILD} (jobs ${JOBS})"

docker run --rm --name muse-glimmer-strix-build \
  -v "${NIX_VOLUME}:/nix" -v "${GUFO_DIR}:/work" -v "${EXT_DIR}:/ext" -w /work \
  "${NIX_IMAGE}" \
  sh -euc "
    mkdir -p /etc/nix
    cat > /etc/nix/nix.conf <<'NIXCONF'
experimental-features = nix-command flakes
substituters = https://cache.nixos.org https://gufo.cachix.org
trusted-public-keys = cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY= gufo.cachix.org-1:rfZe3n4lHINgyoACKzs5EthIZmBNvEyCCtufUpth0PE=
accept-flake-config = true
sandbox = false
max-jobs = auto
NIXCONF
    git config --global --add safe.directory /work
    git config --global --add safe.directory /ext
    ROCR_PATH=\$(nix eval --raw .#packages.x86_64-linux.default.rocmRuntime.outPath)
    nix develop .#checked --command bash -euo pipefail -c '
      export TMPDIR=/tmp/gufo-build-tmp; mkdir -p \"\$TMPDIR\"
      B=/work/${BUILD}
      export CARGO_HOME=\$B/cargo-home
      cargo fetch --locked
      cargo fetch --locked --manifest-path /ext/src/muse_glimmer/tokenizer-rs/Cargo.toml
      cmake -S /work -B \$B \${cmakeFlags:?} \
        \"-DCMAKE_HIP_STANDARD_LIBRARIES=-lstdc++ -lm\" \
        \"-DGUFO_SDK_INSTALL_DIR=\$B/outputs/sdk/lib/gufo/sdk\" \
        -DGUFO_EXTENSION_DIRS=/ext -DGUFO_EXTENSIONS_FROM_LOCK=OFF \
        -DBUILD_TESTING=ON -DGUFO_BUILD_TOOLS=OFF -DENGINE_ENABLE_HIP=ON \
        -DCMAKE_HIP_ARCHITECTURES=gfx1151 -DMUSE_GLIMMER_GPU_VISION_ENGINE=ON \
        -DMUSE_GLIMMER_IMAGE_INPUT=ON -DMUSE_GLIMMER_GGUF_IMAGE_INPUT=ON
      cmake --build \$B --parallel ${JOBS} --target ${TARGETS}
    '
    echo \"export GUFO_ROCR_LIB=\$ROCR_PATH/lib\" > /work/${BUILD}/rocr_env.sh
    chown -R $(id -u):$(id -g) /work/build
  "
ls -lh "${GUFO_DIR}/${BUILD}/gufo"
