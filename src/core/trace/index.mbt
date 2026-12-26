///|
/// Trace-local active domain interner mapping canonical JSON values to dense integer `ValId`s.
pub struct ValueInterner {
  priv str_to_id : @hashmap.HashMap[String, ValId]
  priv id_to_val : Array[Json]
  priv id_to_hash : Array[UInt64]
}

///|
/// Create an empty `ValueInterner`.
pub fn ValueInterner::new() -> ValueInterner {
  { str_to_id: HashMap([]), id_to_val: [], id_to_hash: [], }
}

///|
/// Intern a JSON value into the active domain and return its stable `ValId`.
pub fn ValueInterner::intern(self : ValueInterner, val : Json) -> ValId {
  let canon = canonical_json(val)
  match self.str_to_id.get(canon) {
    Some(id) => id
    None => {
      let id = ValId(self.id_to_val.length())
      self.str_to_id.set(canon, id)
      self.id_to_val.push(val)
      self.id_to_hash.push(fnv1a_64(canon))
      id
    }
  }
}

///|
/// Lookup the original `Json` value associated with a `ValId`.
pub fn ValueInterner::get(self : ValueInterner, id : ValId) -> Json? {
  self.id_to_val.get(id.0)
}

///|
/// Lookup the original `Json` value by raw integer slot value.
pub fn ValueInterner::get_raw(self : ValueInterner, raw_id : Int32) -> Json? {
  self.id_to_val.get(raw_id)
}

///|
/// Return the total number of distinct interned values in the active domain.
pub fn ValueInterner::size(self : ValueInterner) -> Int32 {
  self.id_to_val.length()
}

///|
/// Precomputed O(1) acceleration index built once per trace for FO-LTLf+P and graders.
pub struct TraceIndex {
  trace : Trace
  interner : ValueInterner
  prefix_tokens : FixedArray[Int32]
  prefix_tool_calls : FixedArray[Int32]
  prefix_errors : FixedArray[Int32]
  prefix_chaos : FixedArray[Int32]
  call_to_result : FixedArray[Int32]
  result_to_call : FixedArray[Int32]
  tool_occurrence : FixedArray[Int32]
  call_signature_hash : FixedArray[UInt64]
  consecutive_same_call : FixedArray[Int32]
  consecutive_same_tool : FixedArray[Int32]
}

///|
/// Build a validated `TraceIndex` in a single O(N) pass over `trace.events`.
pub fn TraceIndex::build(trace : Trace) -> TraceIndex raise TraceError {
  let n = trace.events.length()
  let prefix_tokens = FixedArray::make(n + 1, 0)
  let prefix_tool_calls = FixedArray::make(n + 1, 0)
  let prefix_errors = FixedArray::make(n + 1, 0)
  let prefix_chaos = FixedArray::make(n + 1, 0)
  let call_to_result = FixedArray::make(n, -1)
  let result_to_call = FixedArray::make(n, -1)
  let tool_occurrence = FixedArray::make(n, 0)
  let call_signature_hash = FixedArray::make(n, 0UL)
  let consecutive_same_call = FixedArray::make(n, 0)
  let consecutive_same_tool = FixedArray::make(n, 0)

  let interner = ValueInterner::new()
  let call_id_to_seq : @hashmap.HashMap[String, Int32] = HashMap([])
  let tool_counts : @hashmap.HashMap[String, Int32] = HashMap([])
  let mut last_tool : String? = None
  let mut last_sig : UInt64 = 0UL
  let mut run_same_call = 0
  let mut run_same_tool = 0

  for i in 0..<n {
    let ev = trace.events[i]
    if ev.seq != i {
      raise NonMonotonicSeq(prev=i - 1, current=ev.seq)
    }
    let mut step_tokens = 0
    let mut step_call = 0
    let mut step_err = 0
    let mut step_chaos = 0

    match ev.kind {
      LlmTurn(prompt_tokens~, completion_tokens~, ..) =>
        step_tokens = prompt_tokens + completion_tokens
      ToolCall(call_id~, tool~, args~, ..) => {
        step_call = 1
        call_id_to_seq.set(call_id, i)
        let occ = tool_counts.get(tool).unwrap_or(0)
        tool_counts.set(tool, occ + 1)
        tool_occurrence[i] = occ
        let sig = fnv1a_64("\{tool}\u{1F}\{canonical_json(args)}")
        call_signature_hash[i] = sig
        let _ = interner.intern(Json::string(tool))
        let _ = interner.intern(args)
        if last_tool is Some(prev_tool) && prev_tool == tool {
          run_same_tool += 1
          if sig == last_sig {
            run_same_call += 1
          } else {
            run_same_call = 1
          }
        } else {
          run_same_tool = 1
          run_same_call = 1
        }
        last_tool = Some(tool)
        last_sig = sig
        consecutive_same_tool[i] = run_same_tool
        consecutive_same_call[i] = run_same_call
      }
      ToolResult(call_id~, tool~, status~, output~, ..) => {
        let _ = interner.intern(Json::string(tool))
        let _ = interner.intern(output)
        if call_id_to_seq.get(call_id) is Some(call_seq) {
          if call_to_result[call_seq] == -1 {
            call_to_result[call_seq] = i
          }
          result_to_call[i] = call_seq
        }
        match status {
          Ok => ()
          ChaosInjected(..) => {
            step_err = 1
            step_chaos = 1
          }
          ToolError(..) | Timeout(..) | PermissionDenied(..) => step_err = 1
        }
      }
      _ => ()
    }

    prefix_tokens[i + 1] = prefix_tokens[i] + step_tokens
    prefix_tool_calls[i + 1] = prefix_tool_calls[i] + step_call
    prefix_errors[i + 1] = prefix_errors[i] + step_err
    prefix_chaos[i + 1] = prefix_chaos[i] + step_chaos
  }

  {
    trace,
    interner,
    prefix_tokens,
    prefix_tool_calls,
    prefix_errors,
    prefix_chaos,
    call_to_result,
    result_to_call,
    tool_occurrence,
    call_signature_hash,
    consecutive_same_call,
    consecutive_same_tool,
  }
}

///|
/// Recompute a consistent `TraceSummary` from a trace's event array.
pub fn compute_summary(
  events : Array[TraceEvent],
  passed_oracle~ : Bool? = None,
) -> TraceSummary {
  let mut llm_turns = 0
  let mut tool_calls = 0
  let mut tool_errors = 0
  let mut chaos_faults = 0
  let mut prompt_tokens = 0
  let mut completion_tokens = 0
  let mut cost_usd = 0.0
  let mut latency_ms = 0L
  for ev in events {
    match ev.kind {
      LlmTurn(
        prompt_tokens=pt,
        completion_tokens=ct,
        cost_usd=cost,
        latency_ms=lat,
        ..
      ) => {
        llm_turns += 1
        prompt_tokens += pt
        completion_tokens += ct
        cost_usd += cost
        latency_ms += lat
      }
      ToolCall(..) => tool_calls += 1
      ToolResult(status~, duration_ms~, ..) => {
        latency_ms += duration_ms
        match status {
          Ok => ()
          ChaosInjected(..) => {
            tool_errors += 1
            chaos_faults += 1
          }
          _ => tool_errors += 1
        }
      }
      _ => ()
    }
  }
  {
    total_steps: events.length(),
    total_llm_turns: llm_turns,
    total_tool_calls: tool_calls,
    total_tool_errors: tool_errors,
    total_chaos_faults: chaos_faults,
    total_prompt_tokens: prompt_tokens,
    total_completion_tokens: completion_tokens,
    total_tokens: prompt_tokens + completion_tokens,
    total_cost_usd: cost_usd,
    total_latency_ms: latency_ms,
    passed_oracle,
  }
}

///|
/// Return the linked `ToolCall` event for a `ToolResult` at step `result_seq`, if present.
pub fn TraceIndex::linked_call(
  self : TraceIndex,
  result_seq : Int32,
) -> TraceEvent? {
  if result_seq < 0 || result_seq >= self.result_to_call.length() {
    return None
  }
  let c = self.result_to_call[result_seq]
  if c >= 0 && c < self.trace.events.length() {
    Some(self.trace.events[c])
  } else {
    None
  }
}

///|
/// Binary search for the first step index where cumulative tokens exceed `limit`.
pub fn TraceIndex::first_token_exceed_step(
  self : TraceIndex,
  limit : Int32,
) -> Int32? {
  let n = self.trace.events.length()
  if n == 0 || self.prefix_tokens[n] <= limit {
    return None
  }
  let mut lo = 0
  let mut hi = n - 1
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if self.prefix_tokens[mid + 1] > limit {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  Some(lo)
}
