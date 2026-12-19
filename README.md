# Meta Muse Glimmer 1.5 30B on Strix Halo (gfx1151)

Patched [gufo](https://github.com/gufo-org/gufo) + [muse-glimmer-gufo-extension](https://github.com/mecattaf/muse-glimmer-gufo-extension) build and scripts for [Meta Muse Glimmer 1.5 30B](https://dev.meta.ai/models/muse-glimmer) (official QAT INT4 `Q4_K` + DFlash-2 drafter) on AMD Strix Halo (`gfx1151`, Radeon 8060S).

Keeps Meta's exact 4-bit QAT weights resident in ~17.8 GB (plus ~2.6 GB for the DFlash-2 drafter and 32k FP16 KV caches; ~20.4 GB total device memory) with zero extra weight copies. Compared to upstream `muse-glimmer-gufo-extension` (`0d2c869a`, `--muse-w4a8 --muse-draft-max 8`):

- **Cold prefill (`code` corpus):** **727 tok/s** at 2k (`3.56 s` TTFT vs `6.53 s`, **2.01x**), **667 tok/s** at 8k (`12.92 s` vs `27.27 s`, **2.16x**; **707 tok/s** unthrottled in `q4_probe`), **634 tok/s** at 16k (`26.97 s` vs `62.29 s`, **2.26x**), and **599 tok/s** at 28.8k (`48.51 s` vs `116.38 s`, **2.41x** / **-67.9 s**).
- **Single-user decode (`max_tokens=384`, default `DRAFT_MAX=15, ADAPTIVE=1`):** **155 tok/s** server (**203 tok/s** streaming, `145.7` whole-request) on lists (upstream `92.6 / 110.9`), **64 tok/s** server (**69 tok/s** streaming) on code, and **35 tok/s** server (**51 tok/s** streaming) on prose (upstream `30.5 / 33.7`), with long-context server decode rising to **39–50 tok/s** across 2k–28.8k context.
- **DFlash-2 round latency:** **79.9–85.2 ms/round** across proposal widths 3–15 (down from `100.9–115.9 ms`), sustaining **220–239 GB/s** end-to-end across the 18.5 GB target + drafter weight footprint.

Tested on Ryzen AI Max+ 395 / Radeon 8060S (128 GB LPDDR5X-8000, `gfx1151`), Ubuntu 26.04, ~120–158 W PPT.

## Benchmarks

19 Dec 2026 (`--sessions 1`, `--muse-ctx 32768`, `--muse-w4a8`). Raw JSON in `results/` (`tools/bench_conc.py`, `tools/bench_ctx.py`, `tools/eval_quality.py`).

### Cold Prefill & Long-Context Decode (`code` corpus, `max_tokens=128`)

| Context | Upstream `0d2c869a` TTFT / `pp` | **Patched TTFT / `pp`** | **Prefill Speedup** | Upstream `tg` (srv) | **Patched `tg` (srv)** |
|---|---:|---:|---:|---:|---:|
| **2k** (~2,015 tok) | `6.53 s` (`361.4 t/s`) | **`3.56 s` (`727.3 t/s`)** | **2.01x** | `42.3 t/s` | **`50.3 t/s`** |
| **8k** (~8,150 tok) | `27.27 s` (`308.7 t/s`) | **`12.92 s` (`666.8 t/s`)** | **2.16x** | `42.9 t/s` | **`48.5 t/s`** |
| **16k** (~16,550 tok) | `62.29 s` (`280.7 t/s`) | **`26.97 s` (`633.6 t/s`)** | **2.26x** | `28.2 t/s` | **`47.1 t/s`** |
| **28.8k** (~28,650 tok) | `116.38 s` (`248.8 t/s`) | **`48.51 s` (`599.0 t/s`)** | **2.41x** | `34.7 t/s` | **`39.1 t/s`** |

During the 16k and 28.8k sweeps, sustained die temperature reached 98–99 °C and PPT throttled from ~140 W (~2.73 GHz) to ~120 W (~2.63 GHz). On standalone `muse_glimmer_q4_probe` (8,192 tokens, ~155 W / ~2.85 GHz), prefill reaches **699 tok/s** (`CHUNK=1024`) and **707 tok/s** (`CHUNK=2048`).

### Short-Context Decode (`bench_conc.py`, 1 user, `max_tokens=384`)

| Regime | Upstream (`DRAFT_MAX=8`) agg / srv / stream | **Patched (`DRAFT_MAX=15, ADAPTIVE=1`) agg / srv / stream** | Draft Accept (patched) |
|---|---:|---:|---:|
| **Lists** | `89.1` / `92.6` / `110.9 t/s` | **`145.7` / `155.1` / `203.4 t/s`** | `83.9%` |
| **Code** | `61.3` / `63.0` / `69.9 t/s` | **`62.4` / `64.1` / `68.8 t/s`** *(up to `71.8 / 80.6` at `40.9%` acc)* | `38.7%` |
| **Prose** | `30.1` / `30.5` / `33.7 t/s` | **`34.2` / `34.7` / `51.3 t/s`** | `19.8%` |

Note: `bench_conc.py` samples with non-zero temperature, so acceptance rates on `code` and `prose` vary slightly between runs; deterministic greedy round timings (`muse_glimmer_gpu_dflash_test --bench --w4a8 --profile`) measure **79.9 / 80.3 / 81.5 / 82.9 / 85.2 ms/round** for proposal widths `3 / 4 / 7 / 8 / 15` (with **0/256** token mismatches against greedy non-speculative decoding).

## Quick Start

Requires a Strix Halo Linux machine (32+ GB RAM; tested on 128 GB), Docker with `/dev/kfd` and `/dev/dri`, `git`, and the `hf` CLI.

```bash
# 1. Build gufo + patched muse-glimmer extension inside the pinned Nix/ROCm container
#    (first run pulls ~4.5 GB toolchain into Docker volume `gufo-nix-store`)
./build.sh

# 2. Download Meta's official INT4 Q4_K GGUF, DFlash-2 drafter, and optional mmproj (~18.8 GB)
hf download meta-models/Muse-Glimmer-1.5-30B-GGUF \
    --revision 916bf4e6737f6e99751310a7d4c569f21da516aa \
    --local-dir ~/models/muse-glimmer-1.5-30b-int4-q4-k

# 3. Download tokenizer files into the same folder
hf download meta-models/Muse-Glimmer-1.5-30B-INT4 \
    --include 'tokenizer.json' 'tokenizer_config.json' \
    --local-dir ~/models/muse-glimmer-1.5-30b-int4-q4-k

# 4. Serve on 127.0.0.1:8000 (~11 s startup)
MODEL_DIR=~/models/muse-glimmer-1.5-30b-int4-q4-k ./run.sh

# 5. Test
curl -s http://127.0.0.1:8000/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{
    "model": "muse-glimmer-1.5",
    "messages": [{"role": "user", "content": "Write a concise Python LRU cache."}],
    "reasoning_effort": "low"
  }'
```

Muse Glimmer 1.5 supports `"reasoning_effort": "low" | "medium" | "high" | "xhigh"` (the template default is `"xhigh"`).

## Options

| Variable | Default | Meaning |
|---|---|---|
| `MODEL_DIR` | `~/models/muse-glimmer-1.5-30b-int4-q4-k` | Folder holding the main GGUF, DFlash-2 GGUF, tokenizer files, and optional `mmproj` |
| `PORT` / `BIND` | `8000` / `127.0.0.1` | Listen address (no API key; bind `0.0.0.0` only on a trusted network) |
| `CTX` | `32768` | Context length per session (multiple of 64; up to `32768` on the GGUF runner) |
| `DRAFT_MAX` | `15` | DFlash-2 maximum draft proposals (`0` disables speculative decoding) |
| `ADAPTIVE` | `1` | Confidence-based adaptive verification width (`0` fixes verify width at `DRAFT_MAX`) |
| `W4A8` | `1` | Per-token INT8 activations + tiled `kW4A8` weights (`0` uses FP32 activations) |
| `MMQ` | `1` | Route prompts >= 96 tokens through the blocked W4A8 prefill GEMM (`0` uses upstream route) |
| `CHUNK` | `1024` | Prefill chunk size in rows (multiple of 64) |
| `GUFO_DIR` | `./gufo` | Path to the gufo checkout built by `build.sh` |
| `NAME` | `muse-glimmer-strix-halo` | Docker container name |
| `DETACH` | `0` | `1` runs detached with `--restart unless-stopped` |

Extra arguments passed to `./run.sh` are forwarded to `gufo serve llm`. Use `./g.sh` to invoke other `gufo` subcommands (`prompt`, `chat`, `bench`) inside the same container.

## Quality

- **Teacher-forced NLL (`ids-code1900.txt`, 1,900 tokens, `muse_glimmer_q4_probe`):** `1.32884` vs `1.32835` baseline (`+0.00049` NLL), **95.45%** top-1 agreement, **16/16** greedy continuation match.
- **DFlash-2 speculative verification (`muse_glimmer_gpu_dflash_test --bench --w4a8`):** **0/256** greedy token mismatches against `DRAFT_MAX=0` across all widths (`3, 4, 7, 8, 15`).
- **Live quality gate (`tools/eval_quality.py`, raw output in `results/2026-12-19-quality.json`):** **6/6** multi-step math, **2/2** executable Python coding suites (`lru_ttl` + `intervals`), **4K needle-in-a-haystack** exact recall (`OBSIDIAN-FALCON-7492`), and **4/4** exact C1 vs C4 greedy hash parity.

## What's in the Patch

`patches/muse-glimmer-strix-halo.diff` applies cleanly to [mecattaf/muse-glimmer-gufo-extension](https://github.com/mecattaf/muse-glimmer-gufo-extension) commit `0d2c869a` (built alongside stock [gufo](https://github.com/gufo-org/gufo) commit `e9410e0c`):

- **Blocked W4A8 prefill GEMM (`w4a8_blocked.{hpp,hip}`, `w4a8_blocked_wave64.hip`):**
  - Wave64 packed-LDS 4-bit GEMM with 512 B activation tiles, per-256-group `sum_256` sidecar, single coalesced Q4 packet loads, software-pipelined B-fragment loads, and small-M `64x128 BK=4` dispatch (**22.5 TMAC/s** on FFN projections, ~82% of `gfx1151`'s ~27.5 TMAC/s WMMA ceiling, directly from the stored `Q4_K` weights).
  - Grouped multi-matrix launches (`GemmGrouped` for `Q+gate+K+V` and `GemmGroupedBf16` for `ffn_gate+ffn_up`), BF16 intermediate for FFN gate/up (`QuantizeSwiGluRowsBf16`, halving FFN intermediate bandwidth), and single-pass fused quantizers (`QuantizeRows`, `QuantizeNormRows`, `QuantizeSigmoidRows`, `PostNormAddQuantize`).
- **Attention and norm kernels (`gguf_ops.{hpp,hip}`):**
  - Wave32 FP16 WMMA prefill FlashAttention (`WmmaPrefillAttention128`) with tiled FP16 key bursts, sliding-window masking, and fused output sigmoid gating (4.1x faster attention at 8k; eliminates the quadratic slowdown at 16k–28.8k).
  - Extended `ParallelAttention128<4>` split-KV threshold from `rows <= 5` to `rows <= 16` so DFlash-2 verification batches (`rows = 6..16`) use split-KV attention (~2x faster at long context).
  - Register-cached single-read FP32 `RmsNormKernel` and Wave32 FP32 `HeadRmsNorm128Kernel` / `PrepareHeads128Kernel`.
- **DFlash-2 drafter & decode path (`hip_drafter.hip`, `draft_ops.hip`, `w4a8.{hpp,hip}`, `gguf_device_model.hip`, `verification.hpp`):**
  - In-place `kW4A8` repacking for all 35 drafter block weights and the shared 756 MB `output.weight` (`lm_head`), bringing both target and drafter head projections to ~234–239 GB/s coalesced WMMA.
  - Blocked W4A8 prefill for drafter `AppendChunks` (8k drafter context append `826 ms -> 131 ms`, 6.3x faster), W4A8 `ProjectTriple` / `ProjectPair` + fused SwiGLU pack in drafter blocks, target FFN `ProjectPair`, and 32-wave `Wmma` dispatch for `rows = 9..16`.
  - Single-pass 128-bit vectorized `Bf16ProjectionWideKernel` for DFlash-2 dynamic convolutions (reads the 221 MB BF16 convolution weights once instead of 4x at `rows = 16`).
  - Recalibrated `draft_verify::kCosts` (`82.2–85.2 ms`) for `DRAFT_MAX=15` with `ADAPTIVE=1`.

## Known Limitations

- Single-session serving (`--sessions 1`) and 32,768-token context cap (`--muse-ctx 32768`) are inherited from the upstream GGUF extension.
- `--muse-w4a8` and `--muse-prefill-mmq` target the official Muse Glimmer 1.5 uniform `Q4_K` GGUF and slightly alter floating-point rounding relative to the FP32 reference (verified `+0.00049` NLL on 1,900 tokens).
- Vision (`mmproj-Muse-Glimmer-1.5-30B-INT4.gguf`) is enabled in the build flags (`-DMUSE_GLIMMER_GGUF_IMAGE_INPUT=ON`), though all benchmarks in `results/` are text-only.
