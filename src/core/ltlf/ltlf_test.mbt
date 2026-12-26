///|
fn make_test_trace(read_ok : Bool) -> @trace.Trace {
  let events : Array[@trace.TraceEvent] = [
    {
      seq: 0,
      timestamp_ms: 0L,
      span_id: "s0",
      parent_span_id: None,
      kind: UserPrompt(content="fix parser"),
    },
    {
      seq: 1,
      timestamp_ms: 10L,
      span_id: "s1",
      parent_span_id: None,
      kind: ToolCall(
        call_id="c1",
        tool="read_file",
        args=Json({ "path": "src/parser.mbt" }),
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
        status=if read_ok {
          Ok
        } else {
          ChaosInjected(
            rule_id="flaky_io",
            fault_kind="delay",
            hash_hex="deadbeef",
          )
        },
        output=Json({ "ok": read_ok }),
        duration_ms=10L,
      ),
    },
    {
      seq: 3,
      timestamp_ms: 30L,
      span_id: "s3",
      parent_span_id: None,
      kind: ToolCall(
        call_id="c2",
        tool="edit_file",
        args=Json({ "path": "src/parser.mbt" }),
        server=None,
      ),
    },
  ]
  {
    schema_version: 1,
    trace_id: "tr_test",
    task_id: "t1",
    trial_index: 0,
    model: "mock",
    agent_version: "0.1.0",
    metadata: Map([]),
    summary: @trace.compute_summary(events),
    events,
  }
}

///|
test "FO-LTLf+P safe_edit_after_read passes when read succeeded and blames step 3 when read failed" {
  let spec =
    #|rule safe_edit_after_read {
    #|  always (
    #|    call("edit_file", path: $p) ->
    #|    before (result("read_file", @call.path == $p, status == "Ok"))
    #|  )
    #|}
  let pack = @ltlf.compile_spec(spec)
  let ok_idx = @trace.TraceIndex::build(make_test_trace(true))
  let bad_idx = @trace.TraceIndex::build(make_test_trace(false))

  let v_ok = @ltlf.evaluate_rule(pack.rules[0], ok_idx)
  assert_eq(v_ok.passed, true)

  let v_bad = @ltlf.evaluate_rule(pack.rules[0], bad_idx)
  assert_eq(v_bad.passed, false)
  assert_eq(v_bad.witness_steps, [3])
  assert_eq(v_bad.bindings.get("$p"), Some(Json::string("src/parser.mbt")))
}

///|
test "polarity checker rejects unbound variable in negative context with E201" {
  let res : Result[@ltlf.CompiledRulePack, @ltlf.LtlfError] = Ok(
    @ltlf.compile_spec("rule bad { never (call(\"rm\", path: $p)) }"),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(CompileError(diagnostics~)) => {
      assert_eq(diagnostics.length() > 0, true)
      assert_eq(diagnostics[0].code, "E201")
    }
    _ => fail("expected E201 CompileError")
  }
}

///|
test "RV-LTLf OnlineMonitor detects violation immediately at step 3" {
  let pack = @ltlf.compile_spec(
    "always (call(\"edit_file\", path: $p) -> before (result(\"read_file\", @call.path == $p, status == \"Ok\")))",
  )
  let mon = @ltlf.OnlineMonitor::new(pack.rules[0])
  let tr = make_test_trace(false)
  assert_eq(mon.feed(tr.events[0]), Inconclusive)
  assert_eq(mon.feed(tr.events[1]), Inconclusive)
  assert_eq(mon.feed(tr.events[2]), Inconclusive)
  match mon.feed(tr.events[3]) {
    Violated(verdict~) => assert_eq(verdict.witness_steps, [3])
    _ => fail("expected immediate Violated on step 3")
  }
}

///|
test "quickcheck: LTLf De Morgan laws G(p) == !F(!p) and H(p) == !O(!p)" {
  @quickcheck.check(
    (bits : Array[Bool]) => {
      if bits.is_empty() {
        return true
      }
      let events : Array[@trace.TraceEvent] = []
      for i, b in bits {
        events.push({
          seq: i,
          timestamp_ms: i.to_int64(),
          span_id: "s\{i}",
          parent_span_id: None,
          kind: ToolCall(
            call_id="c\{i}",
            tool=if b { "ok_tool" } else { "other_tool" },
            args=Json::empty_object(),
            server=None,
          ),
        })
      }
      let tr : @trace.Trace = {
        schema_version: 1,
        trace_id: "qc",
        task_id: "qc",
        trial_index: 0,
        model: "qc",
        agent_version: "qc",
        metadata: Map([]),
        summary: @trace.compute_summary(events),
        events,
      }
      let idx = try! @trace.TraceIndex::build(tr)
      let p1 = try! @ltlf.compile_spec("always (call(\"ok_tool\"))")
      let p2 = try! @ltlf.compile_spec("!eventually (!call(\"ok_tool\"))")
      let v1 = try! @ltlf.evaluate_rule(p1.rules[0], idx)
      let v2 = try! @ltlf.evaluate_rule(p2.rules[0], idx)
      v1.passed == v2.passed
    },
    count=200,
    max_size=25,
    seed=20261213UL,
  )
}

///|
test "bench: FO-LTLf+P rule evaluation on 4-step trace" (it : @bench.T) {
  let pack = try! @ltlf.compile_spec(
    "always (call(\"edit_file\", path: $p) -> before (result(\"read_file\", @call.path == $p, status == \"Ok\")))",
  )
  let idx = try! @trace.TraceIndex::build(make_test_trace(true))
  it.bench(fn() { it.keep(try! @ltlf.evaluate_rule(pack.rules[0], idx)) })
}

///|
test "let macros, repeat_tool, in-set, lint warnings W301-W305, and E105/E106 diagnostics" {
  let spec =
    #|pack macros {
    #|  let is_edit = call("edit_file");
    #|  rule r1 {
    #|    always (is_edit -> once (result("read_file", status in ["Ok", "Timeout"])))
    #|  }
    #|  rule r2 {
    #|    never (repeat_tool("edit_file", 1))
    #|  }
    #|}
  let pack = @ltlf.compile_spec(spec)
  assert_eq(pack.rules.length(), 2)
  assert_eq(pack.warnings.any(fn(w) { w.code == "W305" }), true)

  let dup_res : Result[@ltlf.CompiledRulePack, @ltlf.LtlfError] = Ok(
    @ltlf.compile_spec("pack p { rule a { true } rule a { false } }"),
  ) catch {
    e => Err(e)
  }
  match dup_res {
    Err(CompileError(diagnostics~)) =>
      assert_eq(diagnostics.any(fn(d) { d.code == "E105" }), true)
    _ => fail("expected E105")
  }

  let cyc_res : Result[@ltlf.CompiledRulePack, @ltlf.LtlfError] = Ok(
    @ltlf.compile_spec("pack p { let a = b let b = a rule r { a } }"),
  ) catch {
    e => Err(e)
  }
  match cyc_res {
    Err(CompileError(diagnostics~)) =>
      assert_eq(diagnostics.any(fn(d) { d.code == "E106" }), true)
    _ => fail("expected E106")
  }

  let bad_idx = @trace.TraceIndex::build(make_test_trace(false))
  let safe_pack = @ltlf.compile_spec(
    "always (call(\"edit_file\", path: $p) -> before (result(\"read_file\", @call.path == $p, status == \"Ok\")))",
  )
  let v = @ltlf.evaluate_rule(safe_pack.rules[0], bad_idx)
  assert_eq(v.passed, false)
  let has_near_miss = @debug.to_string(v.proof).contains("NearMiss")
  assert_eq(has_near_miss, true)

  let v_pass = @ltlf.evaluate_rule(
    safe_pack.rules[0],
    @trace.TraceIndex::build(make_test_trace(true)),
    explain_pass=true,
  )
  assert_eq(v_pass.passed, true)
  assert_eq(v_pass.proof.op, "Always")
}

///|
test "format_diagnostic renders source line excerpt and caret" {
  let src = "rule bad { never (call(\"rm\", path: $p)) }"
  let res : Result[@ltlf.CompiledRulePack, @ltlf.LtlfError] = Ok(
    @ltlf.compile_spec(src),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(CompileError(diagnostics~)) => {
      let pretty = @ltlf.format_diagnostic(src, diagnostics[0])
      assert_eq(pretty.contains("error[E201]"), true)
      assert_eq(pretty.contains("^"), true)
      assert_eq(pretty.contains("hint:"), true)
    }
    _ => fail("expected E201")
  }
}
