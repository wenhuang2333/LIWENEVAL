///|
/// Compute deterministic 64-bit FNV-1a hash over UTF-8/code-unit bytes of a string.
pub fn fnv1a_64(text : String) -> UInt64 {
  let mut h = 0xCBF29CE484222325UL
  let prime = 0x100000001B3UL
  for ch in text {
    let cp = ch.to_int().to_uint64()
    h = (h ^ (cp & 0xFFUL)) * prime
    if cp > 0xFFUL {
      h = (h ^ ((cp >> 8) & 0xFFUL)) * prime
      if cp > 0xFFFFUL {
        h = (h ^ ((cp >> 16) & 0xFFUL)) * prime
      }
    }
  }
  h
}

///|
/// Serialize a JSON value into deterministic RFC 8785 (JCS subset) canonical form
/// with lexicographically sorted object keys and normalized `-0.0 -> 0`.
pub fn canonical_json(value : Json) -> String {
  let buf = StringBuilder()
  write_canonical_json(value, buf)
  buf.to_string()
}

///|
fn write_canonical_json(value : Json, buf : StringBuilder) -> Unit {
  match value {
    Null => buf.write_string("null")
    True => buf.write_string("true")
    False => buf.write_string("false")
    Number(n, ..) => {
      let norm = if n == 0.0 { 0.0 } else { n }
      let as_int = norm.to_int64()
      if as_int.to_double() == norm &&
        norm >= -9007199254740991.0 &&
        norm <= 9007199254740991.0 {
        buf.write_string(as_int.to_string())
      } else {
        buf.write_string(norm.to_string())
      }
    }
    String(s) => buf.write_string(Json::string(s).stringify())
    Array(items) => {
      buf.write_char('[')
      for i, item in items {
        if i > 0 {
          buf.write_char(',')
        }
        write_canonical_json(item, buf)
      }
      buf.write_char(']')
    }
    Object(map) => {
      let keys : Array[String] = []
      for k, _ in map {
        keys.push(k)
      }
      keys.sort()
      buf.write_char('{')
      for i, k in keys {
        if i > 0 {
          buf.write_char(',')
        }
        buf.write_string(Json::string(k).stringify())
        buf.write_char(':')
        if map.get(k) is Some(v) {
          write_canonical_json(v, buf)
        }
      }
      buf.write_char('}')
    }
  }
}

///|
/// Compute canonical 64-bit content fingerprint of any JSON value.
pub fn canonical_json_hash(value : Json) -> UInt64 {
  fnv1a_64(canonical_json(value))
}

///|
/// Configuration for canonicalizing and scrubbing volatile/sensitive fields in a trace.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct CanonicalizeConfig {
  strip_fields : Array[String]
  normalize_path_prefixes : Array[(String, String)]
}

///|
pub extend CanonicalizeConfig with Eq::{equal}

///|
/// Default canonicalization configuration stripping common volatile keys.
pub fn CanonicalizeConfig::default_config() -> CanonicalizeConfig {
  {
    strip_fields: ["timestamp", "request_id", "nonce", "created_at"],
    normalize_path_prefixes: [],
  }
}

///|
/// Recursively scrub volatile fields and normalize workspace path prefixes in JSON payloads.
pub fn scrub_json(value : Json, cfg : CanonicalizeConfig) -> Json {
  match value {
    String(s) => {
      let mut out = s
      for pair in cfg.normalize_path_prefixes {
        out = out.replace_all(old=pair.0, new=pair.1)
      }
      Json::string(out)
    }
    Array(items) => Json::array(items.map(fn(x) { scrub_json(x, cfg) }))
    Object(map) => {
      let out : Map[String, Json] = Map([])
      for k, v in map {
        if !cfg.strip_fields.contains(k) {
          out[k] = scrub_json(v, cfg)
        }
      }
      Json::object(out)
    }
    other => other
  }
}

///|
fn rotl64_sip(x : UInt64, b : Int32) -> UInt64 {
  (x << b) | (x >> (64 - b))
}

///|
fn sip_round(
  v0 : Ref[UInt64],
  v1 : Ref[UInt64],
  v2 : Ref[UInt64],
  v3 : Ref[UInt64],
) -> Unit {
  v0.val += v1.val
  v1.val = rotl64_sip(v1.val, 13)
  v1.val = v1.val ^ v0.val
  v0.val = rotl64_sip(v0.val, 32)
  v2.val += v3.val
  v3.val = rotl64_sip(v3.val, 16)
  v3.val = v3.val ^ v2.val
  v0.val += v3.val
  v3.val = rotl64_sip(v3.val, 21)
  v3.val = v3.val ^ v0.val
  v2.val += v1.val
  v1.val = rotl64_sip(v1.val, 17)
  v1.val = v1.val ^ v2.val
  v2.val = rotl64_sip(v2.val, 32)
}

///|
fn string_to_utf8_bytes(text : String) -> Array[Int32] {
  let out : Array[Int32] = []
  for ch in text {
    let cp = ch.to_int()
    if cp <= 0x7F {
      out.push(cp)
    } else if cp <= 0x7FF {
      out.push(0xC0 | (cp >> 6))
      out.push(0x80 | (cp & 0x3F))
    } else if cp <= 0xFFFF {
      out.push(0xE0 | (cp >> 12))
      out.push(0x80 | ((cp >> 6) & 0x3F))
      out.push(0x80 | (cp & 0x3F))
    } else {
      out.push(0xF0 | (cp >> 18))
      out.push(0x80 | ((cp >> 12) & 0x3F))
      out.push(0x80 | ((cp >> 6) & 0x3F))
      out.push(0x80 | (cp & 0x3F))
    }
  }
  out
}

///|
/// Deterministic keyed SipHash-2-4 over UTF-8 bytes (bit-exact across all 4 MoonBit backends).
pub fn siphash_2_4(key0 : UInt64, key1 : UInt64, text : String) -> UInt64 {
  let bytes = string_to_utf8_bytes(text)
  let len = bytes.length()
  let v0 = Ref(key0 ^ 0x736f6d6570736575UL)
  let v1 = Ref(key1 ^ 0x646f72616e646f6dUL)
  let v2 = Ref(key0 ^ 0x6c7967656e657261UL)
  let v3 = Ref(key1 ^ 0x7465646279746573UL)
  let full_blocks = len / 8
  for bi in 0..<full_blocks {
    let off = bi * 8
    let mut m = 0UL
    for j in 0..<8 {
      m = m | (bytes[off + j].to_uint64() << (j * 8))
    }
    v3.val = v3.val ^ m
    sip_round(v0, v1, v2, v3)
    sip_round(v0, v1, v2, v3)
    v0.val = v0.val ^ m
  }
  let mut b = (len.to_uint64() & 0xFFUL) << 56
  let rem_off = full_blocks * 8
  let rem = len - rem_off
  for j in 0..<rem {
    b = b | (bytes[rem_off + j].to_uint64() << (j * 8))
  }
  v3.val = v3.val ^ b
  sip_round(v0, v1, v2, v3)
  sip_round(v0, v1, v2, v3)
  v0.val = v0.val ^ b
  v2.val = v2.val ^ 0xFFUL
  sip_round(v0, v1, v2, v3)
  sip_round(v0, v1, v2, v3)
  sip_round(v0, v1, v2, v3)
  sip_round(v0, v1, v2, v3)
  v0.val ^ v1.val ^ v2.val ^ v3.val
}

///|
fn is_ascii_alnum(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
}

///|
fn is_ascii_upper_digit(c : Char) -> Bool {
  (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
}

///|
fn is_ascii_hex(c : Char) -> Bool {
  (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
}

///|
fn match_prefix_at(chars : Array[Char], i : Int32, prefix : String) -> Bool {
  let p = prefix.to_array()
  if i + p.length() > chars.length() {
    return false
  }
  for k in 0..<p.length() {
    if chars[i + k] != p[k] {
      return false
    }
  }
  true
}

///|
/// Linear-time secret redaction replacing `sk-...`, `ghp_...`, `AKIA...`, and `Bearer <tok>` tokens.
pub fn redact_secrets_text(text : String) -> String {
  let chars = text.to_array()
  let n = chars.length()
  let buf = StringBuilder()
  let mut i = 0
  while i < n {
    let at_boundary = i == 0 || !is_ascii_alnum(chars[i - 1])
    if at_boundary && match_prefix_at(chars, i, "sk-") {
      let mut j = i + 3
      while j < n && is_ascii_alnum(chars[j]) {
        j += 1
      }
      if j - (i + 3) >= 20 {
        buf.write_string("[REDACTED]")
        i = j
        continue
      }
    }
    if at_boundary && match_prefix_at(chars, i, "ghp_") {
      let mut j = i + 4
      while j < n && is_ascii_alnum(chars[j]) {
        j += 1
      }
      if j - (i + 4) >= 30 {
        buf.write_string("[REDACTED]")
        i = j
        continue
      }
    }
    if at_boundary && match_prefix_at(chars, i, "AKIA") {
      let mut j = i + 4
      while j < n && is_ascii_upper_digit(chars[j]) {
        j += 1
      }
      if j - (i + 4) == 16 {
        buf.write_string("[REDACTED]")
        i = j
        continue
      }
    }
    if at_boundary && match_prefix_at(chars, i, "Bearer ") {
      let mut j = i + 7
      while j < n &&
            (
              is_ascii_alnum(chars[j]) ||
              chars[j] == '.' ||
              chars[j] == '_' ||
              chars[j] == '-'
            ) {
        j += 1
      }
      if j - (i + 7) >= 12 {
        buf.write_string("Bearer [REDACTED]")
        i = j
        continue
      }
    }
    buf.write_char(chars[i])
    i += 1
  }
  buf.to_string()
}

///|
fn is_uuid_at(chars : Array[Char], i : Int32) -> Bool {
  if i + 36 > chars.length() {
    return false
  }
  if i > 0 && is_ascii_alnum(chars[i - 1]) {
    return false
  }
  if i + 36 < chars.length() && is_ascii_alnum(chars[i + 36]) {
    return false
  }
  for k in 0..<36 {
    if k == 8 || k == 13 || k == 18 || k == 23 {
      if chars[i + k] != '-' {
        return false
      }
    } else if !is_ascii_hex(chars[i + k]) {
      return false
    }
  }
  true
}

///|
fn replace_uuids_text(
  text : String,
  uuid_map : @hashmap.HashMap[String, String],
) -> String {
  let chars = text.to_array()
  let n = chars.length()
  let buf = StringBuilder()
  let mut i = 0
  while i < n {
    if is_uuid_at(chars, i) {
      let raw = String::from_array(chars[i:i + 36]).to_lower()
      let repl = match uuid_map.get(raw) {
        Some(existing) => existing
        None => {
          let tag = "<UUID_\{uuid_map.length()}>"
          uuid_map.set(raw, tag)
          tag
        }
      }
      buf.write_string(repl)
      i += 36
    } else {
      buf.write_char(chars[i])
      i += 1
    }
  }
  buf.to_string()
}

///|
/// Extended redaction and canonicalization policy matching the frozen wire config.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct RedactionConfig {
  redact_secrets : Bool
  replace_uuids : Bool
  strip_fields : Array[String]
  normalize_path_prefixes : Array[(String, String)]
}

///|
/// Return the default full redaction configuration.
pub fn RedactionConfig::default_config() -> RedactionConfig {
  {
    redact_secrets: true,
    replace_uuids: true,
    strip_fields: ["timestamp", "request_id", "nonce", "created_at"],
    normalize_path_prefixes: [],
  }
}

///|
fn canonicalize_string(
  s : String,
  cfg : RedactionConfig,
  uuid_map : @hashmap.HashMap[String, String],
) -> String {
  let mut out = s
  for pair in cfg.normalize_path_prefixes {
    out = out.replace_all(old=pair.0, new=pair.1)
  }
  if cfg.redact_secrets {
    out = redact_secrets_text(out)
  }
  if cfg.replace_uuids {
    out = replace_uuids_text(out, uuid_map)
  }
  out
}

///|
fn canonicalize_json_with_uuids(
  value : Json,
  cfg : RedactionConfig,
  uuid_map : @hashmap.HashMap[String, String],
) -> Json {
  match value {
    String(s) => Json::string(canonicalize_string(s, cfg, uuid_map))
    Array(items) =>
      Json::array(
        items.map(fn(x) { canonicalize_json_with_uuids(x, cfg, uuid_map) }),
      )
    Object(map) => {
      let keys : Array[String] = []
      for k, _ in map {
        if !cfg.strip_fields.contains(k) {
          keys.push(k)
        }
      }
      keys.sort()
      let out : Map[String, Json] = Map([])
      for k in keys {
        if map.get(k) is Some(v) {
          out[k] = canonicalize_json_with_uuids(v, cfg, uuid_map)
        }
      }
      Json::object(out)
    }
    other => other
  }
}

///|
/// Idempotently canonicalize and redact a JSON value (preserving UUID equivalence classes).
pub fn canonicalize_json(value : Json, cfg : RedactionConfig) -> Json {
  let uuid_map : @hashmap.HashMap[String, String] = HashMap([])
  canonicalize_json_with_uuids(value, cfg, uuid_map)
}

///|
/// Idempotently scrub secrets, normalize path prefixes, and renumber UUIDs across an entire `Trace`.
pub fn canonicalize_trace(trace : Trace, cfg : RedactionConfig) -> Trace {
  let uuid_map : @hashmap.HashMap[String, String] = HashMap([])
  let meta : Map[String, Json] = Map([])
  let mkeys : Array[String] = []
  for k, _ in trace.metadata {
    if !cfg.strip_fields.contains(k) {
      mkeys.push(k)
    }
  }
  mkeys.sort()
  for k in mkeys {
    if trace.metadata.get(k) is Some(v) {
      meta[k] = canonicalize_json_with_uuids(v, cfg, uuid_map)
    }
  }
  let events : Array[TraceEvent] = []
  for ev in trace.events {
    let kind : EventKind = match ev.kind {
      SystemPrompt(content~) =>
        SystemPrompt(content=canonicalize_string(content, cfg, uuid_map))
      UserPrompt(content~) =>
        UserPrompt(content=canonicalize_string(content, cfg, uuid_map))
      LlmTurn(
        text~,
        reasoning~,
        prompt_tokens~,
        completion_tokens~,
        cached_tokens~,
        cost_usd~,
        latency_ms~,
        finish_reason~,
      ) =>
        LlmTurn(
          text=canonicalize_string(text, cfg, uuid_map),
          reasoning=match reasoning {
            Some(r) => Some(canonicalize_string(r, cfg, uuid_map))
            None => None
          },
          prompt_tokens~,
          completion_tokens~,
          cached_tokens~,
          cost_usd~,
          latency_ms~,
          finish_reason~,
        )
      ToolCall(call_id~, tool~, args~, server~) =>
        ToolCall(
          call_id=canonicalize_string(call_id, cfg, uuid_map),
          tool~,
          args=canonicalize_json_with_uuids(args, cfg, uuid_map),
          server~,
        )
      ToolResult(call_id~, tool~, status~, output~, duration_ms~) =>
        ToolResult(
          call_id=canonicalize_string(call_id, cfg, uuid_map),
          tool~,
          status=match status {
            ToolError(code~, message~) =>
              ToolError(
                code~,
                message=canonicalize_string(message, cfg, uuid_map),
              )
            PermissionDenied(reason~) =>
              PermissionDenied(
                reason=canonicalize_string(reason, cfg, uuid_map),
              )
            other => other
          },
          output=canonicalize_json_with_uuids(output, cfg, uuid_map),
          duration_ms~,
        )
      McpNotification(method_name~, params~) =>
        McpNotification(
          method_name~,
          params=canonicalize_json_with_uuids(params, cfg, uuid_map),
        )
      AgentFinish(outcome~, final_answer~) =>
        AgentFinish(
          outcome=match outcome {
            GracefulAbort(reason~) =>
              GracefulAbort(reason=canonicalize_string(reason, cfg, uuid_map))
            Failed(reason~) =>
              Failed(reason=canonicalize_string(reason, cfg, uuid_map))
            other => other
          },
          final_answer=match final_answer {
            Some(a) => Some(canonicalize_string(a, cfg, uuid_map))
            None => None
          },
        )
    }
    events.push({
      seq: ev.seq,
      timestamp_ms: ev.timestamp_ms,
      span_id: canonicalize_string(ev.span_id, cfg, uuid_map),
      parent_span_id: match ev.parent_span_id {
        Some(p) => Some(canonicalize_string(p, cfg, uuid_map))
        None => None
      },
      kind,
    })
  }
  {
    schema_version: trace.schema_version,
    trace_id: canonicalize_string(trace.trace_id, cfg, uuid_map),
    task_id: canonicalize_string(trace.task_id, cfg, uuid_map),
    trial_index: trace.trial_index,
    model: trace.model,
    agent_version: trace.agent_version,
    metadata: meta,
    events,
    summary: trace.summary,
  }
}
