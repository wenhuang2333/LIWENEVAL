# LIWENEVAL

English | [简体中文](README.zh-CN.md)

**Pure MoonBit deterministic AI Agent trajectory verification (`FO-LTLf+P`), MCP protocol chaos state machine, and cluster-aware statistical regression gate.**

- **Package**: `zhanshishan/liweneval` on `mooncakes.io` · **Repository**: [wenhuang2333/LIWENEVAL](https://github.com/wenhuang2333/LIWENEVAL)
- **Zero external dependencies** in the main module — depends solely on `moonbitlang/core`.
- **4-Backend Exact**: `native`, `wasm`, `wasm-gc`, and `js` all pass `moon check --target all --deny-warn` and `moon test --target all --deny-warn` (49 tests incl. all 18 QuickCheck algebraic & invariant properties).
- **Zero-Cost `moon test` SDK**: Write deterministic Agent trajectory, MCP chaos, and RV-LTLf streaming guardrail tests directly in `*_test.mbt` with \$0 API cost.
- **Zero-Install Wasm-GC Diagnostic Studio**: `117.9 KB` gzipped Wasm-GC (`use-js-builtin-string`, budget `120 KB`) with automatic ESM JS fallback.

## Workspace Layout

- `src/core/trace` — Canonical Trace IR, O(1) `TraceIndex`, `ValueInterner`, RFC 8785 JCS, `fnv1a_64`, `siphash_2_4`, secret/UUID redaction, Patience Trace Diff (`moonbitlang/core/diff`), and 6 format importers (`NativeIr`, `OpenAiResponses`, `AnthropicMessages`, `McpJsonRpcLog`, `MariaJsonl`, `OtelGenAi`).
- `src/core/expr` — RFC 9535 JSONPath subset (slices, descendants, wildcards, union selectors), linear-time O(n·m) ReDoS-proof Thompson NFA regex (`(?i)`, `{m,n}`, `\d/\D/\w/\W/\s/\S`), and DP path Glob matcher (`*`, `**`, `?`, `[a-z]`).
- `src/core/ltlf` — FO-LTLf+P Lexer, Pratt Parser, `let` macros (`E105`/`E106`), safe-range polarity checker (`E201`/`E202`/`E205`), lints (`W301`–`W305`), source-excerpt formatter, memoized evaluator, recursive proof trees with `NearMiss` attribution, and RV-LTLf three-valued `OnlineMonitor`.
- `src/core/graders` — Zero-dep JSON Schema subset validator (`additionalProperties`, `exclusiveMinimum`/`Maximum`, `minItems`/`maxItems`, `allOf`/`anyOf`/`oneOf`), `grade_tool_contracts`, `grade_anti_fabrication`, `grade_loop_thrashing`, and `grade_budget`.
- `src/core/stats` — Pure MoonBit special functions (`ln_gamma`, Cody `erfc`/`erf`/`normal_cdf`, Acklam+Halley `normal_inv_cdf`, Lentz `betainc_reg`), `Xoshiro256++`, unbiased `pass@k`, UMVUE & plug-in `pass^k`, analytic cluster SE/ICC/DEFF, Cluster BCa Bootstrap with degenerate fallback, Wilson & Clopper-Pearson CIs, exact/MC permutation, Exact/Mid-p/CC McNemar, BH FDR, Holm FWER, MDE, `tasks_needed_for_margin`, TOST equivalence, and Pareto gate.
- `src/mcp/chaos` — Deterministic MCP JSON-RPC 2.0 session state machine, order-independent path-hashed fault scheduling, 5 built-in presets, and `apply_fault_to_output`.
- `src/platform` — MoonBit `virtual(has_default: true)` platform interface (pure in-memory default; overridden on native by `adapters/src/native_sys`).
- `src/ports` — Injectable domain traits (`McpTransport`, `LlmProvider`, `SchemaValidator`, `TokenCounter`, `CassetteStore`).
- `src/testing` — Embedded `moon test` SDK (`assert_ltlf`, `assert_budget`, `assert_no_loop`, `MockMcpHarness`, `from_cassette_json`, `StreamingGuardrail`, `TraceBuilder`).
- `src/report` / `src/runner` / `src/cli` / `src/cmd/liweneval` — Multi-format reports (ANSI/MD/JSON/JUnit/SARIF/HTML with strict XML & `<script>` escaping), matrix runner, and `core/argparse` CLI (`verify`, `check-spec`, `diff`, `compare`, `chaos`, `run`, `report`).
- `src/ffi/wasm` & `web/` — Foreign-library Wasm-GC/JS bridge (6 `#export_name` JSON-envelope exports) and interactive 4-tab browser diagnostic studio.
- `adapters/` — Workspace companion module (`zhanshishan/liweneval_adapters`) overriding `platform` with real host filesystem (`moonbitlang/x/fs`) for `liweneval_full`.
- `docs/` — [Architecture](docs/architecture.md), [FO-LTLf+P Spec](docs/ltlf-spec.md), [Statistical Methodology](docs/stats-methodology.md), [Benchmarks](docs/benchmarks.md), and [Limitations](docs/limitations.md).

## Quick Verification

```bash
bash scripts/check_all.sh
```

Or run the native full CLI against fixture files:

```bash
./_build/native/release/build/zhanshishan/liweneval_adapters/cmd/liweneval_full/liweneval_full.exe \
  verify \
  --spec fixtures/policies/coding_agent_safety_v1.ltlf \
  --traces fixtures/traces/02_blind_edit_violation.json
```

## Key Verified Metrics

- **49 / 49** MoonBit tests passing across `native`, `wasm`, `wasm-gc`, and `js` (including all **18 QuickCheck properties**).
- **1,840 / 1,840** `verdict_matrix` cells exact pass/fail match; **52 / 52** semantic scenarios; **17 / 17** MCP chaos session ledgers; **29 / 29** Wasm-GC & JS FFI requests.
- **43 / 43** special function points match `scipy.special` within `1e-12`; **12 / 12** live CLI permutation tests exact to `0.0e+00`.
- **Clustered H0 Type-I Calibration (1,000 trials, M=50, R=5)**: task-cluster = **5.0%** vs naive i.i.d. = **16.0%**.
- **Cluster BCa Bootstrap (M=500, B=5,000)**: **8.75 ms** (MoonBit CLI) vs **266.84 ms** (Python 3.12) = **30.48× faster**.

## DeepSeek Harness Plugin (`LIWENEVAL-dsh`)

Embed LIWENEVAL directly inside [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) (`dsh >=0.2.2-rc.2 <0.3.0`) via the companion zero-build bundle [wenhuang2333/LIWENEVAL-dsh](https://github.com/wenhuang2333/LIWENEVAL-dsh):

```bash
# npm (recommended — lowercase package name)
dsh plugin --profile web add liweneval-dsh

# Or directly from GitHub
dsh plugin --profile web add github:wenhuang2333/LIWENEVAL-dsh
```

DSH Discover index source: `https://raw.githubusercontent.com/wenhuang2333/LIWENEVAL-dsh/market/index.json`

- **Live RV-LTLf Guardrail (`ctx.tools.guard()`)**: Automatically records DSH `session/event` into redacted Canonical Trace IR and performs non-mutating speculative pre-dispatch checks (`shadow` by default; hot-switch to `enforce` via `/eval-policy mode enforce`).
- **19-Export Prebuilt MoonBit ESM Kernel**: Adds stateful `monitor_{create,feed,probe,finish,destroy}`, 6-format trace import, secret/UUID canonicalization, all 4 deterministic graders + JSON Schema validator, full cluster stats & Pareto gate, 5 chaos presets + `apply_fault_to_output`, and 6-format XSS-escaped report rendering — zero external binaries or build scripts.
- **Tools, Slash Commands & Skill**: 7 model-facing `liweneval_*` tools, 8 zero-token `/eval-*` slash commands, static KV-cache-safe prompt guidance, bundled `liweneval-verify` skill, 2 DSH-native + 4 classic `.ltlf` policies, and an opt-in `liweneval-chaos-hook` (disabled by default).
