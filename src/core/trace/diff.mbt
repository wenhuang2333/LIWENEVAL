///|
#derive(Eq, Hash)
priv struct CanonicalEventKey {
  tag : String
  name : String
  detail : UInt64
}

///|
fn project_event(ev : TraceEvent, gran : DiffGranularity) -> CanonicalEventKey {
  match ev.kind {
    SystemPrompt(..) => { tag: "system", name: "", detail: 0UL, }
    UserPrompt(..) => { tag: "user", name: "", detail: 0UL, }
    LlmTurn(finish_reason~, ..) =>
      { tag: "llm", name: finish_reason, detail: 0UL, }
    ToolCall(tool~, args~, ..) => {
      let detail = match gran {
        ExactArgs => canonical_json_hash(args)
        ToolNameOnly => 0UL
      }
      { tag: "call", name: tool, detail, }
    }
    ToolResult(tool~, status~, ..) => {
      let st = match status {
        Ok => "ok"
        ToolError(..) => "error"
        Timeout(..) => "timeout"
        PermissionDenied(..) => "denied"
        ChaosInjected(fault_kind~, ..) => "chaos:\{fault_kind}"
      }
      { tag: "result", name: "\{tool}:\{st}", detail: 0UL, }
    }
    McpNotification(method_name~, ..) =>
      { tag: "notify", name: method_name, detail: 0UL, }
    AgentFinish(outcome~, ..) => {
      let oc = match outcome {
        Success => "success"
        GracefulAbort(..) => "graceful_abort"
        Failed(..) => "failed"
        BudgetExceeded(..) => "budget_exceeded"
        GuardrailAborted(..) => "guardrail_aborted"
      }
      { tag: "finish", name: oc, detail: 0UL, }
    }
  }
}

///|
fn event_label(ev : TraceEvent) -> String {
  match ev.kind {
    SystemPrompt(..) => "system_prompt"
    UserPrompt(..) => "user_prompt"
    LlmTurn(finish_reason~, ..) => "llm_turn(\{finish_reason})"
    ToolCall(tool~, ..) => "call(\{tool})"
    ToolResult(tool~, status~, ..) => {
      let tag = match status {
        Ok => "Ok"
        ToolError(..) => "ToolError"
        Timeout(..) => "Timeout"
        PermissionDenied(..) => "PermissionDenied"
        ChaosInjected(rule_id~, ..) => "ChaosInjected(\{rule_id})"
      }
      "result(\{tool}, \{tag})"
    }
    McpNotification(method_name~, ..) => "notify(\{method_name})"
    AgentFinish(outcome~, ..) =>
      match outcome {
        Success => "finish(Success)"
        GracefulAbort(..) => "finish(GracefulAbort)"
        Failed(..) => "finish(Failed)"
        BudgetExceeded(..) => "finish(BudgetExceeded)"
        GuardrailAborted(..) => "finish(GuardrailAborted)"
      }
  }
}

///|
/// Recursively compute structured JSON deltas between two JSON trees.
pub fn diff_json(
  old : Json,
  new : Json,
  prefix~ : String = "$",
) -> Array[JsonDelta] {
  let out : Array[JsonDelta] = []
  diff_json_into(old, new, prefix, out)
  out
}

///|
fn diff_json_into(
  old : Json,
  new : Json,
  path : String,
  out : Array[JsonDelta],
) -> Unit {
  if old == new {
    return
  }
  match (old, new) {
    (Object(om), Object(nm)) => {
      let keys : Array[String] = []
      for k, _ in om {
        keys.push(k)
      }
      for k, _ in nm {
        if !om.contains(k) {
          keys.push(k)
        }
      }
      keys.sort()
      for k in keys {
        let child_path = "\{path}.\{k}"
        match (om.get(k), nm.get(k)) {
          (Some(ov), Some(nv)) => diff_json_into(ov, nv, child_path, out)
          (Some(ov), None) => out.push(Removed(path=child_path, old_val=ov))
          (None, Some(nv)) => out.push(Added(path=child_path, new_val=nv))
          (None, None) => ()
        }
      }
    }
    (Array(oa), Array(na)) => {
      let max_len = if oa.length() > na.length() {
        oa.length()
      } else {
        na.length()
      }
      for i in 0..<max_len {
        let child_path = "\{path}[\{i}]"
        if i >= oa.length() {
          out.push(Added(path=child_path, new_val=na[i]))
        } else if i >= na.length() {
          out.push(Removed(path=child_path, old_val=oa[i]))
        } else {
          diff_json_into(oa[i], na[i], child_path, out)
        }
      }
    }
    _ => out.push(Changed(path~, old_val=old, new_val=new))
  }
}

///|
/// Compute a semantic Patience structural diff between baseline and candidate traces.
pub fn diff_traces(
  baseline : Trace,
  candidate : Trace,
  granularity~ : DiffGranularity = ToolNameOnly,
) -> TraceDiff {
  let old_keys = baseline.events.map(fn(e) { project_event(e, granularity) })
  let new_keys = candidate.events.map(fn(e) { project_event(e, granularity) })
  let raw = @diff.Diff(old=old_keys, new=new_keys, algorithm=Patience)
  let entries : Array[TraceDiffEntry] = []
  let mut first_div : Int32? = None

  for edit in raw.edits() {
    match edit {
      Equal(old_index~, new_index~, len~) =>
        for k in 0..<len {
          let oe = baseline.events[old_index + k]
          let ne = candidate.events[new_index + k]
          let deltas = match (oe.kind, ne.kind) {
            (ToolCall(args=oa, ..), ToolCall(args=na, ..)) =>
              diff_json(oa, na, prefix="$.args")
            (ToolResult(output=oo, ..), ToolResult(output=no, ..)) =>
              diff_json(oo, no, prefix="$.output")
            _ => []
          }
          if !deltas.is_empty() && first_div is None {
            first_div = Some(oe.seq)
          }
          entries.push(
            EqualStep(
              old_seq=oe.seq,
              new_seq=ne.seq,
              label=event_label(oe),
              deltas~,
            ),
          )
        }
      Delete(old_index~, old_len~, ..) =>
        for k in 0..<old_len {
          let oe = baseline.events[old_index + k]
          if first_div is None {
            first_div = Some(oe.seq)
          }
          entries.push(DeletedStep(old_seq=oe.seq, label=event_label(oe)))
        }
      Insert(new_index~, new_len~, ..) =>
        for k in 0..<new_len {
          let ne = candidate.events[new_index + k]
          if first_div is None {
            first_div = Some(ne.seq)
          }
          entries.push(InsertedStep(new_seq=ne.seq, label=event_label(ne)))
        }
    }
  }

  {
    baseline_trace_id: baseline.trace_id,
    candidate_trace_id: candidate.trace_id,
    first_divergence_seq: first_div,
    delta_steps: candidate.summary.total_steps - baseline.summary.total_steps,
    delta_tokens: candidate.summary.total_tokens - baseline.summary.total_tokens,
    delta_cost_usd: candidate.summary.total_cost_usd -
    baseline.summary.total_cost_usd,
    delta_errors: candidate.summary.total_tool_errors -
    baseline.summary.total_tool_errors,
    entries,
  }
}
