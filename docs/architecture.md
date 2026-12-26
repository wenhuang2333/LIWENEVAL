# LIWENEVAL Architecture

LIWENEVAL is a pure MoonBit **five-layer deterministic verification, MCP chaos, and statistical regression gate** organized as a two-module MoonBit workspace (`moon.work`).

## Modules

1. **`zhanshishan/liweneval`** (zero third-party dependencies — depends solely on `moonbitlang/core`, passes `native`, `wasm`, `wasm-gc`, and `js` with `--deny-warn`):
   - `src/core/trace` — Canonical Trace IR (`schema_version: 1`), O(1) `TraceIndex`, `ValueInterner`, RFC 8785 JCS canonicalization, `fnv1a_64`, `siphash_2_4`, secret/UUID redaction, Patience Trace Diff (`moonbitlang/core/diff`), and 6 format importers (`NativeIr`, `OpenAiResponses`, `AnthropicMessages`, `McpJsonRpcLog`, `MariaJsonl`, `OtelGenAi`).
   - `src/core/expr` — RFC 9535 JSONPath subset (fields, negative indices, slices, wildcards, descendants, union selectors), linear-time O(n·m) ReDoS-proof Thompson NFA regex engine (`(?i)`, `{m,n}`, `\d/\D/\w/\W/\s/\S`), and DP path Glob matcher (`*`, `**`, `?`, `[a-z]`).
   - `src/core/ltlf` — FO-LTLf+P compiler (Lexer, Pratt parser, `let` macros with cycle detection `E106`, duplicate detection `E105`, safe-range polarity checker `E201`/`E202`/`E205`, lint warnings `W301`–`W305`, source-excerpt formatter), value-interned memoized evaluator, recursive proof trees with `NearMiss` attribution, and RV-LTLf three-valued `OnlineMonitor`.
   - `src/core/graders` — Zero-dependency JSON Schema subset validator (`type`, `required`, `properties`, `additionalProperties`, `items`, `minItems`, `maxItems`, `minimum`, `exclusiveMinimum`, `maximum`, `exclusiveMaximum`, `minLength`, `maxLength`, `pattern`, `enum`, `const`, `allOf`, `anyOf`, `oneOf`), `grade_tool_contracts`, `grade_anti_fabrication`, `grade_loop_thrashing`, and `grade_budget`.
   - `src/core/stats` — Pure MoonBit special functions (`ln_gamma`, Cody `erfc`/`erf`/`normal_cdf`, Acklam+Halley `normal_inv_cdf`, Lentz `betainc_reg`), `SplitMix64`, `Xoshiro256++`, unbiased `pass@k`, UMVUE & plug-in `pass^k`, analytic cluster SE/ICC/DEFF, Cluster BCa Bootstrap with degenerate fallback, Wilson & Clopper-Pearson CIs, exact/MC paired permutation test, Exact/Mid-p/CC McNemar, BH FDR, Holm FWER, MDE, `tasks_needed_for_margin`, TOST equivalence, and Pareto regression gate.
   - `src/mcp/chaos` — Deterministic MCP JSON-RPC 2.0 session state machine, order-independent path-hashed fault scheduling, 12 `FaultAction` variants, 5 built-in presets, and `apply_fault_to_output`.
   - `src/ports` — Injectable `pub(open) trait` boundaries (`McpTransport`, `LlmProvider`, `SchemaValidator`, `TokenCounter`, `CassetteStore`).
   - `src/platform` — MoonBit `virtual(has_default: true)` platform package (pure in-memory default for `wasm`/`wasm-gc`/`js` and unit tests).
   - `src/testing` — Embedded `moon test` SDK (`assert_ltlf`, `assert_budget`, `assert_no_loop`, `MockMcpHarness`, `StreamingGuardrail`, `TraceBuilder`).
   - `src/report` — Pure renderers for ANSI, Markdown, JSON, JUnit XML, SARIF 2.1.0, and self-contained offline HTML (with strict XML and `<script>` `\u003c`/`\u003e` escaping).
   - `src/runner` — Deterministic matrix expansion (`MatrixSpec` -> `MatrixCase`) and `BudgetBreaker`.
   - `src/cli` & `src/cmd/liweneval` — Pure `core/argparse` CLI (`verify`, `check-spec`, `diff`, `compare`, `chaos`, `run`, `report`).
   - `src/ffi/wasm` — `foreign_library` exporting 6 `#export_name` JSON-envelope functions (`use-js-builtin-string` on `wasm-gc`, ESM fallback on `js`).
2. **`zhanshishan/liweneval_adapters`** (native companion module overriding `platform` with `moonbitlang/x/fs` and `core/env` for real disk I/O in `liweneval_full`).

## Dependency Invariants

- Pure core packages (`core/*`, `mcp/chaos`, `ports`, `platform`, `report`, `testing`, `ffi/wasm`) never import external `mooncakes.io` packages.
- `core/*` and `mcp/chaos` never depend on `platform` — all time, seeds, and inputs are explicit parameters.
- `platform` is strictly separated from `ports`: `virtual` packages handle compile-target OS capabilities, while `pub(open) trait` ports allow multiple mock/real instances within the same `moon test` run.
