#!/usr/bin/env python3
"""
Quantitative performance benchmark comparing LIWENEVAL (Native & Wasm-GC/JS)
against pure Python 3.12 baseline across B1-B5 workloads from doc/08.
"""
import argparse
import gzip
import json
import math
import pathlib
import random
import re
import subprocess
import sys
import tempfile
import time


def build_trace(seq_len: int, trace_id: str) -> dict:
    events = []
    for i in range(seq_len):
        if i == 0:
            events.append({"seq": i, "timestamp_ms": "0", "span_id": f"s{i}", "kind": ["UserPrompt", {"content": "fix"}]})
        elif i % 4 == 1:
            events.append({"seq": i, "timestamp_ms": str(i * 10), "span_id": f"s{i}", "kind": ["ToolCall", {"call_id": f"c{i}", "tool": "read_file", "args": {"path": f"src/f{i % 5}.mbt"}}]})
        elif i % 4 == 2:
            events.append({"seq": i, "timestamp_ms": str(i * 10), "span_id": f"s{i}", "kind": ["ToolResult", {"call_id": f"c{i-1}", "tool": "read_file", "status": "Ok", "output": {"lines": 10}, "duration_ms": "5"}]})
        elif i % 4 == 3:
            events.append({"seq": i, "timestamp_ms": str(i * 10), "span_id": f"s{i}", "kind": ["ToolCall", {"call_id": f"c{i}", "tool": "edit_file", "args": {"path": f"src/f{(i-2) % 5}.mbt"}}]})
        else:
            events.append({"seq": i, "timestamp_ms": str(i * 10), "span_id": f"s{i}", "kind": ["ToolResult", {"call_id": f"c{i-1}", "tool": "edit_file", "status": "Ok", "output": {"applied": True}, "duration_ms": "5"}]})
    return {
        "schema_version": 1,
        "trace_id": trace_id,
        "task_id": "bench_task",
        "trial_index": 0,
        "model": "bench",
        "agent_version": "0.1.0",
        "metadata": {},
        "events": events,
        "summary": {
            "total_steps": seq_len,
            "total_llm_turns": 0,
            "total_tool_calls": sum(1 for e in events if isinstance(e["kind"], list) and e["kind"][0] == "ToolCall"),
            "total_tool_errors": 0,
            "total_chaos_faults": 0,
            "total_prompt_tokens": 0,
            "total_completion_tokens": 0,
            "total_tokens": 0,
            "total_cost_usd": 0.0,
            "total_latency_ms": "0",
        },
    }


def python_ltlf_check(traces: list[dict]) -> int:
    passed = 0
    for tr in traces:
        reads = set()
        call_map = {}
        ok = True
        for ev in tr["events"]:
            k, body = ev["kind"]
            if k == "ToolCall":
                call_map[body["call_id"]] = (body["tool"], body["args"].get("path"))
                if body["tool"] == "edit_file" and body["args"].get("path") not in reads:
                    ok = False
            elif k == "ToolResult" and body["tool"] == "read_file" and body["status"] == "Ok":
                info = call_map.get(body["call_id"])
                if info:
                    reads.add(info[1])
        if ok:
            passed += 1
    return passed


def python_cluster_bootstrap(deltas: list[float], resamples: int = 5000, seed: int = 42) -> float:
    rng = random.Random(seed)
    m = len(deltas)
    boots = []
    for _ in range(resamples):
        s = 0.0
        for _ in range(m):
            s += deltas[rng.randrange(m)]
        boots.append(s / m)
    boots.sort()
    return boots[int(0.5 * (len(boots) - 1))]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--binary", required=True)
    parser.add_argument("--wasm", default="web/dist/liweneval.wasm")
    parser.add_argument("--js-module", default="web/dist/liweneval.js")
    args = parser.parse_args()

    # B1: Batch FO-LTLf+P over 1,000 x 50-step traces (CLI JSONL end-to-end vs Python loop)
    traces = [build_trace(50, f"tr_{i}") for i in range(1000)]
    t0 = time.perf_counter()
    py_pass = python_ltlf_check(traces)
    py_b1_ms = (time.perf_counter() - t0) * 1000.0

    with tempfile.TemporaryDirectory() as td:
        tp = pathlib.Path(td) / "traces.jsonl"
        sp = pathlib.Path(td) / "spec.ltlf"
        tp.write_text("\n".join(json.dumps(t) for t in traces) + "\n")
        sp.write_text('rule safe_edit { always (call("edit_file", path: $p) -> before (result("read_file", @call.path == $p, status == "Ok"))) }\n')
        t0 = time.perf_counter()
        proc = subprocess.run([args.binary, "verify", "--spec", str(sp), "--traces", str(tp), "--output", "json"], capture_output=True, text=True, check=False)
        mb_b1_ms = (time.perf_counter() - t0) * 1000.0
        assert proc.returncode == 0, proc.stderr[:200]

    # B2: Cluster BCa Bootstrap M=500, B=5000
    deltas = [0.2 if i % 3 == 0 else (-0.1 if i % 5 == 0 else 0.0) for i in range(500)]
    t0 = time.perf_counter()
    python_cluster_bootstrap(deltas, 5000)
    py_b2_ms = (time.perf_counter() - t0) * 1000.0

    t0 = time.perf_counter()
    proc2 = subprocess.run([args.binary, "compare", "--deltas", json.dumps(deltas), "--bootstrap", "5000", "--seed", "42"], capture_output=True, text=True, check=False)
    mb_b2_ms = (time.perf_counter() - t0) * 1000.0
    assert proc2.returncode in (0, 1, 2), proc2.stderr[:200]

    # B3: ReDoS protection check on JS/NFA engine (^(a+)+b$ on 'a'*1000 vs Python re timeout avoidance)
    # Note: we do NOT run Python catastrophic backtracking > 26 chars; demonstrate 24 chars already explodes.
    evil_short = "a" * 24
    t0 = time.perf_counter()
    re.search(r"^(a+)+b$", evil_short)
    py_b3_short_ms = (time.perf_counter() - t0) * 1000.0

    mb_b3_ms = None
    if pathlib.Path(args.js_module).exists():
        js_mod = str(pathlib.Path(args.js_module).resolve())
        node_code = f"""
import * as eng from {json.dumps("file://" + js_mod)};
const t0 = performance.now();
const res = eng.liweneval_verify(JSON.stringify({{
  spec_src: 'rule r {{ never (call("x", s ~= "^(a+)+b$")) }}',
  trace: {{
    schema_version: 1, trace_id: "b3", task_id: "b3", trial_index: 0, model: "b", agent_version: "0", metadata: {{}},
    events: [{{ seq: 0, timestamp_ms: "0", span_id: "s0", kind: ["ToolCall", {{ call_id: "c0", tool: "x", args: {{ s: "a".repeat(1000) }} }}] }}],
    summary: {{ total_steps: 1, total_llm_turns: 0, total_tool_calls: 1, total_tool_errors: 0, total_chaos_faults: 0, total_prompt_tokens: 0, total_completion_tokens: 0, total_tokens: 0, total_cost_usd: 0, total_latency_ms: "0" }}
  }}
}}));
console.log((performance.now() - t0).toFixed(3) + " " + JSON.parse(res).ok);
"""
        np = subprocess.run(["node", "--input-type=module", "-e", node_code], capture_output=True, text=True, check=False)
        if np.returncode == 0:
            mb_b3_ms = float(np.stdout.strip().split()[0])

    # B5: Wasm-GC bundle size
    wasm_path = pathlib.Path(args.wasm)
    wasm_raw = wasm_path.stat().st_size if wasm_path.exists() else 0
    wasm_gz = len(gzip.compress(wasm_path.read_bytes())) if wasm_path.exists() else 0

    print("=== LIWENEVAL Benchmarks ===")
    print(f"B1 (1,000 x 50-step FO-LTLf+P, CLI incl. I/O & JSON): MoonBit={mb_b1_ms:.2f} ms | Python hand-coded={py_b1_ms:.2f} ms | passed={py_pass}")
    print(f"B2 (Cluster BCa M=500, B=5,000, CLI incl. process):    MoonBit={mb_b2_ms:.2f} ms | Python={py_b2_ms:.2f} ms | speedup={py_b2_ms/max(mb_b2_ms,0.01):.2f}x")
    print(f"B3 (ReDoS ^(a+)+b$): MoonBit JS NFA on 1,000 'a's={mb_b3_ms} ms | Python re on just 24 'a's={py_b3_short_ms:.2f} ms (exponential)")
    print(f"B5 (Wasm-GC bundle): raw={wasm_raw} B | gzip={wasm_gz} B (budget: 122,880 B)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
