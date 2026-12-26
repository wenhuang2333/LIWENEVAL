# Changelog

## [0.1.1] - 2026-12-26

### Fixed
- Fixed `moon.mod` `repository` metadata URL to `https://github.com/wenhuang2333/LIWENEVAL`.

## [0.1.0] - 2026-12-26

### Added
- Zero-dependency pure MoonBit core (`zhanshishan/liweneval`) passing all 4 backends (`native`, `wasm`, `wasm-gc`, `js`) with `--deny-warn`.
- `core/trace`: Canonical Trace IR, O(1) `TraceIndex`, `ValueInterner`, RFC 8785 JCS canonicalization, `fnv1a_64`, `siphash_2_4`, secret/UUID-preserving redaction (`RedactionConfig`, `canonicalize_trace`), Patience semantic trace diff, and all 6 format importers (`NativeIr`, `OpenAiResponses`, `AnthropicMessages`, `McpJsonRpcLog`, `MariaJsonl`, `OtelGenAi`).
- `core/expr`: RFC 9535 JSONPath subset (slices, descendants `..*`, union selectors), linear-time O(n·m) ReDoS-proof Thompson NFA regex engine (`(?i)`, `{m,n}`, `\d/\D/\w/\W/\s/\S`), and DP path Glob matcher (`*`, `**`, `?`, `[a-z]`).
- `core/ltlf`: FO-LTLf+P lexer, Pratt parser, `let` macro expansion (`E105`/`E106`), `repeat_tool`, `in [...]`, Levenshtein keyword suggestions (`E103`), safe-range polarity checker (`E201`/`E202`/`E205`), lint warnings (`W301`–`W305`), source-excerpt formatter, memoized evaluator with `DomainLimitExceeded` guard, recursive proof trees with `NearMiss` attribution and `explain_pass`, and enhanced RV-LTLf `OnlineMonitor`.
- `core/graders`: Complete JSON Schema subset validator (`additionalProperties`, `exclusiveMinimum`/`Maximum`, `minItems`/`maxItems`, `allOf`/`anyOf`/`oneOf`), `grade_tool_contracts`, `grade_anti_fabrication`, `grade_loop_thrashing`, and `grade_budget`.
- `core/stats`: Pure MoonBit special functions, `Xoshiro256++`, unbiased `pass@k` & UMVUE/plug-in `pass^k` (single + cluster), analytic cluster SE/ICC/DEFF, Cluster BCa Bootstrap with degenerate fallback, Wilson & Clopper-Pearson CIs, exact/MC paired permutation, Exact/Mid-p/CC McNemar, BH FDR, Holm FWER, MDE, `tasks_needed_for_margin`, TOST equivalence, and Pareto gate.
- `mcp/chaos`: Deterministic MCP JSON-RPC 2.0 session state machine, order-independent path-hashed scheduling, 5 built-in presets, and `apply_fault_to_output`.
- `testing`: Zero-cost `moon test` SDK (`assert_ltlf`, `assert_budget`, `assert_no_loop`, `MockMcpHarness`, `from_cassette_json`, `StreamingGuardrail`, `TraceBuilder`).
- `report`: ANSI, Markdown, JSON, JUnit XML, SARIF 2.1.0, and self-contained HTML reports for verdicts, trace diffs, and statistical comparisons with `\u003c`/`\u003e` escaping inside `<script type="application/json">` blocks.
- `cli`: Full `core/argparse` CLI (`verify`, `check-spec`, `diff`, `compare`, `chaos`, `run`, `report`) honoring `--seed`, rejecting unknown `--profile`, multi-trace JSONL verification, and built-in policy presets.
- `ffi/wasm` & `web/`: 6 `#export_name` JSON-envelope exports (`117.9 KB` gzipped Wasm-GC + ESM JS fallback) and upgraded 4-tab browser diagnostic studio with timeline highlights, proof trees, SVG CI bar, 5 chaos presets with order-invariance checker, and visual Patience Trace Diff.
- Full test suite: 49 MoonBit tests across all 4 targets (including all 18 QuickCheck properties), `scripts/verify_stats.py` (`scipy.special` differential oracle + H0 Type-I & UMVUE bias calibrations), `scripts/verify_corpus.py` (257-file `Test/` corpus), and `scripts/bench_vs_python.py`.

### Fixed
- Fixed `scripts/build_web.sh` artifact copy path (`_build/<target>/release/build/<module>/ffi/wasm/...`).
- Fixed `cli compare` ignoring `--seed` and `cli chaos` ignoring `--seed` / silently falling back on unknown `--profile`.
- Fixed `report` HTML `<script type="application/json">` raw `<`/`>` embedding by escaping as `\u003c`/`\u003e`.
- Fixed `BuiltinSchemaValidator` missing `additionalProperties`, `exclusiveMinimum`/`Maximum`, `minItems`/`maxItems`, and `allOf`/`anyOf`/`oneOf`.
- Aligned module owner to `zhanshishan/liweneval` and repository URL to `https://github.com/wenhuang2333/LIWENEVAL` for `mooncakes.io` publication.
