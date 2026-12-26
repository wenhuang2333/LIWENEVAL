///|
fn ok_envelope(data : Json) -> String {
  let doc : Json = { "schema_version": 1, "ok": true, "data": data }
  doc.stringify()
}

///|
fn err_envelope(
  kind : String,
  message : String,
  diagnostics~ : Json = Json::array([]),
) -> String {
  let doc : Json = {
    "schema_version": 1,
    "ok": false,
    "error": { "kind": kind, "message": message, "diagnostics": diagnostics },
  }
  doc.stringify()
}

///|
/// Return engine version and supported capabilities as a versioned JSON envelope.
#export_name("liweneval_version")
pub fn wasm_version() -> String {
  let data : Json = {
    "engine_version": "0.1.0",
    "capabilities": [
      "fo-ltlf+p", "rv-ltlf", "mcp-chaos", "cluster-bca-stats", "patience-diff",
    ],
  }
  ok_envelope(data)
}

///|
/// Parse and statically polarity-check an FO-LTLf+P specification string.
#export_name("liweneval_check_spec")
pub fn wasm_check_spec(spec_src : String) -> String {
  try @ltlf.compile_spec(spec_src) catch {
    CompileError(diagnostics~) =>
      err_envelope(
        "CompileError",
        "FO-LTLf+P compilation failed",
        diagnostics=Json(diagnostics),
      )
    other => err_envelope("LtlfError", @debug.to_string(other))
  } noraise {
    pack => {
      let names = pack.rules.map(fn(r) { r.name })
      let data : Json = {
        "pack_name": pack.pack_name,
        "rule_count": pack.rules.length(),
        "rules": names,
        "warnings": pack.warnings,
      }
      ok_envelope(data)
    }
  }
}

///|
/// Evaluate an FO-LTLf+P specification against a canonical Trace IR JSON request.
#export_name("liweneval_verify")
pub fn wasm_verify(req_json : String) -> String {
  let root = @json.parse(req_json) catch {
    err => return err_envelope("InvalidJson", err.to_string())
  }
  guard root is Object(m) else {
    return err_envelope("InvalidRequest", "expected JSON object")
  }
  let spec_src = match m.get("spec_src") {
    Some(String(s)) => s
    _ =>
      return err_envelope("InvalidRequest", "missing string field 'spec_src'")
  }
  let trace_val = match m.get("trace") {
    Some(v) => v
    None =>
      return err_envelope("InvalidRequest", "missing object field 'trace'")
  }
  let tr : @trace.Trace = @json.from_json(trace_val) catch {
    err => return err_envelope("TraceDecodeError", err.to_string())
  }
  let idx = @trace.TraceIndex::build(tr) catch {
    err => return err_envelope("TraceError", @debug.to_string(err))
  }
  let pack = @ltlf.compile_spec(spec_src) catch {
    CompileError(diagnostics~) =>
      return err_envelope(
        "CompileError",
        "FO-LTLf+P compilation failed",
        diagnostics=Json(diagnostics),
      )
    other => return err_envelope("LtlfError", @debug.to_string(other))
  }
  let mut fuel = 500_000
  let mut explain_pass = false
  if m.get("options") is Some(Object(opts)) {
    if opts.get("fuel") is Some(Number(fv, ..)) && fv > 0.0 {
      fuel = fv.to_int()
    }
    if opts.get("explain_pass") is Some(True) {
      explain_pass = true
    }
  }
  let verdicts = @ltlf.evaluate_pack(pack, idx, max_fuel=fuel, explain_pass~) catch {
    err => return err_envelope("EvalError", @debug.to_string(err))
  }
  let data : Json = { "verdicts": verdicts }
  ok_envelope(data)
}

///|
/// Compute a Patience structural trace diff between `baseline` and `candidate` traces.
#export_name("liweneval_diff")
pub fn wasm_diff(req_json : String) -> String {
  let root = @json.parse(req_json) catch {
    err => return err_envelope("InvalidJson", err.to_string())
  }
  guard root is Object(m) else {
    return err_envelope("InvalidRequest", "expected JSON object")
  }
  let base_v = match m.get("baseline") {
    Some(v) => v
    None => return err_envelope("InvalidRequest", "missing 'baseline'")
  }
  let cand_v = match m.get("candidate") {
    Some(v) => v
    None => return err_envelope("InvalidRequest", "missing 'candidate'")
  }
  let base : @trace.Trace = @json.from_json(base_v) catch {
    err => return err_envelope("TraceDecodeError", err.to_string())
  }
  let cand : @trace.Trace = @json.from_json(cand_v) catch {
    err => return err_envelope("TraceDecodeError", err.to_string())
  }
  let d = @trace.diff_traces(base, cand)
  ok_envelope(Json(d))
}

///|
/// Run paired cluster BCa bootstrap + permutation test + MDE on task delta arrays.
#export_name("liweneval_compare_stats")
pub fn wasm_compare_stats(req_json : String) -> String {
  let root = @json.parse(req_json) catch {
    err => return err_envelope("InvalidJson", err.to_string())
  }
  guard root is Object(m) else {
    return err_envelope("InvalidRequest", "expected JSON object")
  }
  let deltas : Array[Double] = match m.get("task_deltas") {
    Some(v) =>
      @json.from_json(v) catch {
        err => return err_envelope("DecodeError", err.to_string())
      }
    None => return err_envelope("InvalidRequest", "missing 'task_deltas'")
  }
  let seed : UInt64 = match m.get("seed") {
    Some(Number(n, ..)) => n.to_uint64()
    Some(String(s)) => parse_seed_str(s).unwrap_or(42UL)
    _ => 42UL
  }
  let resamples : Int32 = match m.get("bootstrap_resamples") {
    Some(Number(n, ..)) => n.to_int()
    _ => 2000
  }
  let ci = @stats.cluster_bca_bootstrap_diff(deltas, resamples~, seed~) catch {
    err => return err_envelope("StatsError", @debug.to_string(err))
  }
  let p_val = @stats.paired_permutation_test(deltas, seed~) catch {
    err => return err_envelope("StatsError", @debug.to_string(err))
  }
  let mde = @stats.compute_mde(deltas) catch { _ => 0.0 }
  let data : Json = { "ci": ci, "p_value": p_val, "mde_80": mde }
  ok_envelope(data)
}

///|
fn parse_seed_str(s : String) -> UInt64? {
  let chars = s.trim().to_array()
  if chars.is_empty() {
    return None
  }
  let mut acc = 0UL
  for c in chars {
    if c < '0' || c > '9' {
      return None
    }
    acc = acc * 10UL + (c.to_int() - '0'.to_int()).to_uint64()
  }
  Some(acc)
}

///|
/// Simulate deterministic MCP chaos decisions over a batch of JSON-RPC tool calls.
#export_name("liweneval_chaos_simulate")
pub fn wasm_chaos_simulate(req_json : String) -> String {
  let root = @json.parse(req_json) catch {
    err => return err_envelope("InvalidJson", err.to_string())
  }
  guard root is Object(m) else {
    return err_envelope("InvalidRequest", "expected JSON object")
  }
  let policy : @chaos.ChaosPolicy = match m.get("policy") {
    Some(v) =>
      @json.from_json(v) catch {
        err => return err_envelope("DecodeError", err.to_string())
      }
    None => @chaos.preset_flaky_io()
  }
  let machine = @chaos.McpChaosMachine::new(policy) catch {
    err => return err_envelope("ChaosError", @debug.to_string(err))
  }
  if m.get("calls") is Some(Array(calls)) {
    for item in calls {
      if item is Object(cm) {
        let tid = match cm.get("task_id") {
          Some(String(s)) => s
          _ => "sim"
        }
        let meth = match cm.get("method") {
          Some(String(s)) => s
          _ => "tools/call"
        }
        let tool = match cm.get("tool") {
          Some(String(s)) => s
          _ => ""
        }
        let args = cm.get("args").unwrap_or(Json::empty_object())
        let _ = machine.step(
          task_id=tid,
          method_name=meth,
          tool_name=tool,
          args~,
        ) catch {
          err => return err_envelope("ChaosError", @debug.to_string(err))
        }
      }
    }
  }
  let data : Json = { "phase": machine.phase(), "ledger": machine.ledger() }
  ok_envelope(data)
}
