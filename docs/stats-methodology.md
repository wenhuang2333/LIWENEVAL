# Engineering Limitations & Threat Model

LIWENEVAL is explicit about what it does **not** claim to solve:

1. **Deterministic trajectory verification != subjective prose quality**: FO-LTLf+P and deterministic graders check behavioral invariants, tool schemas, recovery deadlines, resource budgets, and grounding against tool outputs. Open-ended prose quality should be scored externally (human labels or an LLM judge) and fed into `core/stats` for rigorous comparison.
2. **Finite traces only**: FO-LTLf+P targets finite agent session logs (typical $N \le 10{,}000$). Infinite-state $\omega$-regular model checking belongs in TLA+ tooling.
3. **Treewidth complexity bounds**: Evaluation scales with $O(M \cdot N \cdot D^w)$ where $w$ is simultaneous active free variables in a rule. Rules with $w \ge 4$ emit lint warning `W304`; runtime fuel (`max_fuel`) and binding limits (`MAX_BINDINGS = 100,000`) prevent browser hangs or OOM.
4. **Application-layer MCP chaos != kernel/network chaos**: `mcp/chaos` simulates JSON-RPC 2.0 errors, tool errors, latency/timeout signals, truncation, field corruption, schema drift, rate-limit bursts, and prompt-injection canaries. It does not inject TCP packet drops, DNS failures, or process OOM kills.
5. **Linear-time regex subset**: The Thompson NFA guarantees $O(n \cdot m)$ execution (ReDoS-proof) and intentionally omits PCRE backreferences (`\1`) and arbitrary lookarounds (`(?<=...)`).
6. **Small-sample statistical limits**: When $M < 10$ tasks with high variance, no statistical test can manufacture power. LIWENEVAL emits `WarnInconclusive` and reports `MDE_80` / `tasks_needed_for_margin` rather than fabricating significance.
