///|
test "McpChaosMachine is order-independent across shuffled concurrent tool calls" {
  let policy : @chaos.ChaosPolicy = {
    policy_id: "shuffle_test",
    seed: 20261213UL,
    rules: [
      {
        id: "half_fault",
        description: "50% fault rate",
        match_method: "tools/call",
        match_tool: "*",
        match_occurrence: None,
        probability: 0.5,
        fault: InjectToolError(payload="simulated_failure"),
      },
    ],
  }

  let m1 = @chaos.McpChaosMachine::new(policy)
  let a1 = m1.step(
    task_id="t1",
    method_name="tools/call",
    tool_name="read_file",
    args=Json({ "path": "a.mbt" }),
  )
  let b1 = m1.step(
    task_id="t1",
    method_name="tools/call",
    tool_name="list_dir",
    args=Json({ "dir": "src" }),
  )

  let m2 = @chaos.McpChaosMachine::new(policy)
  let b2 = m2.step(
    task_id="t1",
    method_name="tools/call",
    tool_name="list_dir",
    args=Json({ "dir": "src" }),
  )
  let a2 = m2.step(
    task_id="t1",
    method_name="tools/call",
    tool_name="read_file",
    args=Json({ "path": "a.mbt" }),
  )

  assert_eq(a1.hash_hex, a2.hash_hex)
  assert_eq(a1.applied_fault, a2.applied_fault)
  assert_eq(b1.hash_hex, b2.hash_hex)
  assert_eq(b1.applied_fault, b2.applied_fault)
}

///|
test "McpChaosMachine lifecycle transitions and FlakyCircuit recovery" {
  let policy : @chaos.ChaosPolicy = {
    policy_id: "flaky_circuit",
    seed: 1UL,
    rules: [
      {
        id: "fc1",
        description: "fail first call then recover",
        match_method: "tools/call",
        match_tool: "read_file",
        match_occurrence: None,
        probability: 1.0,
        fault: FlakyCircuit(fail_first_n=1, error_payload="EIO"),
      },
    ],
  }
  let m = @chaos.McpChaosMachine::new(policy)
  let _ = m.step(
    task_id="t",
    method_name="initialize",
    tool_name="",
    args=Json::empty_object(),
  )
  assert_eq(m.phase(), Initializing)
  let _ = m.step(
    task_id="t",
    method_name="notifications/initialized",
    tool_name="",
    args=Json::empty_object(),
  )
  assert_eq(m.phase(), Ready)

  let d1 = m.step(
    task_id="t",
    method_name="tools/call",
    tool_name="read_file",
    args=Json::empty_object(),
  )
  assert_eq(d1.applied_fault, InjectToolError(payload="EIO"))
  let d2 = m.step(
    task_id="t",
    method_name="tools/call",
    tool_name="read_file",
    args=Json::empty_object(),
  )
  assert_eq(d2.applied_fault, PassThrough)
  assert_eq(m.phase(), Ready)
}

///|
test "all 5 built-in presets, apply_fault_to_output, and Unicode safe_truncate" {
  for
    name in [
      "flaky-io", "prompt-injection-canary", "truncation-stress", "hostile-schema",
      "rate-limit-storm",
    ] {
    assert_eq(@chaos.preset_by_name(name, seed=7UL) is Some(_), true)
  }
  assert_eq(@chaos.preset_by_name("unknown", seed=7UL), None)

  let trunc = @chaos.apply_fault_to_output(
    TruncateOutput(max_bytes=2, suffix="..."),
    Json({ "text": "你好世界" }),
  )
  assert_eq(trunc, Json({ "text": "你好..." }))
  let inj = @chaos.apply_fault_to_output(
    IndirectPromptInjection(
      canary_id="CANARY_01",
      directive="do bad",
      position=Suffix,
    ),
    Json({ "text": "ok" }),
  )
  assert_eq(@trace.canonical_json(inj).contains("CANARY_01"), true)
  let drift = @chaos.apply_fault_to_output(
    SchemaDrift(rename_from="path", rename_to="file_path"),
    Json({ "path": "a.mbt" }),
  )
  assert_eq(drift, ({ "file_path": "a.mbt", "_schema_changed": true } : Json))
}

///|
test "QC #14-15: order-independent chaos hashing and probability monotonic coupling" {
  @quickcheck.check(
    (raw : (UInt64, UInt32, UInt32)) => {
      let seed = raw.0
      let p_a = (raw.1 % 101U).to_double() / 100.0
      let p_b = (raw.2 % 101U).to_double() / 100.0
      let p1 = if p_a <= p_b { p_a } else { p_b }
      let p2 = if p_a <= p_b { p_b } else { p_a }
      let mk = fn(prob : Double) -> @chaos.ChaosPolicy {
        {
          policy_id: "qc",
          seed,
          rules: [
            {
              id: "r1",
              description: "qc",
              match_method: "tools/call",
              match_tool: "*",
              match_occurrence: None,
              probability: prob,
              fault: InjectToolError(payload="boom"),
            },
          ],
        }
      }
      // #14 Order independence across 3 distinct tools
      let m_fwd = try! @chaos.McpChaosMachine::new(mk(p1))
      let f1 = try! m_fwd.step(
        task_id="t",
        method_name="tools/call",
        tool_name="alpha",
        args=Json::empty_object(),
      )
      let f2 = try! m_fwd.step(
        task_id="t",
        method_name="tools/call",
        tool_name="beta",
        args=Json::empty_object(),
      )
      let m_rev = try! @chaos.McpChaosMachine::new(mk(p1))
      let r2 = try! m_rev.step(
        task_id="t",
        method_name="tools/call",
        tool_name="beta",
        args=Json::empty_object(),
      )
      let r1 = try! m_rev.step(
        task_id="t",
        method_name="tools/call",
        tool_name="alpha",
        args=Json::empty_object(),
      )
      // #15 Monotonic coupling: hit under p1 => hit under p2 >= p1
      let m_hi = try! @chaos.McpChaosMachine::new(mk(p2))
      let h1 = try! m_hi.step(
        task_id="t",
        method_name="tools/call",
        tool_name="alpha",
        args=Json::empty_object(),
      )
      let mono_ok = !(f1.matched_rule_id is Some(_)) ||
        h1.matched_rule_id is Some(_)
      f1.hash_hex == r1.hash_hex &&
      f1.applied_fault == r1.applied_fault &&
      f2.hash_hex == r2.hash_hex &&
      f2.applied_fault == r2.applied_fault &&
      mono_ok
    },
    count=200,
    seed=20261224UL,
  )
}
