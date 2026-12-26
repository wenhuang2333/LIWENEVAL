///|
/// A structured JSON Schema violation reported by any `SchemaValidator` adapter.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct SchemaViolation {
  instance_path : String
  schema_path : String
  message : String
}

///|
pub extend SchemaViolation with Eq::{equal}

///|
/// Outbound JSON-RPC 2.0 request frame for MCP transports.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct McpFrame {
  id : String?
  method_name : String
  params : Json
}

///|
pub extend McpFrame with Eq::{equal}

///|
/// Inbound JSON-RPC 2.0 response payload returned by an MCP transport.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct McpReply {
  id : String?
  result : Json?
  error_code : Int32?
  error_message : String?
  is_tool_error : Bool
  latency_ms : Int64
}

///|
pub extend McpReply with Eq::{equal}

///|
/// Domain error raised by injectable port implementations.
#derive(Eq, Debug, ToJson)
pub(all) suberror PortError {
  TransportError(message~ : String)
  ProviderError(message~ : String)
  SchemaCompileError(message~ : String)
  CassetteNotFound(key~ : String)
}

///|
pub extend PortError with Eq::{equal}

///|
/// Injectable JSON Schema validation contract.
/// Pure core supplies a built-in zero-dep subset; `adapters/json_schema` wraps `colmugx/json-schema`.
pub(open) trait SchemaValidator {
  fn validate(Self, schema : Json, instance : Json) -> Array[SchemaViolation] raise PortError
}

///|
/// Injectable MCP JSON-RPC transport contract (in-memory mock, chaos proxy, stdio, or HTTP).
pub(open) trait McpTransport {
  fn send(Self, frame : McpFrame) -> McpReply raise PortError
}

///|
/// Injectable deterministic or live LLM provider contract.
pub(open) trait LlmProvider {
  fn model_name(Self) -> String
  fn complete(Self, prompt : String, tools : Array[Json]) -> Json raise PortError
}

///|
/// Injectable token counter contract (heuristic default or `moonbitstack/moontoken` BPE adapter).
pub(open) trait TokenCounter {
  fn count_tokens(Self, text : String) -> Int32
}

///|
/// Injectable offline record/replay cassette lookup contract (e.g. `weopqrst/mooncassette`).
pub(open) trait CassetteStore {
  fn lookup(Self, key : String) -> Json?
  fn record(Self, key : String, response : Json) -> Unit raise PortError
}
