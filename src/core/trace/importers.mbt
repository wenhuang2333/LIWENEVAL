///|
/// Detect trace format heuristically from parsed JSON root object keys.
pub fn detect_format(root : Json) -> TraceFormat {
  match root {
    Object(m) =>
      if m.contains("schema_version") && m.contains("events") {
        NativeIr
      } else if m.contains("jsonrpc") {
        McpJsonRpcLog
      } else if m.contains("resourceSpans") {
        OtelGenAi
      } else if m.contains("messages") ||
        (m.get("type") is Some(String("message")) && m.contains("content")) {
        AnthropicMessages
      } else if m.contains("choices") || m.contains("output") {
        OpenAiResponses
      } else if m.contains("event") &&
        (m.contains("model") || m.contains("tool")) {
        MariaJsonl
      } else {
        NativeIr
      }
    _ => NativeIr
  }
}

///|
fn json_str_or(
  m : Map[String, Json],
  key : String,
  fallback : String,
) -> String {
  match m.get(key) {
    Some(String(s)) => s
    _ => fallback
  }
}

///|
fn json_int_or(m : Map[String, Json], key : String, fallback : Int32) -> Int32 {
  match m.get(key) {
    Some(Number(n, ..)) => n.to_int()
    Some(String(s)) => parse_i64_str(s).to_int()
    _ => fallback
  }
}

///|
fn json_i64_or(m : Map[String, Json], key : String, fallback : Int64) -> Int64 {
  match m.get(key) {
    Some(Number(n, ..)) => n.to_int64()
    Some(String(s)) => parse_i64_str(s)
    _ => fallback
  }
}

///|
fn parse_i64_str(s : String) -> Int64 {
  let chars = s.trim().to_array()
  if chars.is_empty() {
    return 0L
  }
  let mut i = 0
  let mut neg = false
  if chars[0] == '-' {
    neg = true
    i = 1
  }
  let mut acc = 0L
  while i < chars.length() {
    let c = chars[i]
    if c < '0' || c > '9' {
      break
    }
    acc = acc * 10L + (c.to_int() - '0'.to_int()).to_int64()
    i += 1
  }
  if neg {
    -acc
  } else {
    acc
  }
}

///|
fn parse_json_args(v : Json) -> Json {
  match v {
    String(s) => @json.parse(s) catch { _ => v }
    other => other
  }
}

///|
fn extract_text_content(content : Json) -> String {
  match content {
    String(s) => s
    Array(items) => {
      let parts : Array[String] = []
      for item in items {
        if item is Object(im) {
          match im.get("text") {
            Some(String(t)) => parts.push(t)
            _ => ()
          }
        } else if item is String(s) {
          parts.push(s)
        }
      }
      parts.join("\n")
    }
    _ => ""
  }
}

///|
fn make_imported_trace(
  trace_id : String,
  task_id : String,
  model : String,
  agent_version : String,
  events : Array[TraceEvent],
  metadata~ : Map[String, Json] = Map([]),
) -> Trace raise TraceError {
  let tr : Trace = {
    schema_version: 1,
    trace_id,
    task_id,
    trial_index: 0,
    model,
    agent_version,
    metadata,
    summary: compute_summary(events),
    events,
  }
  let _ = TraceIndex::build(tr)
  tr
}

///|
fn import_openai_responses(root : Json) -> Trace raise TraceError {
  guard root is Object(m) else {
    raise SchemaMismatch(expected="object", actual="non-object")
  }
  let trace_id = json_str_or(m, "id", "openai_trace")
  let model = json_str_or(m, "model", "unknown-openai")
  let events : Array[TraceEvent] = []
  let push_ev = fn(kind : EventKind) {
    let seq = events.length()
    events.push({
      seq,
      timestamp_ms: seq.to_int64() * 10L,
      span_id: "sp_\{seq}",
      parent_span_id: None,
      kind,
    })
  }
  let (in_tok, out_tok) = match m.get("usage") {
    Some(Object(u)) => {
      let pt = if u.contains("input_tokens") {
        json_int_or(u, "input_tokens", 0)
      } else {
        json_int_or(u, "prompt_tokens", 0)
      }
      let ct = if u.contains("output_tokens") {
        json_int_or(u, "output_tokens", 0)
      } else {
        json_int_or(u, "completion_tokens", 0)
      }
      (pt, ct)
    }
    _ => (0, 0)
  }
  let mut usage_attached = false
  if m.get("output") is Some(Array(outputs)) {
    for item in outputs {
      if item is Object(om) {
        let ty = json_str_or(om, "type", "message")
        match ty {
          "message" => {
            let role = json_str_or(om, "role", "assistant")
            let text = match om.get("content") {
              Some(c) => extract_text_content(c)
              None => ""
            }
            if role == "user" {
              push_ev(UserPrompt(content=text))
            } else if role == "system" {
              push_ev(SystemPrompt(content=text))
            } else {
              let pt = if usage_attached { 0 } else { in_tok }
              let ct = if usage_attached { 0 } else { out_tok }
              usage_attached = true
              push_ev(
                LlmTurn(
                  text~,
                  reasoning=None,
                  prompt_tokens=pt,
                  completion_tokens=ct,
                  cached_tokens=0,
                  cost_usd=0.0,
                  latency_ms=0L,
                  finish_reason=json_str_or(om, "status", "stop"),
                ),
              )
            }
          }
          "function_call" => {
            let cid = json_str_or(om, "call_id", json_str_or(om, "id", "c_0"))
            let tool = json_str_or(om, "name", "unknown")
            let args = match om.get("arguments") {
              Some(a) => parse_json_args(a)
              None => Json::empty_object()
            }
            push_ev(ToolCall(call_id=cid, tool~, args~, server=None))
          }
          "function_call_output" => {
            let cid = json_str_or(om, "call_id", "c_0")
            let tool = json_str_or(om, "name", "tool")
            let output = match om.get("output") {
              Some(o) => parse_json_args(o)
              None => Json::null()
            }
            push_ev(
              ToolResult(call_id=cid, tool~, status=Ok, output~, duration_ms=0L),
            )
          }
          _ => ()
        }
      }
    }
  } else if m.get("choices") is Some(Array(choices)) {
    for ch in choices {
      if ch is Object(cm) {
        let finish_reason = json_str_or(cm, "finish_reason", "stop")
        if cm.get("message") is Some(Object(msg)) {
          let text = match msg.get("content") {
            Some(c) => extract_text_content(c)
            None => ""
          }
          let pt = if usage_attached { 0 } else { in_tok }
          let ct = if usage_attached { 0 } else { out_tok }
          usage_attached = true
          if !text.is_empty() || pt > 0 || ct > 0 {
            push_ev(
              LlmTurn(
                text~,
                reasoning=None,
                prompt_tokens=pt,
                completion_tokens=ct,
                cached_tokens=0,
                cost_usd=0.0,
                latency_ms=0L,
                finish_reason~,
              ),
            )
          }
          if msg.get("tool_calls") is Some(Array(tcs)) {
            for tc in tcs {
              if tc is Object(tcm) {
                let cid = json_str_or(tcm, "id", "c_0")
                if tcm.get("function") is Some(Object(fm)) {
                  let tool = json_str_or(fm, "name", "unknown")
                  let args = match fm.get("arguments") {
                    Some(a) => parse_json_args(a)
                    None => Json::empty_object()
                  }
                  push_ev(ToolCall(call_id=cid, tool~, args~, server=None))
                }
              }
            }
          }
        }
      }
    }
  }
  make_imported_trace(
    trace_id,
    trace_id,
    model,
    "openai-adapter",
    events,
    metadata=Map([("source_format", Json::string("openai_responses"))]),
  )
}

///|
fn import_anthropic_messages(root : Json) -> Trace raise TraceError {
  guard root is Object(m) else {
    raise SchemaMismatch(expected="object", actual="non-object")
  }
  let trace_id = json_str_or(m, "id", "anthropic_trace")
  let model = json_str_or(m, "model", "unknown-anthropic")
  let events : Array[TraceEvent] = []
  let call_id_to_tool : @hashmap.HashMap[String, String] = HashMap([])
  let push_ev = fn(kind : EventKind) {
    let seq = events.length()
    events.push({
      seq,
      timestamp_ms: seq.to_int64() * 10L,
      span_id: "sp_\{seq}",
      parent_span_id: None,
      kind,
    })
  }
  let (in_tok, out_tok, cached_tok) = match m.get("usage") {
    Some(Object(u)) =>
      (
        json_int_or(u, "input_tokens", 0),
        json_int_or(u, "output_tokens", 0),
        json_int_or(u, "cache_read_input_tokens", 0),
      )
    _ => (0, 0, 0)
  }
  let stop_reason = json_str_or(m, "stop_reason", "end_turn")
  let msgs : Array[Json] = match m.get("messages") {
    Some(Array(arr)) => arr
    _ => [root]
  }
  let mut usage_attached = false
  for msg in msgs {
    guard msg is Object(mm) else { continue }
    let role = json_str_or(mm, "role", "assistant")
    match mm.get("content") {
      Some(String(s)) =>
        if role == "user" {
          push_ev(UserPrompt(content=s))
        } else if role == "system" {
          push_ev(SystemPrompt(content=s))
        } else {
          let pt = if usage_attached { 0 } else { in_tok }
          let ct = if usage_attached { 0 } else { out_tok }
          let cached = if usage_attached { 0 } else { cached_tok }
          usage_attached = true
          push_ev(
            LlmTurn(
              text=s,
              reasoning=None,
              prompt_tokens=pt,
              completion_tokens=ct,
              cached_tokens=cached,
              cost_usd=0.0,
              latency_ms=0L,
              finish_reason=stop_reason,
            ),
          )
        }
      Some(Array(blocks)) => {
        let texts : Array[String] = []
        let thinkings : Array[String] = []
        let pending_calls : Array[(String, String, Json)] = []
        let pending_results : Array[(String, Bool, Json)] = []
        for blk in blocks {
          guard blk is Object(bm) else { continue }
          match json_str_or(bm, "type", "") {
            "text" => texts.push(json_str_or(bm, "text", ""))
            "thinking" => thinkings.push(json_str_or(bm, "thinking", ""))
            "tool_use" => {
              let cid = json_str_or(bm, "id", "tu_0")
              let tool = json_str_or(bm, "name", "unknown")
              let input = bm.get("input").unwrap_or(Json::empty_object())
              call_id_to_tool.set(cid, tool)
              pending_calls.push((cid, tool, input))
            }
            "tool_result" => {
              let cid = json_str_or(bm, "tool_use_id", "tu_0")
              let is_err = bm.get("is_error") is Some(True)
              let out = bm.get("content").unwrap_or(Json::null())
              pending_results.push((cid, is_err, out))
            }
            _ => ()
          }
        }
        if role == "user" {
          if !texts.is_empty() {
            push_ev(UserPrompt(content=texts.join("\n")))
          }
          for r in pending_results {
            let tool = call_id_to_tool.get(r.0).unwrap_or("unknown")
            let status : ToolStatus = if r.1 {
              ToolError(code=None, message=extract_text_content(r.2))
            } else {
              Ok
            }
            push_ev(
              ToolResult(
                call_id=r.0,
                tool~,
                status~,
                output=r.2,
                duration_ms=0L,
              ),
            )
          }
        } else {
          if !texts.is_empty() || !thinkings.is_empty() || !usage_attached {
            let pt = if usage_attached { 0 } else { in_tok }
            let ct = if usage_attached { 0 } else { out_tok }
            let cached = if usage_attached { 0 } else { cached_tok }
            usage_attached = true
            push_ev(
              LlmTurn(
                text=texts.join("\n"),
                reasoning=if thinkings.is_empty() {
                  None
                } else {
                  Some(thinkings.join("\n"))
                },
                prompt_tokens=pt,
                completion_tokens=ct,
                cached_tokens=cached,
                cost_usd=0.0,
                latency_ms=0L,
                finish_reason=stop_reason,
              ),
            )
          }
          for c in pending_calls {
            push_ev(ToolCall(call_id=c.0, tool=c.1, args=c.2, server=None))
          }
        }
      }
      _ => ()
    }
  }
  make_imported_trace(
    trace_id,
    trace_id,
    model,
    "anthropic-adapter",
    events,
    metadata=Map([("source_format", Json::string("anthropic_messages"))]),
  )
}

///|
fn json_id_string(v : Json?) -> String {
  match v {
    Some(String(s)) => s
    Some(Number(n, ..)) => n.to_int64().to_string()
    _ => "0"
  }
}

///|
fn import_mcp_frames(frames : Array[Json]) -> Trace raise TraceError {
  let events : Array[TraceEvent] = []
  let call_id_to_tool : @hashmap.HashMap[String, String] = HashMap([])
  let push_ev = fn(kind : EventKind) {
    let seq = events.length()
    events.push({
      seq,
      timestamp_ms: seq.to_int64() * 10L,
      span_id: "sp_\{seq}",
      parent_span_id: None,
      kind,
    })
  }
  for frame in frames {
    guard frame is Object(m) else { continue }
    let has_method = m.get("method")
    let has_result = m.get("result")
    let has_error = m.get("error")
    match has_method {
      Some(String(method_name)) =>
        if method_name == "tools/call" {
          let cid = json_id_string(m.get("id"))
          let (tool, args) = match m.get("params") {
            Some(Object(pm)) =>
              (
                json_str_or(pm, "name", "unknown"),
                pm.get("arguments").unwrap_or(Json::empty_object()),
              )
            _ => ("unknown", Json::empty_object())
          }
          call_id_to_tool.set(cid, tool)
          push_ev(ToolCall(call_id=cid, tool~, args~, server=Some("mcp")))
        } else {
          let params = m.get("params").unwrap_or(Json::empty_object())
          push_ev(McpNotification(method_name~, params~))
        }
      _ =>
        if has_error is Some(Object(em)) {
          let cid = json_id_string(m.get("id"))
          let tool = call_id_to_tool.get(cid).unwrap_or("mcp")
          let code = Some(json_int_or(em, "code", -32000))
          let message = json_str_or(em, "message", "json-rpc error")
          push_ev(
            ToolResult(
              call_id=cid,
              tool~,
              status=ToolError(code~, message~),
              output=Json::object(em),
              duration_ms=0L,
            ),
          )
        } else if has_result is Some(res) {
          let cid = json_id_string(m.get("id"))
          if call_id_to_tool.get(cid) is Some(tool) {
            let is_err = res is Object(rm) && rm.get("isError") is Some(True)
            let status : ToolStatus = if is_err {
              ToolError(code=None, message="mcp tool isError=true")
            } else {
              Ok
            }
            push_ev(
              ToolResult(
                call_id=cid,
                tool~,
                status~,
                output=res,
                duration_ms=0L,
              ),
            )
          }
        }
    }
  }
  make_imported_trace(
    "mcp_jsonrpc_trace",
    "mcp_session",
    "mcp-client",
    "mcp-adapter",
    events,
    metadata=Map([("source_format", Json::string("mcp_jsonrpc_log"))]),
  )
}

///|
fn import_maria_records(records : Array[Json]) -> Trace raise TraceError {
  let events : Array[TraceEvent] = []
  let mut model = "maria"
  let mut trace_id = "maria_trace"
  let mut next_call = 0
  let last_call_id : @hashmap.HashMap[String, String] = HashMap([])
  let push_ev = fn(kind : EventKind) {
    let seq = events.length()
    events.push({
      seq,
      timestamp_ms: seq.to_int64() * 10L,
      span_id: "sp_\{seq}",
      parent_span_id: None,
      kind,
    })
  }
  for rec in records {
    guard rec is Object(m) else { continue }
    if m.get("model") is Some(String(mn)) {
      model = mn
    }
    if m.get("session_id") is Some(String(sid)) {
      trace_id = sid
    }
    match json_str_or(m, "event", "") {
      "system_prompt" =>
        push_ev(SystemPrompt(content=json_str_or(m, "content", "")))
      "user_prompt" =>
        push_ev(UserPrompt(content=json_str_or(m, "content", "")))
      "llm_response" | "assistant_message" => {
        let total = json_int_or(m, "tokens", 0)
        let pt = if m.contains("prompt_tokens") {
          json_int_or(m, "prompt_tokens", 0)
        } else {
          total
        }
        let ct = json_int_or(m, "completion_tokens", 0)
        push_ev(
          LlmTurn(
            text=json_str_or(m, "content", ""),
            reasoning=match m.get("reasoning") {
              Some(String(r)) => Some(r)
              _ => None
            },
            prompt_tokens=pt,
            completion_tokens=ct,
            cached_tokens=json_int_or(m, "cached_tokens", 0),
            cost_usd=match m.get("cost_usd") {
              Some(Number(c, ..)) => c
              _ => 0.0
            },
            latency_ms=json_i64_or(m, "latency_ms", 0L),
            finish_reason=json_str_or(m, "finish_reason", "stop"),
          ),
        )
      }
      "tool_call" => {
        let tool = json_str_or(m, "tool", "unknown")
        let cid = if m.contains("call_id") {
          json_str_or(m, "call_id", "call_\{next_call}")
        } else {
          let id = "call_\{next_call}"
          next_call += 1
          id
        }
        last_call_id.set(tool, cid)
        let args = m
          .get("arguments")
          .unwrap_or(m.get("args").unwrap_or(Json::empty_object()))
        push_ev(ToolCall(call_id=cid, tool~, args~, server=Some("maria")))
      }
      "tool_result" => {
        let tool = json_str_or(m, "tool", "unknown")
        let cid = if m.contains("call_id") {
          json_str_or(m, "call_id", "call_0")
        } else {
          last_call_id.get(tool).unwrap_or("call_0")
        }
        let st_str = json_str_or(m, "status", "ok").to_lower()
        let status : ToolStatus = if st_str == "ok" || st_str == "success" {
          Ok
        } else if st_str == "timeout" {
          Timeout(elapsed_ms=json_i64_or(m, "duration_ms", 0L))
        } else {
          ToolError(code=None, message=st_str)
        }
        let output = m.get("output").unwrap_or(Json::null())
        push_ev(
          ToolResult(
            call_id=cid,
            tool~,
            status~,
            output~,
            duration_ms=json_i64_or(m, "duration_ms", 0L),
          ),
        )
      }
      "session_end" => {
        let ok = m.get("success") is Some(True) ||
          json_str_or(m, "outcome", "") == "success"
        let outcome : Outcome = if ok {
          Success
        } else {
          Failed(reason=json_str_or(m, "reason", "session ended"))
        }
        push_ev(
          AgentFinish(
            outcome~,
            final_answer=match m.get("final_answer") {
              Some(String(s)) => Some(s)
              _ => None
            },
          ),
        )
      }
      _ => ()
    }
  }
  make_imported_trace(
    trace_id,
    trace_id,
    model,
    "maria-adapter",
    events,
    metadata=Map([("source_format", Json::string("maria_jsonl"))]),
  )
}

///|
fn otel_attr_map(attrs_opt : Json?) -> Map[String, Json] {
  let out : Map[String, Json] = Map([])
  guard attrs_opt is Some(Array(attrs)) else { return out }
  for a in attrs {
    guard a is Object(am) else { continue }
    let key = json_str_or(am, "key", "")
    if key.is_empty() {
      continue
    }
    match am.get("value") {
      Some(Object(vm)) =>
        if vm.get("stringValue") is Some(v) {
          out[key] = v
        } else if vm.get("intValue") is Some(v) {
          out[key] = v
        } else if vm.get("doubleValue") is Some(v) {
          out[key] = v
        } else if vm.get("boolValue") is Some(v) {
          out[key] = v
        }
      Some(v) => out[key] = v
      None => ()
    }
  }
  out
}

///|
fn import_otel_genai(root : Json) -> Trace raise TraceError {
  guard root is Object(m) else {
    raise SchemaMismatch(expected="object", actual="non-object")
  }
  let raw_spans : Array[(Int64, String, Map[String, Json])] = []
  let mut trace_id = "otel_trace"
  let mut model = "otel-agent"
  if m.get("resourceSpans") is Some(Array(rs_arr)) {
    for rs in rs_arr {
      guard rs is Object(rsm) else { continue }
      let res_attrs = otel_attr_map(
        match rsm.get("resource") {
          Some(Object(res)) => res.get("attributes")
          _ => None
        },
      )
      if res_attrs.get("service.name") is Some(String(sn)) {
        model = sn
      }
      if rsm.get("scopeSpans") is Some(Array(ss_arr)) {
        for ss in ss_arr {
          guard ss is Object(ssm) else { continue }
          if ssm.get("spans") is Some(Array(sp_arr)) {
            for sp in sp_arr {
              guard sp is Object(spm) else { continue }
              if spm.get("traceId") is Some(String(tid)) && !tid.is_empty() {
                trace_id = tid
              }
              let sid = json_str_or(spm, "spanId", "sp_0")
              let start_ns = json_i64_or(spm, "startTimeUnixNano", 0L)
              raw_spans.push((start_ns, sid, spm))
            }
          }
        }
      }
    }
  }
  raw_spans.sort_by(fn(a, b) {
    let c = a.0.compare(b.0)
    if c != 0 {
      c
    } else {
      a.1.compare(b.1)
    }
  })
  let events : Array[TraceEvent] = []
  for entry in raw_spans {
    let (start_ns, sid, spm) = entry
    let attrs = otel_attr_map(spm.get("attributes"))
    let end_ns = json_i64_or(spm, "endTimeUnixNano", start_ns)
    let dur_ms = if end_ns > start_ns {
      (end_ns - start_ns) / 1_000_000L
    } else {
      0L
    }
    let parent_span_id = match spm.get("parentSpanId") {
      Some(String(p)) if !p.is_empty() => Some(p)
      _ => None
    }
    let seq = events.length()
    let kind : EventKind = match attrs.get("gen_ai.tool.name") {
      Some(String(tool)) =>
        ToolCall(
          call_id=json_str_or(attrs, "gen_ai.tool.call.id", sid),
          tool~,
          args=match attrs.get("gen_ai.tool.call.arguments") {
            Some(a) => parse_json_args(a)
            None => Json::empty_object()
          },
          server=None,
        )
      _ => {
        let pt = json_int_or(attrs, "gen_ai.usage.input_tokens", 0)
        let ct = json_int_or(attrs, "gen_ai.usage.output_tokens", 0)
        let name = json_str_or(spm, "name", "otel_span")
        LlmTurn(
          text=name,
          reasoning=None,
          prompt_tokens=pt,
          completion_tokens=ct,
          cached_tokens=0,
          cost_usd=0.0,
          latency_ms=dur_ms,
          finish_reason=json_str_or(attrs, "gen_ai.operation.name", "chat"),
        )
      }
    }
    events.push({
      seq,
      timestamp_ms: start_ns / 1_000_000L,
      span_id: sid,
      parent_span_id,
      kind,
    })
  }
  make_imported_trace(
    trace_id,
    trace_id,
    model,
    "otel-adapter",
    events,
    metadata=Map([("source_format", Json::string("otel_genai"))]),
  )
}

///|
/// Parse and validate a single trace document from JSON text (or single-line stream frame).
pub fn import_trace(
  raw : StringView,
  format~ : TraceFormat = AutoDetect,
) -> Trace raise TraceError {
  let parsed = @json.parse(raw) catch {
    err => raise InvalidJson(message=err.to_string())
  }
  let eff = match format {
    AutoDetect => detect_format(parsed)
    other => other
  }
  match eff {
    NativeIr => {
      let tr : Trace = @json.from_json(parsed) catch {
        err => raise InvalidJson(message=err.to_string())
      }
      let _ = TraceIndex::build(tr)
      tr
    }
    OpenAiResponses => import_openai_responses(parsed)
    AnthropicMessages => import_anthropic_messages(parsed)
    McpJsonRpcLog => import_mcp_frames([parsed])
    MariaJsonl => import_maria_records([parsed])
    OtelGenAi => import_otel_genai(parsed)
    AutoDetect => import_openai_responses(parsed)
  }
}

///|
/// Parse a newline-delimited JSONL stream into traces.
/// Multi-line `McpJsonRpcLog` and `MariaJsonl` streams are folded into one coherent trace.
pub fn import_jsonl(
  raw : StringView,
  format~ : TraceFormat = AutoDetect,
) -> Array[Trace] raise TraceError {
  let lines : Array[StringView] = []
  for line in raw.to_owned().split("\n") {
    let trimmed = line.trim()
    if !trimmed.is_empty() {
      lines.push(trimmed)
    }
  }
  if lines.is_empty() {
    return []
  }
  let eff = match format {
    AutoDetect => {
      let first = @json.parse(lines[0]) catch {
        err => raise InvalidJson(message=err.to_string())
      }
      detect_format(first)
    }
    other => other
  }
  match eff {
    McpJsonRpcLog => {
      let frames : Array[Json] = []
      for line in lines {
        let p = @json.parse(line) catch {
          err => raise InvalidJson(message=err.to_string())
        }
        frames.push(p)
      }
      [import_mcp_frames(frames)]
    }
    MariaJsonl => {
      let recs : Array[Json] = []
      for line in lines {
        let p = @json.parse(line) catch {
          err => raise InvalidJson(message=err.to_string())
        }
        recs.push(p)
      }
      [import_maria_records(recs)]
    }
    _ => {
      let traces : Array[Trace] = []
      for line in lines {
        traces.push(import_trace(line, format=eff))
      }
      traces
    }
  }
}
