///|
/// Errors raised when importing, validating, or normalizing agent traces.
#derive(Eq, Debug, ToJson)
pub(all) suberror TraceError {
  InvalidJson(message~ : String)
  UnsupportedFormat(format~ : String)
  EmptyTrace(trace_id~ : String)
  NonMonotonicSeq(prev~ : Int32, current~ : Int32)
  MissingField(path~ : String, field~ : String)
  SchemaMismatch(expected~ : String, actual~ : String)
}

///|
/// Supported upstream agent trace log formats.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum TraceFormat {
  NativeIr
  OpenAiResponses
  AnthropicMessages
  McpJsonRpcLog
  MariaJsonl
  OtelGenAi
  AutoDetect
}

///|
/// Canonical agent execution trace (schema_version = 1).
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Trace {
  schema_version : Int32
  trace_id : String
  task_id : String
  trial_index : Int32
  model : String
  agent_version : String
  metadata : Map[String, Json]
  events : Array[TraceEvent]
  summary : TraceSummary
}

///|
/// A single discrete timestamped event in a trace.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct TraceEvent {
  seq : Int32
  timestamp_ms : Int64
  span_id : String
  parent_span_id : String?
  kind : EventKind
}

///|
/// Discriminated union of canonical agent lifecycle events.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum EventKind {
  SystemPrompt(content~ : String)
  UserPrompt(content~ : String)
  LlmTurn(
    text~ : String,
    reasoning~ : String?,
    prompt_tokens~ : Int32,
    completion_tokens~ : Int32,
    cached_tokens~ : Int32,
    cost_usd~ : Double,
    latency_ms~ : Int64,
    finish_reason~ : String,
  )
  ToolCall(call_id~ : String, tool~ : String, args~ : Json, server~ : String?)
  ToolResult(
    call_id~ : String,
    tool~ : String,
    status~ : ToolStatus,
    output~ : Json,
    duration_ms~ : Int64,
  )
  McpNotification(method_name~ : String, params~ : Json)
  AgentFinish(outcome~ : Outcome, final_answer~ : String?)
}

///|
/// Execution outcome status of a tool invocation.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum ToolStatus {
  Ok
  ToolError(code~ : Int32?, message~ : String)
  Timeout(elapsed_ms~ : Int64)
  PermissionDenied(reason~ : String)
  ChaosInjected(rule_id~ : String, fault_kind~ : String, hash_hex~ : String)
}

///|
/// Final terminal outcome of an agent episode.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Outcome {
  Success
  GracefulAbort(reason~ : String)
  Failed(reason~ : String)
  BudgetExceeded(kind~ : String)
  GuardrailAborted(rule_name~ : String, step~ : Int32)
}

///|
/// Pre-aggregated numeric summary for O(1) trace-level checks and reporting.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct TraceSummary {
  total_steps : Int32
  total_llm_turns : Int32
  total_tool_calls : Int32
  total_tool_errors : Int32
  total_chaos_faults : Int32
  total_prompt_tokens : Int32
  total_completion_tokens : Int32
  total_tokens : Int32
  total_cost_usd : Double
  total_latency_ms : Int64
  passed_oracle : Bool?
}

///|
/// Compact interned identifier for canonical JSON values within a trace's active domain.
#derive(Eq, Hash, Compare, Debug)
pub struct ValId(Int32)

///|
/// Granularity used when projecting trace events for Patience structural diffing.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum DiffGranularity {
  ExactArgs
  ToolNameOnly
}

///|
/// Fine-grained recursive JSON delta between paired tool call/result payloads.
#derive(Eq, Debug, ToJson)
pub(all) enum JsonDelta {
  Added(path~ : String, new_val~ : Json)
  Removed(path~ : String, old_val~ : Json)
  Changed(path~ : String, old_val~ : Json, new_val~ : Json)
}

///|
/// Single aligned step entry in a semantic trace diff.
#derive(Eq, Debug, ToJson)
pub(all) enum TraceDiffEntry {
  EqualStep(
    old_seq~ : Int32,
    new_seq~ : Int32,
    label~ : String,
    deltas~ : Array[JsonDelta],
  )
  DeletedStep(old_seq~ : Int32, label~ : String)
  InsertedStep(new_seq~ : Int32, label~ : String)
}

///|
/// Complete semantic diff output between a baseline trace and a candidate trace.
#derive(Eq, Debug, ToJson)
pub(all) struct TraceDiff {
  baseline_trace_id : String
  candidate_trace_id : String
  first_divergence_seq : Int32?
  delta_steps : Int32
  delta_tokens : Int32
  delta_cost_usd : Double
  delta_errors : Int32
  entries : Array[TraceDiffEntry]
}
