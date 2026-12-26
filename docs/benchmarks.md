# Benchmarks

Measured on macOS (`arm64`) with MoonBit `0.1.20261126` (`--release`), Python `3.12`, and Node `v24.15.0` on `2026-12-26`.

## `moon bench --release` (Pure In-Memory Kernel)

| Benchmark | Mean ± σ | Range (min … max) |
| --- | ---: | --- |
| FO-LTLf+P rule evaluation (`safe_edit_after_read`, 4-step trace, `$p` + `@call.path` + `before`) | **2.91 µs ± 3.39 ns** | 2.90 µs … 2.91 µs |
| Cluster BCa Bootstrap ($M=50, B=500$, deterministic `Xoshiro256++`) | **100.74 µs ± 184.82 ns** | 100.52 µs … 101.07 µs |

## Cross-Language Comparison (`python3 scripts/bench_vs_python.py`)

| ID | Workload | MoonBit | Python 3.12 | Notes |
| --- | --- | ---: | ---: | --- |
| **B1** | 1,000 × 50-step FO-LTLf+P verification | **105.18 ms** (full CLI incl. disk I/O, JSON decode, `TraceIndex`, eval, JSON output) | 4.42 ms (in-memory hand-coded dict loop, no JSON/CLI) | ~9,500 traces/sec end-to-end CLI |
| **B2** | Cluster BCa Bootstrap ($M=500, B=5,000$) | **8.75 ms** (full CLI incl. process launch) | 266.84 ms | **30.48× faster** |
| **B3** | ReDoS regex `^(a+)+b$` | **6.40 ms** (JS NFA on **1,000** `'a'`s) | 299.60 ms (Python `re` on just **24** `'a'`s) | Strictly $O(n \cdot m)$, immune to exponential backtracking |
| **B5** | Wasm-GC release bundle (`--release --strip`) | **283,629 B raw / 117,885 B gzipped** | N/A | Under 122,880 B (120 KB) budget |

Reproduce:

```bash
moon bench --release
bash scripts/build_web.sh
python3 scripts/bench_vs_python.py --binary _build/native/release/build/zhanshishan/liweneval_adapters/cmd/liweneval_full/liweneval_full.exe
```
