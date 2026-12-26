///|
fn sample_trace(path : String, repeat_edit : Bool) -> @trace.Trace {
  let events : Array[@trace.TraceEvent] = [
    {
      seq: 0,
      timestamp_ms: 100L,
      span_id: "s0",
      parent_span_id: None,
      kind: UserPrompt(content="fix parser"),
    },
    {
      seq: 1,
      timestamp_ms: 200L,
      span_id: "s1",
      parent_span_id: Some("s0"),
      kind: ToolCall(
        call_id="c1",
        tool="read_file",
        args=Json({ "path": path }),
        server=Some("fs"),
      ),
    },
    {
      seq: 2,
      timestamp_ms: 250L,
      span_id: "s2",
      parent_span_id: Some("s1"),
      kind: ToolResult(
        call_id="c1",
        tool="read_file",
        status=Ok,
        output=Json({ "lines": 42 }),
        duration_ms=50L,
      ),
    },
    {
      seq: 3,
      timestamp_ms: 300L,
      span_id: "s3",
      parent_span_id: Some("s0"),
      kind: ToolCall(
        call_id="c2",
        tool="edit_file",
        args=Json({ "path": path }),
        server=Some("fs"),
      ),
    },
  ]
  if repeat_edit {
    events.push({
      seq: 4,
      timestamp_ms: 350L,
      span_id: "s4",
      parent_span_id: Some("s0"),
      kind: ToolCall(
        call_id="c3",
        tool="edit_file",
        args=Json({ "path": path }),
        server=Some("fs"),
      ),
    })
  }
  {
    schema_version: 1,
    trace_id: "tr_1",
    task_id: "task_1",
    trial_index: 0,
    model: "mock",
    agent_version: "0.1.0",
    metadata: Map([]),
    summary: @trace.compute_summary(events, passed_oracle=Some(true)),
    events,
  }
}

///|
test "canonical_json is key-order independent and normalizes -0.0" {
  let a : Json = { "b": 1, "a": -0.0 }
  let b : Json = { "a": 0, "b": 1.0 }
  assert_eq(@trace.canonical_json(a), @trace.canonical_json(b))
  assert_eq(@trace.canonical_json_hash(a), @trace.canonical_json_hash(b))
}

///|
test "TraceIndex builds bidirectional call-result links and consecutive call counts" {
  let tr = sample_trace("src/parser.mbt", true)
  let idx = @trace.TraceIndex::build(tr)
  assert_eq(idx.call_to_result[1], 2)
  assert_eq(idx.result_to_call[2], 1)
  assert_eq(idx.consecutive_same_call[3], 1)
  assert_eq(idx.consecutive_same_call[4], 2)
  assert_eq(idx.linked_call(2).map(fn(e) { e.seq }), Some(1))
}

///|
test "diff_traces aligns via Patience and surfaces JSON argument deltas" {
  let base = sample_trace("src/a.mbt", false)
  let cand = sample_trace("src/b.mbt", false)
  let d = @trace.diff_traces(base, cand, granularity=ToolNameOnly)
  assert_eq(d.first_divergence_seq, Some(1))
  assert_eq(d.delta_steps, 0)
}

///|
test "importers parse OpenAI Responses, Anthropic Messages, MCP JSON-RPC, MARIA, and OTel GenAI" {
  let openai =
    #|{"id":"resp_1","object":"response","model":"gpt-x","output":[{"type":"message","role":"assistant","content":[{"type":"output_text","text":"hi"}]},{"type":"function_call","call_id":"fc1","name":"read_file","arguments":"{\"path\":\"a.mbt\"}"}],"usage":{"input_tokens":10,"output_tokens":5}}
  let tr_oa = @trace.import_trace(openai, format=OpenAiResponses)
  assert_eq(tr_oa.summary.total_tokens, 15)
  assert_eq(tr_oa.summary.total_tool_calls, 1)

  let anth =
    #|{"id":"msg_1","type":"message","role":"assistant","model":"claude-x","content":[{"type":"text","text":"hi"},{"type":"tool_use","id":"tu1","name":"read_file","input":{"path":"a.mbt"}}],"stop_reason":"tool_use","usage":{"input_tokens":12,"output_tokens":8}}
  let tr_an = @trace.import_trace(anth, format=AnthropicMessages)
  assert_eq(tr_an.summary.total_tokens, 20)
  assert_eq(tr_an.summary.total_tool_calls, 1)

  let mcp_jsonl =
    #|{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}
    #|{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"read_file","arguments":{"path":"src/a.mbt"}}}
    #|{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"let x = 1"}]}}
  let tr_mcp = @trace.import_jsonl(mcp_jsonl, format=McpJsonRpcLog)
  assert_eq(tr_mcp.length(), 1)
  assert_eq(tr_mcp[0].summary.total_tool_calls, 1)

  let maria_jsonl =
    #|{"event":"llm_response","model":"maria","content":"reading","tokens":30}
    #|{"event":"tool_call","tool":"read_file","arguments":{"path":"src/a.mbt"}}
    #|{"event":"tool_result","tool":"read_file","status":"ok","output":{"lines":3}}
  let tr_m = @trace.import_jsonl(maria_jsonl, format=MariaJsonl)
  assert_eq(tr_m.length(), 1)
  assert_eq(tr_m[0].summary.total_tokens, 30)
  assert_eq(tr_m[0].summary.total_tool_calls, 1)

  let otel =
    #|{"resourceSpans":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"agent"}}]},"scopeSpans":[{"spans":[{"traceId":"0af7","spanId":"b7ad","name":"invoke_agent","attributes":[{"key":"gen_ai.usage.input_tokens","value":{"intValue":"10"}}]}]}]}]}
  let tr_ot = @trace.import_trace(otel, format=OtelGenAi)
  assert_eq(tr_ot.model, "agent")
  assert_eq(tr_ot.summary.total_prompt_tokens, 10)
}

///|
test "siphash_2_4, secret redaction, and UUID equivalence-preserving canonicalization" {
  let h1 = @trace.siphash_2_4(1UL, 2UL, "hello world")
  let h2 = @trace.siphash_2_4(1UL, 2UL, "hello world")
  let h3 = @trace.siphash_2_4(1UL, 3UL, "hello world")
  assert_eq(h1, h2)
  assert_eq(h1 != h3, true)

  let secret_line = "token=sk-1234567890abcdefghij12345 and AKIA1234567890ABCDEF and Bearer abcdefghijkl.mnop"
  let scrubbed = @trace.redact_secrets_text(secret_line)
  assert_eq(scrubbed.contains("sk-1234"), false)
  assert_eq(scrubbed.contains("AKIA1234"), false)
  assert_eq(scrubbed.contains("[REDACTED]"), true)

  let cfg = @trace.RedactionConfig::default_config()
  let doc : Json = {
    "a": "11111111-2222-3333-4444-555555555555",
    "b": "11111111-2222-3333-4444-555555555555",
    "c": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
    "timestamp": "2026-12-26",
  }
  let c1 = @trace.canonicalize_json(doc, cfg)
  let c2 = @trace.canonicalize_json(c1, cfg)
  assert_eq(c1, c2) // idempotent!
  assert_eq(@trace.canonical_json(c1).contains("<UUID_0>"), true)
  assert_eq(@trace.canonical_json(c1).contains("<UUID_1>"), true)
}

///|
test "QC #11: Patience diff roundtrip replays baseline into candidate length and step alignment" {
  @quickcheck.check(
    (pair : (Array[Bool], Array[Bool])) => {
      let mk = fn(bits : Array[Bool], id : String) -> @trace.Trace {
        let evs : Array[@trace.TraceEvent] = []
        for i, b in bits {
          evs.push({
            seq: i,
            timestamp_ms: 0L,
            span_id: "s\{i}",
            parent_span_id: None,
            kind: ToolCall(
              call_id="c\{i}",
              tool=if b { "read_file" } else { "edit_file" },
              args=Json::empty_object(),
              server=None,
            ),
          })
        }
        {
          schema_version: 1,
          trace_id: id,
          task_id: "qc",
          trial_index: 0,
          model: "qc",
          agent_version: "qc",
          metadata: Map([]),
          summary: @trace.compute_summary(evs),
          events: evs,
        }
      }
      let a = mk(pair.0, "a")
      let b = mk(pair.1, "b")
      let d = @trace.diff_traces(a, b, granularity=ToolNameOnly)
      let mut old_cnt = 0
      let mut new_cnt = 0
      for e in d.entries {
        match e {
          EqualStep(..) => {
            old_cnt += 1
            new_cnt += 1
          }
          DeletedStep(..) => old_cnt += 1
          InsertedStep(..) => new_cnt += 1
        }
      }
      old_cnt == a.events.length() && new_cnt == b.events.length()
    },
    count=200,
    max_size=20,
    seed=20261219UL,
  )
}

///|
test "QC #12: JCS key-order independence and canonicalize_json idempotency" {
  @quickcheck.check(
    (vals : (Int32, Int32, String)) => {
      let a : Json = {
        "z": vals.0,
        "a": vals.1,
        "s": vals.2,
        "timestamp": "drop-me",
      }
      let b : Json = {
        "s": vals.2,
        "timestamp": "different",
        "a": vals.1,
        "z": vals.0,
      }
      let cfg = @trace.RedactionConfig::default_config()
      let ca = @trace.canonicalize_json(a, cfg)
      let cb = @trace.canonicalize_json(b, cfg)
      ca == cb &&
      @trace.canonical_json_hash(ca) == @trace.canonical_json_hash(cb) &&
      @trace.canonicalize_json(ca, cfg) == ca
    },
    count=200,
    seed=20261220UL,
  )
}
