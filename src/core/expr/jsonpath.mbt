///|
/// Errors raised by JSONPath, Regex NFA, or Pattern compilers.
#derive(Eq, Debug, ToJson)
pub(all) suberror ExprError {
  InvalidJsonPath(path~ : String, message~ : String)
  RegexCompileError(pattern~ : String, message~ : String)
  RegexStateLimitExceeded(pattern~ : String, max_states~ : Int32)
}

///|
pub extend ExprError with Eq::{equal}

///|
/// Return a human-readable diagnostic message for an `ExprError`.
pub fn ExprError::message(self : ExprError) -> String {
  match self {
    InvalidJsonPath(path~, message~) => "invalid JSONPath '\{path}': \{message}"
    RegexCompileError(pattern~, message~) =>
      "invalid regex '\{pattern}': \{message}"
    RegexStateLimitExceeded(pattern~, max_states~) =>
      "regex '\{pattern}' exceeded max NFA states (\{max_states})"
  }
}

///|
/// A compiled RFC 9535 subset JSONPath segment.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum PathSegment {
  Field(String)
  Index(Int32)
  Slice(start~ : Int32?, end~ : Int32?, step~ : Int32?)
  Wildcard
  Descendant(String)
  DescendantWildcard
  Union(Array[PathSegment])
}

///|
pub extend PathSegment with Eq::{equal}

///|
/// Pre-parsed JSONPath query.
#derive(Eq, Debug)
pub struct JsonPath {
  raw : String
  segments : Array[PathSegment]
}

///|
pub extend JsonPath with Eq::{equal}

///|
/// Construct a single-field `JsonPath` without parsing.
pub fn JsonPath::single_field(name : String) -> JsonPath {
  { raw: name, segments: [Field(name)], }
}

///|
fn parse_single_selector(
  inner : String,
  src : String,
) -> PathSegment raise ExprError {
  if inner == "*" {
    return Wildcard
  }
  if (inner.has_prefix("'") && inner.has_suffix("'") && inner.length() >= 2) ||
    (inner.has_prefix("\"") && inner.has_suffix("\"") && inner.length() >= 2) {
    return Field(inner[1:inner.length() - 1].to_owned())
  }
  if inner.contains(":") {
    let parts : Array[String] = []
    for p in inner.split(":") {
      parts.push(p.trim().to_owned())
    }
    if parts.length() < 2 || parts.length() > 3 {
      raise InvalidJsonPath(
        path=src,
        message="invalid slice selector: \{inner}",
      )
    }
    let start : Int32? = if parts[0].is_empty() {
      None
    } else {
      match parse_int_simple(parts[0]) {
        Some(v) => Some(v)
        None =>
          raise InvalidJsonPath(
            path=src,
            message="invalid slice start: \{parts[0]}",
          )
      }
    }
    let end : Int32? = if parts[1].is_empty() {
      None
    } else {
      match parse_int_simple(parts[1]) {
        Some(v) => Some(v)
        None =>
          raise InvalidJsonPath(
            path=src,
            message="invalid slice end: \{parts[1]}",
          )
      }
    }
    let step : Int32? = if parts.length() == 3 && !parts[2].is_empty() {
      match parse_int_simple(parts[2]) {
        Some(v) => Some(v)
        None =>
          raise InvalidJsonPath(
            path=src,
            message="invalid slice step: \{parts[2]}",
          )
      }
    } else {
      None
    }
    return Slice(start~, end~, step~)
  }
  match parse_int_simple(inner) {
    Some(idx) => Index(idx)
    None =>
      raise InvalidJsonPath(
        path=src,
        message="invalid bracket selector: \{inner}",
      )
  }
}

///|
fn split_selectors(inner : String) -> Array[String] {
  let out : Array[String] = []
  let chars = inner.to_array()
  let mut start = 0
  let mut in_quote : Char? = None
  for i, c in chars {
    match in_quote {
      Some(q) => if c == q { in_quote = None }
      None =>
        if c == '\'' || c == '"' {
          in_quote = Some(c)
        } else if c == ',' {
          out.push(String::from_array(chars[start:i]).trim().to_owned())
          start = i + 1
        }
    }
  }
  out.push(String::from_array(chars[start:chars.length()]).trim().to_owned())
  out
}

///|
/// Parse a dotted or `$`-prefixed JSONPath subset expression (e.g. `$.args.path`, `$.items[*].id`, `$.arr[0:5:2]`).
pub fn parse_jsonpath(src : String) -> JsonPath raise ExprError {
  let trimmed = src.trim().to_owned()
  if trimmed.is_empty() {
    raise InvalidJsonPath(path=src, message="empty jsonpath")
  }
  let body = if trimmed == "$" {
    return { raw: "$", segments: [], }
  } else if trimmed.has_prefix("$..") {
    trimmed[1:].to_owned()
  } else if trimmed.has_prefix("$.") {
    trimmed[2:].to_owned()
  } else if trimmed.has_prefix("$") {
    trimmed[1:].to_owned()
  } else {
    trimmed
  }
  let segs : Array[PathSegment] = []
  let chars = body.to_array()
  let mut i = 0
  while i < chars.length() {
    if chars[i] == '.' {
      if i + 1 < chars.length() && chars[i + 1] == '.' {
        i += 2
        let start = i
        while i < chars.length() && chars[i] != '.' && chars[i] != '[' {
          i += 1
        }
        let name = String::from_array(chars[start:i])
        if name.is_empty() {
          raise InvalidJsonPath(path=src, message="missing key after '..'")
        }
        if name == "*" {
          segs.push(DescendantWildcard)
        } else {
          segs.push(Descendant(name))
        }
      } else {
        i += 1
      }
    } else if chars[i] == '[' {
      i += 1
      let start = i
      let mut in_quote : Char? = None
      while i < chars.length() {
        let ch = chars[i]
        match in_quote {
          Some(q) => {
            if ch == q {
              in_quote = None
            }
            i += 1
          }
          None =>
            if ch == '\'' || ch == '"' {
              in_quote = Some(ch)
              i += 1
            } else if ch == ']' {
              break
            } else {
              i += 1
            }
        }
      }
      if i >= chars.length() {
        raise InvalidJsonPath(path=src, message="unclosed '['")
      }
      let inner = String::from_array(chars[start:i]).trim().to_owned()
      i += 1
      let parts = split_selectors(inner)
      if parts.length() == 1 {
        segs.push(parse_single_selector(parts[0], src))
      } else {
        let union_items : Array[PathSegment] = []
        for p in parts {
          union_items.push(parse_single_selector(p, src))
        }
        segs.push(Union(union_items))
      }
    } else {
      let start = i
      while i < chars.length() && chars[i] != '.' && chars[i] != '[' {
        i += 1
      }
      let ident = String::from_array(chars[start:i])
      if ident == "*" {
        segs.push(Wildcard)
      } else if !ident.is_empty() {
        segs.push(Field(ident))
      }
    }
  }
  { raw: src, segments: segs, }
}

///|
fn parse_int_simple(s : String) -> Int32? {
  if s.is_empty() {
    return None
  }
  let chars = s.to_array()
  let mut i = 0
  let mut neg = false
  if chars[0] == '-' {
    neg = true
    i = 1
  }
  if i >= chars.length() {
    return None
  }
  let mut acc = 0
  while i < chars.length() {
    let c = chars[i]
    if c < '0' || c > '9' {
      return None
    }
    acc = acc * 10 + (c.to_int() - '0'.to_int())
    i += 1
  }
  Some(if neg { -acc } else { acc })
}

///|
fn apply_segment(
  node : Json,
  seg : PathSegment,
  max_results : Int32,
  next : Array[Json],
) -> Unit {
  match seg {
    Field(k) => if node is Object(m) && m.get(k) is Some(v) { next.push(v) }
    Index(idx) =>
      if node is Array(arr) {
        let real_idx = if idx < 0 { arr.length() + idx } else { idx }
        if real_idx >= 0 && real_idx < arr.length() {
          next.push(arr[real_idx])
        }
      }
    Slice(start~, end~, step~) =>
      if node is Array(arr) {
        let len = arr.length()
        let st = step.unwrap_or(1)
        if st == 0 || len == 0 {
          return
        }
        let norm = fn(v : Int32) -> Int32 { if v < 0 { len + v } else { v } }
        if st > 0 {
          let lo = match start {
            Some(s) => {
              let ns = norm(s)
              if ns < 0 {
                0
              } else if ns > len {
                len
              } else {
                ns
              }
            }
            None => 0
          }
          let hi = match end {
            Some(e) => {
              let ne = norm(e)
              if ne < 0 {
                0
              } else if ne > len {
                len
              } else {
                ne
              }
            }
            None => len
          }
          let mut idx = lo
          while idx < hi && next.length() < max_results {
            next.push(arr[idx])
            idx += st
          }
        } else {
          let lo = match start {
            Some(s) => {
              let ns = norm(s)
              if ns < -1 {
                -1
              } else if ns >= len {
                len - 1
              } else {
                ns
              }
            }
            None => len - 1
          }
          let hi = match end {
            Some(e) => {
              let ne = norm(e)
              if ne < -1 {
                -1
              } else if ne >= len {
                len - 1
              } else {
                ne
              }
            }
            None => -1
          }
          let mut idx = lo
          while idx > hi && next.length() < max_results {
            next.push(arr[idx])
            idx += st
          }
        }
      }
    Wildcard =>
      match node {
        Array(arr) =>
          for x in arr {
            if next.length() < max_results {
              next.push(x)
            }
          }
        Object(m) => {
          let keys : Array[String] = []
          for k, _ in m {
            keys.push(k)
          }
          keys.sort()
          for k in keys {
            if next.length() < max_results && m.get(k) is Some(v) {
              next.push(v)
            }
          }
        }
        _ => ()
      }
    Descendant(target_key) =>
      collect_descendant(node, target_key, 0, max_results, next)
    DescendantWildcard => collect_descendant_all(node, 0, max_results, next)
    Union(items) =>
      for item in items {
        if next.length() >= max_results {
          break
        }
        apply_segment(node, item, max_results, next)
      }
  }
}

///|
/// Execute a compiled JSONPath against a JSON root with depth/result safety bounds.
pub fn query_jsonpath(
  root : Json,
  path : JsonPath,
  max_results~ : Int32 = 1024,
) -> Array[Json] {
  let mut current : Array[Json] = [root]
  for seg in path.segments {
    let next : Array[Json] = []
    for node in current {
      if next.length() >= max_results {
        break
      }
      apply_segment(node, seg, max_results, next)
    }
    current = next
    if current.is_empty() {
      break
    }
  }
  current
}

///|
fn collect_descendant_all(
  node : Json,
  depth : Int32,
  max_results : Int32,
  out : Array[Json],
) -> Unit {
  if depth > 64 || out.length() >= max_results {
    return
  }
  match node {
    Object(m) => {
      let keys : Array[String] = []
      for k, _ in m {
        keys.push(k)
      }
      keys.sort()
      for k in keys {
        if m.get(k) is Some(v) {
          if out.length() < max_results {
            out.push(v)
          }
          collect_descendant_all(v, depth + 1, max_results, out)
        }
      }
    }
    Array(arr) =>
      for item in arr {
        if out.length() < max_results {
          out.push(item)
        }
        collect_descendant_all(item, depth + 1, max_results, out)
      }
    _ => ()
  }
}

///|
fn collect_descendant(
  node : Json,
  key : String,
  depth : Int32,
  max_results : Int32,
  out : Array[Json],
) -> Unit {
  if depth > 64 || out.length() >= max_results {
    return
  }
  match node {
    Object(m) => {
      if m.get(key) is Some(v) && out.length() < max_results {
        out.push(v)
      }
      let keys : Array[String] = []
      for k, _ in m {
        keys.push(k)
      }
      keys.sort()
      for k in keys {
        if m.get(k) is Some(v) {
          collect_descendant(v, key, depth + 1, max_results, out)
        }
      }
    }
    Array(arr) =>
      for item in arr {
        collect_descendant(item, key, depth + 1, max_results, out)
      }
    _ => ()
  }
}
