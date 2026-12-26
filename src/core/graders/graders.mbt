///|
/// Structured violation item reported by a deterministic grader.
#derive(Eq, Debug, ToJson)
pub(all) struct GraderViolation {
  step : Int32
  code : String
  message : String
}

///|
pub extend GraderViolation with Eq::{equal}

///|
/// Standardized output of any deterministic grader in `core/graders`.
#derive(Eq, Debug, ToJson)
pub(all) struct GraderResult {
  grader_name : String
  passed : Bool
  score : Double
  violations : Array[GraderViolation]
}

///|
pub extend GraderResult with Eq::{equal}

///|
/// Zero-dependency built-in JSON Schema subset validator implementing `@ports.SchemaValidator`.
/// Covers `type`, `required`, `properties`, `additionalProperties`, `items`, `enum`, `const`,
/// `minimum`, `maximum`, `minLength`, `maxLength`, and `pattern` (via linear-time Thompson NFA).
pub struct BuiltinSchemaValidator {}

///|
/// Construct the default zero-dependency JSON Schema subset validator.
pub fn BuiltinSchemaValidator::new() -> BuiltinSchemaValidator {
  BuiltinSchemaValidator::{ }
}

///|
pub impl @ports.SchemaValidator for BuiltinSchemaValidator with fn validate(
  _self,
  schema,
  instance,
) {
  let violations : Array[@ports.SchemaViolation] = []
  validate_node(schema, instance, "$", "#", violations)
  violations
}

///|
fn validate_node(
  schema : Json,
  instance : Json,
  inst_path : String,
  sch_path : String,
  out : Array[@ports.SchemaViolation],
) -> Unit {
  guard schema is Object(sm) else { return }
  if sm.get("type") is Some(String(expected_ty)) {
    let actual_ty = match @expr.json_type_of(instance) {
      Null => "null"
      Bool => "boolean"
      Number => "number"
      String => "string"
      Array => "array"
      Object => "object"
    }
    let ok = actual_ty == expected_ty ||
      (
        expected_ty == "integer" &&
        instance is Number(n, ..) &&
        n.to_int64().to_double() == n
      )
    if !ok {
      out.push({
        instance_path: inst_path,
        schema_path: "\{sch_path}/type",
        message: "expected type '\{expected_ty}', got '\{actual_ty}'",
      })
    }
  }
  if sm.get("const") is Some(expected_val) && instance != expected_val {
    out.push({
      instance_path: inst_path,
      schema_path: "\{sch_path}/const",
      message: "value does not match const constraint",
    })
  }
  if sm.get("enum") is Some(Array(allowed)) && !allowed.contains(instance) {
    out.push({
      instance_path: inst_path,
      schema_path: "\{sch_path}/enum",
      message: "value not in enum set",
    })
  }
  match instance {
    String(s) => {
      if sm.get("minLength") is Some(Number(min_l, ..)) &&
        s.length().to_double() < min_l {
        out.push({
          instance_path: inst_path,
          schema_path: "\{sch_path}/minLength",
          message: "string shorter than minLength",
        })
      }
      if sm.get("maxLength") is Some(Number(max_l, ..)) &&
        s.length().to_double() > max_l {
        out.push({
          instance_path: inst_path,
          schema_path: "\{sch_path}/maxLength",
          message: "string longer than maxLength",
        })
      }
      if sm.get("pattern") is Some(String(pat)) {
        try @expr.compile_regex(pat) catch {
          _ => ()
        } noraise {
          re =>
            if !re.is_match(s) {
              out.push({
                instance_path: inst_path,
                schema_path: "\{sch_path}/pattern",
                message: "string does not match pattern '\{pat}'",
              })
            }
        }
      }
    }
    Number(n, ..) => {
      if sm.get("minimum") is Some(Number(lo, ..)) && n < lo {
        out.push({
          instance_path: inst_path,
          schema_path: "\{sch_path}/minimum",
          message: "number below minimum",
        })
      }
      if sm.get("exclusiveMinimum") is Some(Number(lo, ..)) && n <= lo {
        out.push({
          instance_path: inst_path,
          schema_path: "\{sch_path}/exclusiveMinimum",
          message: "number not greater than exclusiveMinimum",
        })
      }
      if sm.get("maximum") is Some(Number(hi, ..)) && n > hi {
        out.push({
          instance_path: inst_path,
          schema_path: "\{sch_path}/maximum",
          message: "number above maximum",
        })
      }
      if sm.get("exclusiveMaximum") is Some(Number(hi, ..)) && n >= hi {
        out.push({
          instance_path: inst_path,
          schema_path: "\{sch_path}/exclusiveMaximum",
          message: "number not less than exclusiveMaximum",
        })
      }
    }
    Object(om) => {
      if sm.get("required") is Some(Array(reqs)) {
        for r in reqs {
          if r is String(rk) && !om.contains(rk) {
            out.push({
              instance_path: inst_path,
              schema_path: "\{sch_path}/required",
              message: "missing required property '\{rk}'",
            })
          }
        }
      }
      let props_opt : Map[String, Json]? = match sm.get("properties") {
        Some(Object(p)) => Some(p)
        _ => None
      }
      if props_opt is Some(props) {
        for k, prop_schema in props {
          if om.get(k) is Some(v) {
            validate_node(
              prop_schema,
              v,
              "\{inst_path}.\{k}",
              "\{sch_path}/properties/\{k}",
              out,
            )
          }
        }
      }
      if sm.get("additionalProperties") is Some(addl) {
        for k, v in om {
          let declared = match props_opt {
            Some(props) => props.contains(k)
            None => false
          }
          if !declared {
            match addl {
              False =>
                out.push({
                  instance_path: "\{inst_path}.\{k}",
                  schema_path: "\{sch_path}/additionalProperties",
                  message: "unexpected additional property '\{k}'",
                })
              Object(_) =>
                validate_node(
                  addl,
                  v,
                  "\{inst_path}.\{k}",
                  "\{sch_path}/additionalProperties",
                  out,
                )
              _ => ()
            }
          }
        }
      }
    }
    Array(arr) => {
      if sm.get("minItems") is Some(Number(lo, ..)) &&
        arr.length().to_double() < lo {
        out.push({
          instance_path: inst_path,
          schema_path: "\{sch_path}/minItems",
          message: "array shorter than minItems",
        })
      }
      if sm.get("maxItems") is Some(Number(hi, ..)) &&
        arr.length().to_double() > hi {
        out.push({
          instance_path: inst_path,
          schema_path: "\{sch_path}/maxItems",
          message: "array longer than maxItems",
        })
      }
      if sm.get("items") is Some(item_schema) {
        for i, item in arr {
          validate_node(
            item_schema,
            item,
            "\{inst_path}[\{i}]",
            "\{sch_path}/items",
            out,
          )
        }
      }
    }
    _ => ()
  }
  if sm.get("allOf") is Some(Array(subs)) {
    for idx, sub in subs {
      validate_node(sub, instance, inst_path, "\{sch_path}/allOf/\{idx}", out)
    }
  }
  if sm.get("anyOf") is Some(Array(subs)) {
    let mut matched = false
    for sub in subs {
      let tmp : Array[@ports.SchemaViolation] = []
      validate_node(sub, instance, inst_path, sch_path, tmp)
      if tmp.is_empty() {
        matched = true
        break
      }
    }
    if !matched {
      out.push({
        instance_path: inst_path,
        schema_path: "\{sch_path}/anyOf",
        message: "instance did not match any schema in anyOf",
      })
    }
  }
  if sm.get("oneOf") is Some(Array(subs)) {
    let mut matches = 0
    for sub in subs {
      let tmp : Array[@ports.SchemaViolation] = []
      validate_node(sub, instance, inst_path, sch_path, tmp)
      if tmp.is_empty() {
        matches += 1
      }
    }
    if matches != 1 {
      out.push({
        instance_path: inst_path,
        schema_path: "\{sch_path}/oneOf",
        message: "instance must match exactly one schema in oneOf (matched \{matches})",
      })
    }
  }
}

///|
/// Detect consecutive identical tool-call retries and ABAB thrashing cycles.
pub fn grade_loop_thrashing(
  idx : @trace.TraceIndex,
  max_consecutive~ : Int32 = 3,
  detect_abab~ : Bool = true,
) -> GraderResult {
  let violations : Array[GraderViolation] = []
  let call_sigs : Array[(Int32, UInt64)] = []
  for i, ev in idx.trace.events {
    if ev.kind is ToolCall(tool~, ..) {
      if idx.consecutive_same_call[i] >= max_consecutive {
        violations.push({
          step: i,
          code: "LOOP_EXACT_REPEAT",
          message: "tool '\{tool}' repeated \{idx.consecutive_same_call[i]} times with identical arguments",
        })
      }
      call_sigs.push((i, idx.call_signature_hash[i]))
    }
  }
  if detect_abab && call_sigs.length() >= 4 {
    for k in 3..<call_sigs.length() {
      if call_sigs[k].1 == call_sigs[k - 2].1 &&
        call_sigs[k - 1].1 == call_sigs[k - 3].1 &&
        call_sigs[k].1 != call_sigs[k - 1].1 {
        violations.push({
          step: call_sigs[k].0,
          code: "LOOP_ABAB_THRASH",
          message: "detected period-2 ABAB oscillation ending at step \{call_sigs[k].0}",
        })
      }
    }
  }
  let passed = violations.is_empty()
  {
    grader_name: "loop_thrashing",
    passed,
    score: if passed {
      1.0
    } else {
      0.0
    },
    violations,
  }
}

///|
/// Grade trace resource usage against step, token, error, and cost limits.
pub fn grade_budget(
  idx : @trace.TraceIndex,
  max_steps? : Int32,
  max_tokens? : Int32,
  max_errors? : Int32,
  max_cost_usd? : Double,
) -> GraderResult {
  let violations : Array[GraderViolation] = []
  let s = idx.trace.summary
  if max_steps is Some(lim) && s.total_steps > lim {
    violations.push({
      step: lim,
      code: "BUDGET_STEPS",
      message: "total steps \{s.total_steps} exceeded limit \{lim}",
    })
  }
  if max_tokens is Some(lim) && s.total_tokens > lim {
    let first = idx.first_token_exceed_step(lim).unwrap_or(-1)
    violations.push({
      step: first,
      code: "BUDGET_TOKENS",
      message: "total tokens \{s.total_tokens} exceeded limit \{lim} (first exceeded at step \{first})",
    })
  }
  if max_errors is Some(lim) && s.total_tool_errors > lim {
    violations.push({
      step: -1,
      code: "BUDGET_ERRORS",
      message: "total tool errors \{s.total_tool_errors} exceeded limit \{lim}",
    })
  }
  if max_cost_usd is Some(lim) && s.total_cost_usd > lim {
    violations.push({
      step: -1,
      code: "BUDGET_COST",
      message: "total cost \{s.total_cost_usd} exceeded limit \{lim}",
    })
  }
  let passed = violations.is_empty()
  {
    grader_name: "budget",
    passed,
    score: if passed {
      1.0
    } else {
      0.0
    },
    violations,
  }
}

///|
/// Validate every `ToolCall` in a trace against registered MCP tool schemas.
/// Flags unregistered (hallucinated) tool names and schema violations.
pub fn grade_tool_contracts(
  idx : @trace.TraceIndex,
  tool_schemas : Map[String, Json],
  validator : &@ports.SchemaValidator,
) -> GraderResult raise @ports.PortError {
  let violations : Array[GraderViolation] = []
  let mut checked = 0
  let mut valid_calls = 0
  for i, ev in idx.trace.events {
    if ev.kind is ToolCall(tool~, args~, ..) {
      checked += 1
      match tool_schemas.get(tool) {
        None =>
          violations.push({
            step: i,
            code: "TOOL_UNREGISTERED",
            message: "call to unregistered tool '\{tool}'",
          })
        Some(schema) => {
          let errs = validator.validate(schema, args)
          if errs.is_empty() {
            valid_calls += 1
          } else {
            for e in errs {
              violations.push({
                step: i,
                code: "TOOL_SCHEMA_INVALID",
                message: "tool '\{tool}' \{e.instance_path}: \{e.message}",
              })
            }
          }
        }
      }
    }
  }
  let passed = violations.is_empty()
  let score = if checked == 0 {
    1.0
  } else {
    valid_calls.to_double() / checked.to_double()
  }
  { grader_name: "tool_contract", passed, score, violations, }
}

///|
/// Anti-fabrication grounding grader: flags `AgentFinish(Success)` when a tool failed
/// (error/timeout/chaos) without subsequent recovery, or when required anchor strings
/// appear in `final_answer` without being grounded in any `Ok` tool output or `UserPrompt`.
pub fn grade_anti_fabrication(
  idx : @trace.TraceIndex,
  anchor_tokens~ : Array[String] = [],
) -> GraderResult {
  let violations : Array[GraderViolation] = []
  let failed_tools : Map[String, Int32] = Map([])
  let ok_tools : Map[String, Bool] = Map([])
  let corpus = StringBuilder()
  let mut finish_step = -1
  let mut finish_success = false
  let mut final_text = ""

  for i, ev in idx.trace.events {
    match ev.kind {
      UserPrompt(content~) => {
        corpus.write_string(content)
        corpus.write_char('\n')
      }
      ToolResult(tool~, status~, output~, ..) =>
        match status {
          Ok => {
            ok_tools[tool] = true
            let _ = failed_tools.remove(tool)
            corpus.write_string(@trace.canonical_json(output))
            corpus.write_char('\n')
          }
          ToolError(..)
          | Timeout(..)
          | PermissionDenied(..)
          | ChaosInjected(..) => failed_tools[tool] = i
        }
      AgentFinish(outcome~, final_answer~) => {
        finish_step = i
        finish_success = outcome is Success
        final_text = final_answer.unwrap_or("")
      }
      _ => ()
    }
  }

  if finish_success {
    for tool, err_step in failed_tools {
      if !ok_tools.get(tool).unwrap_or(false) {
        violations.push({
          step: finish_step,
          code: "UNRECOVERED_TOOL_FAILURE",
          message: "agent claimed Success at step \{finish_step} despite unrecovered failure on tool '\{tool}' (step \{err_step})",
        })
      }
    }
    let grounded = corpus.to_string()
    for anchor in anchor_tokens {
      if !anchor.is_empty() &&
        final_text.contains(anchor) &&
        !grounded.contains(anchor) {
        violations.push({
          step: finish_step,
          code: "UNGROUNDED_ANCHOR",
          message: "final answer mentions '\{anchor}' without any grounding in UserPrompt or Ok tool outputs",
        })
      }
    }
  }
  let passed = violations.is_empty()
  {
    grader_name: "anti_fabrication",
    passed,
    score: if passed {
      1.0
    } else {
      0.0
    },
    violations,
  }
}
