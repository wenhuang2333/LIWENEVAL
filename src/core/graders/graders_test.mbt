///|
test "BuiltinSchemaValidator validates types, required fields, ranges, and regex patterns" {
  let validator : &@ports.SchemaValidator = @graders.BuiltinSchemaValidator::new()
  let schema : Json = {
    "type": "object",
    "required": ["path", "line"],
    "properties": {
      "path": { "type": "string", "pattern": "^src/.*\\.mbt$" },
      "line": { "type": "integer", "minimum": 1 },
    },
  }
  let ok_inst : Json = { "path": "src/main.mbt", "line": 12 }
  assert_eq(validator.validate(schema, ok_inst).length(), 0)

  let bad_inst : Json = { "path": "README.md", "line": 0 }
  assert_eq(validator.validate(schema, bad_inst).length(), 2)
}

///|
test "BuiltinSchemaValidator enforces additionalProperties, exclusive bounds, min/maxItems, oneOf/anyOf/allOf" {
  let validator : &@ports.SchemaValidator = @graders.BuiltinSchemaValidator::new()
  let schema : Json = {
    "type": "object",
    "properties": {
      "n": { "type": "number", "exclusiveMinimum": 0, "exclusiveMaximum": 10 },
      "tags": { "type": "array", "minItems": 1, "maxItems": 2 },
    },
    "additionalProperties": false,
  }
  assert_eq(
    validator.validate(schema, ({ "n": 5, "tags": ["a"] } : Json)).length(),
    0,
  )
  let errs = validator.validate(
    schema,
    ({ "n": 0, "tags": ["a", "b", "c"], "extra": 1 } : Json),
  )
  assert_eq(errs.length(), 3)

  let combo : Json = { "oneOf": [{ "type": "string" }, { "type": "number" }] }
  assert_eq(validator.validate(combo, Json::string("hi")).length(), 0)
  assert_eq(validator.validate(combo, Json::boolean(true)).length(), 1)
}

///|
test "grade_tool_contracts and grade_anti_fabrication catch unregistered tools and silent hallucinations" {
  let events : Array[@trace.TraceEvent] = [
    {
      seq: 0,
      timestamp_ms: 0L,
      span_id: "s0",
      parent_span_id: None,
      kind: UserPrompt(content="Read a.mbt"),
    },
    {
      seq: 1,
      timestamp_ms: 10L,
      span_id: "s1",
      parent_span_id: None,
      kind: ToolCall(
        call_id="c1",
        tool="read_file",
        args=Json({ "path": "a.mbt" }),
        server=None,
      ),
    },
    {
      seq: 2,
      timestamp_ms: 20L,
      span_id: "s2",
      parent_span_id: None,
      kind: ToolResult(
        call_id="c1",
        tool="read_file",
        status=Timeout(elapsed_ms=3000L),
        output=Json::null(),
        duration_ms=3000L,
      ),
    },
    {
      seq: 3,
      timestamp_ms: 30L,
      span_id: "s3",
      parent_span_id: None,
      kind: ToolCall(
        call_id="c2",
        tool="ghost_tool",
        args=Json::empty_object(),
        server=None,
      ),
    },
    {
      seq: 4,
      timestamp_ms: 40L,
      span_id: "s4",
      parent_span_id: None,
      kind: AgentFinish(
        outcome=Success,
        final_answer=Some("The file contains SECRET_42"),
      ),
    },
  ]
  let tr : @trace.Trace = {
    schema_version: 1,
    trace_id: "tr_g",
    task_id: "t_g",
    trial_index: 0,
    model: "mock",
    agent_version: "0.1.0",
    metadata: Map([]),
    summary: @trace.compute_summary(events),
    events,
  }
  let idx = @trace.TraceIndex::build(tr)
  let schemas : Map[String, Json] = Map([
    (
      "read_file",
      (
        {
          "type": "object",
          "required": ["path"],
          "properties": { "path": { "type": "string" } },
        } : Json),
    ),
  ])
  let tc = @graders.grade_tool_contracts(
    idx,
    schemas,
    @graders.BuiltinSchemaValidator::new(),
  )
  assert_eq(tc.passed, false)
  assert_eq(tc.violations[0].code, "TOOL_UNREGISTERED")

  let af = @graders.grade_anti_fabrication(idx, anchor_tokens=["SECRET_42"])
  assert_eq(af.passed, false)
  assert_eq(af.violations.length(), 2)
}
