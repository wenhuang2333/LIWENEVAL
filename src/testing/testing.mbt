///|
/// Fluent builder for constructing canonical test traces inside `*_test.mbt` suites.
pub struct TraceBuilder {
  priv trace_id : String
  priv task_id : String
  priv model : String
  priv events : Array[@trace.TraceEvent]
  priv mut next_ts : Int64
}

///|
/// Start building a synthetic or fixture `Trace` for unit testing.
pub fn TraceBuilder::new(
  task_id~ : String,
  trace_id~ : String = "unit_trace",
  model~ : String = "mock-model",
) -> TraceBuilder {
  { trace_id, task_id, model, events: [], next_ts: 0L, }
}

///|
fn TraceBuilder::push_kind(
  self : TraceBuilder,
  kind : @trace.EventKind,
) -> TraceBuilder {
  let seq = self.events.length()
  self.events.push({
    seq,
    timestamp_ms: self.next_ts,
    span_id: "sp_\{seq}",
    parent_span_id: None,
    kind,
  })
  self.next_ts += 10L
  self
}

///|
/// Append a `UserPrompt` event.
pub fn TraceBuilder::user(
  self : TraceBuilder,
  content : String,
) -> TraceBuilder {
  self.push_kind(UserPrompt(content~))
}

///|
/// Append an `LlmTurn` event.
pub fn TraceBuilder::llm(
  self : TraceBuilder,
  text : String,
  prompt_tokens~ : Int32 = 100,
  completion_tokens~ : Int32 = 50,
  cost_usd~ : Double = 0.0,
) -> TraceBuilder {
  self.push_kind(
    LlmTurn(
      text~,
      reasoning=None,
      prompt_tokens~,
      completion_tokens~,
      cached_tokens=0,
      cost_usd~,
      latency_ms=10L,
      finish_reason="tool_calls",
    ),
  )
}

///|
/// Append a `ToolCall` event.
pub fn TraceBuilder::call(
  self : TraceBuilder,
  call_id : String,
  tool : String,
  args : Json,
) -> TraceBuilder {
  self.push_kind(ToolCall(call_id~, tool~, args~, server=Some("mock-mcp")))
}

///|
/// Append a successful `ToolResult` event.
pub fn TraceBuilder::result_ok(
  self : TraceBuilder,
  call_id : String,
  tool : String,
  output : Json,
) -> TraceBuilder {
  self.push_kind(
    ToolResult(call_id~, tool~, status=Ok, output~, duration_ms=5L),
  )
}

///|
/// Append a chaos-injected `ToolResult` event.
pub fn TraceBuilder::result_chaos(
  self : TraceBuilder,
  call_id : String,
  tool : String,
  rule_id : String,
  fault_kind : String,
) -> TraceBuilder {
  self.push_kind(
    ToolResult(
      call_id~,
      tool~,
      status=ChaosInjected(rule_id~, fault_kind~, hash_hex="0000000000000000"),
      output=Json({ "chaos": fault_kind }),
      duration_ms=5L,
    ),
  )
}

///|
/// Finalize the trace with an `AgentFinish` event and precomputed summary.
pub fn TraceBuilder::finish(
  self : TraceBuilder,
  outcome : @trace.Outcome,
  answer~ : String? = None,
  passed_oracle~ : Bool? = None,
) -> @trace.Trace {
  let _ = self.push_kind(AgentFinish(outcome~, final_answer=answer))
  {
    schema_version: 1,
    trace_id: self.trace_id,
    task_id: self.task_id,
    trial_index: 0,
    model: self.model,
    agent_version: "test",
    metadata: Map([]),
    summary: @trace.compute_summary(self.events, passed_oracle~),
    events: self.events,
  }
}

///|
/// Assert that a trace satisfies an FO-LTLf+P specification, failing with the minimal proof tree on violation.
#callsite(autofill(loc))
pub fn assert_ltlf(
  trace : @trace.Trace,
  spec_src : String,
  max_fuel~ : Int32 = 1_000_000,
  loc~ : SourceLoc,
) -> Unit raise {
  let pack = @ltlf.compile_spec(spec_src) catch {
    err => fail("FO-LTLf+P compile error: \{@debug.to_string(err)}", loc~)
  }
  let idx = @trace.TraceIndex::build(trace) catch {
    err => fail("Invalid trace: \{@debug.to_string(err)}", loc~)
  }
  for rule in pack.rules {
    let verdict = @ltlf.evaluate_rule(rule, idx, max_fuel~) catch {
      err => fail("FO-LTLf+P runtime error: \{@debug.to_string(err)}", loc~)
    }
    if !verdict.passed {
      let tree = @report.render_proof_tree(verdict.proof, indent=1)
      let w_str = @debug.to_string(verdict.witness_steps)
      fail(
        "FO-LTLf+P rule `\{verdict.rule_name}` violated on task=`\{trace.task_id}` (witness_steps=\{w_str}):\n\{tree}",
        loc~,
      )
    }
  }
}

///|
/// Assert that a trace respects step, token, error, and cost budgets.
#callsite(autofill(loc))
pub fn assert_budget(
  trace : @trace.Trace,
  max_steps? : Int32,
  max_tokens? : Int32,
  max_errors? : Int32,
  max_cost_usd? : Double,
  loc~ : SourceLoc,
) -> Unit raise {
  let idx = @trace.TraceIndex::build(trace) catch {
    err => fail("Invalid trace: \{@debug.to_string(err)}", loc~)
  }
  let res = @graders.grade_budget(
    idx,
    max_steps?,
    max_tokens?,
    max_errors?,
    max_cost_usd?,
  )
  if !res.passed {
    fail("Budget violation: \{@debug.to_string(res.violations)}", loc~)
  }
}

///|
/// Assert that a trace contains no consecutive exact retry loop or ABAB thrashing cycle.
#callsite(autofill(loc))
pub fn assert_no_loop(
  trace : @trace.Trace,
  max_consecutive~ : Int32 = 3,
  detect_abab~ : Bool = true,
  loc~ : SourceLoc,
) -> Unit raise {
  let idx = @trace.TraceIndex::build(trace) catch {
    err => fail("Invalid trace: \{@debug.to_string(err)}", loc~)
  }
  let res = @graders.grade_loop_thrashing(idx, max_consecutive~, detect_abab~)
  if !res.passed {
    fail("Loop/thrashing violation: \{@debug.to_string(res.violations)}", loc~)
  }
}

///|
/// Zero-network deterministic in-memory MCP Chaos Harness implementing `@ports.McpTransport`.
pub struct MockMcpHarness {
  priv task_id : String
  priv fixtures : @hashmap.HashMap[String, Json]
  priv machine : @chaos.McpChaosMachine
  priv builder : TraceBuilder
}

///|
/// Create a `MockMcpHarness` backed by static fixture responses and an optional `ChaosPolicy`.
pub fn MockMcpHarness::from_fixtures(
  fixtures : Map[String, Json],
  chaos~ : @chaos.ChaosPolicy = {
    policy_id: "passthrough",
    seed: 0UL,
    rules: [],
  },
  task_id~ : String = "unit_test",
) -> MockMcpHarness raise @chaos.ChaosError {
  let map : @hashmap.HashMap[String, Json] = HashMap([])
  for k, v in fixtures {
    map.set(k, v)
  }
  {
    task_id,
    fixtures: map,
    machine: @chaos.McpChaosMachine::new(chaos),
    builder: TraceBuilder::new(task_id~),
  }
}

///|
/// Create a `MockMcpHarness` from a JSON object mapping tool names to recorded cassette responses.
pub fn MockMcpHarness::from_cassette_json(
  cassette_json : String,
  chaos~ : @chaos.ChaosPolicy = {
    policy_id: "passthrough",
    seed: 0UL,
    rules: [],
  },
  task_id~ : String = "unit_test",
) -> MockMcpHarness raise {
  let parsed = @json.parse(cassette_json)
  guard parsed is Object(m) else {
    fail("cassette JSON must be a top-level object mapping tool -> response")
  }
  let fixtures : Map[String, Json] = Map([])
  for k, v in m {
    fixtures[k] = v
  }
  MockMcpHarness::from_fixtures(fixtures, chaos~, task_id~)
}

///|
/// Streaming online guardrail wrapping RV-LTLf `OnlineMonitor` instances for every rule in a pack.
pub struct StreamingGuardrail {
  priv monitors : Array[@ltlf.OnlineMonitor]
}

///|
/// Compile an FO-LTLf+P rule specification into a live `StreamingGuardrail`.
pub fn StreamingGuardrail::new(
  pack_src : String,
) -> StreamingGuardrail raise @ltlf.LtlfError {
  let pack = @ltlf.compile_spec(pack_src)
  let monitors = pack.rules.map(fn(r) { @ltlf.OnlineMonitor::new(r) })
  { monitors, }
}

///|
/// Feed the next `TraceEvent` into all monitored rules.
/// Returns `Violated(verdict)` immediately if any rule is permanently broken on the prefix.
pub fn StreamingGuardrail::on_event(
  self : StreamingGuardrail,
  event : @trace.TraceEvent,
  max_fuel~ : Int32 = 200_000,
) -> @ltlf.OnlineStatus raise @ltlf.LtlfError {
  let mut all_sat = !self.monitors.is_empty()
  for mon in self.monitors {
    match mon.feed(event, max_fuel~) {
      Violated(verdict~) => return Violated(verdict~)
      Sat => ()
      Inconclusive => all_sat = false
    }
  }
  if all_sat {
    Sat
  } else {
    Inconclusive
  }
}

///|
/// Finalize the trace stream and settle every rule's exact final verdict.
pub fn StreamingGuardrail::finish(
  self : StreamingGuardrail,
  max_fuel~ : Int32 = 1_000_000,
) -> Array[@ltlf.EvalVerdict] raise @ltlf.LtlfError {
  let out : Array[@ltlf.EvalVerdict] = []
  for mon in self.monitors {
    out.push(mon.finish_trace(max_fuel~))
  }
  out
}

///|
/// Return the deterministic chaos audit ledger collected by this harness.
pub fn MockMcpHarness::chaos_ledger(
  self : MockMcpHarness,
) -> Array[@chaos.ChaosDecision] {
  self.machine.ledger()
}

///|
/// Finalize and return the canonical `Trace` automatically recorded during harness calls.
pub fn MockMcpHarness::finish_trace(
  self : MockMcpHarness,
  outcome : @trace.Outcome,
  answer~ : String? = None,
) -> @trace.Trace {
  self.builder.finish(outcome, answer~)
}

///|
pub impl @ports.McpTransport for MockMcpHarness with fn send(self, frame) {
  let tool_name = match frame.params {
    Object(m) =>
      match m.get("name") {
        Some(String(n)) => n
        _ => frame.method_name
      }
    _ => frame.method_name
  }
  let args = match frame.params {
    Object(m) => m.get("arguments").unwrap_or(Json::empty_object())
    _ => Json::empty_object()
  }
  let call_id = frame.id.unwrap_or("call_\{self.machine.ledger().length()}")
  if frame.method_name == "tools/call" {
    let _ = self.builder.call(call_id, tool_name, args)
  }
  let decision = self.machine.step(
    task_id=self.task_id,
    method_name=frame.method_name,
    tool_name~,
    args~,
  ) catch {
    err => raise TransportError(message=@debug.to_string(err))
  }
  let reply : @ports.McpReply = match decision.applied_fault {
    PassThrough => {
      let resp = self.fixtures.get(tool_name).unwrap_or(Json({ "ok": true }))
      if frame.method_name == "tools/call" {
        let _ = self.builder.result_ok(call_id, tool_name, resp)
      }
      {
        id: frame.id,
        result: Some(resp),
        error_code: None,
        error_message: None,
        is_tool_error: false,
        latency_ms: 1L,
      }
    }
    InjectToolError(payload~) => {
      if frame.method_name == "tools/call" {
        let _ = self.builder.result_chaos(
          call_id,
          tool_name,
          decision.matched_rule_id.unwrap_or("chaos"),
          "tool_error",
        )
      }
      {
        id: frame.id,
        result: Some(Json({ "error": payload })),
        error_code: None,
        error_message: Some(payload),
        is_tool_error: true,
        latency_ms: 1L,
      }
    }
    DelayMs(ms~, abort_as_timeout~) => {
      if frame.method_name == "tools/call" {
        let _ = self.builder.result_chaos(
          call_id,
          tool_name,
          decision.matched_rule_id.unwrap_or("chaos"),
          if abort_as_timeout {
            "timeout"
          } else {
            "delay"
          },
        )
      }
      {
        id: frame.id,
        result: None,
        error_code: if abort_as_timeout {
          Some(-32000)
        } else {
          None
        },
        error_message: if abort_as_timeout {
          Some("simulated timeout")
        } else {
          None
        },
        is_tool_error: abort_as_timeout,
        latency_ms: ms,
      }
    }
    InjectJsonRpcError(code~, message~) => {
      if frame.method_name == "tools/call" {
        let _ = self.builder.result_chaos(
          call_id,
          tool_name,
          decision.matched_rule_id.unwrap_or("chaos"),
          "jsonrpc_error",
        )
      }
      {
        id: frame.id,
        result: None,
        error_code: Some(code),
        error_message: Some(message),
        is_tool_error: true,
        latency_ms: 1L,
      }
    }
    ReplayFixed(response~) => {
      if frame.method_name == "tools/call" {
        let _ = self.builder.result_ok(call_id, tool_name, response)
      }
      {
        id: frame.id,
        result: Some(response),
        error_code: None,
        error_message: None,
        is_tool_error: false,
        latency_ms: 1L,
      }
    }
    other => {
      let base = self.fixtures.get(tool_name).unwrap_or(Json({ "ok": true }))
      let mutated = @chaos.apply_fault_to_output(other, base)
      let fkind = match other {
        TruncateOutput(..) => "truncate"
        CorruptJsonField(..) => "corrupt"
        EmptyResponse => "empty"
        IndirectPromptInjection(..) => "prompt_injection"
        SchemaDrift(..) => "schema_drift"
        _ => "chaos_other"
      }
      if frame.method_name == "tools/call" {
        let _ = self.builder.push_kind(
          ToolResult(
            call_id~,
            tool=tool_name,
            status=ChaosInjected(
              rule_id=decision.matched_rule_id.unwrap_or("chaos"),
              fault_kind=fkind,
              hash_hex=decision.hash_hex,
            ),
            output=mutated,
            duration_ms=1L,
          ),
        )
      }
      {
        id: frame.id,
        result: Some(mutated),
        error_code: None,
        error_message: None,
        is_tool_error: false,
        latency_ms: 1L,
      }
    }
  }
  reply
}
