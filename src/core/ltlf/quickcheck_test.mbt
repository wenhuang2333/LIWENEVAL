///|
fn qc_trace_from_bits(bits : Array[Bool]) -> @trace.Trace {
  let events : Array[@trace.TraceEvent] = []
  for i, b in bits {
    events.push({
      seq: i,
      timestamp_ms: i.to_int64() * 10L,
      span_id: "s\{i}",
      parent_span_id: None,
      kind: ToolCall(
        call_id="c\{i}",
        tool=if b { "a" } else { "b" },
        args=Json::empty_object(),
        server=None,
      ),
    })
  }
  {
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
}

///|
fn qc_eval(spec : String, idx : @trace.TraceIndex) -> @ltlf.EvalVerdict {
  let pack = try! @ltlf.compile_spec(spec)
  try! @ltlf.evaluate_rule(pack.rules[0], idx)
}

///|
test "QC #1-3: double negation, future and past bounded/unbounded De Morgan laws" {
  @quickcheck.check(
    (bits : Array[Bool]) => {
      let idx = try! @trace.TraceIndex::build(qc_trace_from_bits(bits))
      let p = "call(\"a\")"
      // #1 Double negation: !!p == p
      let dneg = qc_eval("!!(\{p})", idx).passed == qc_eval(p, idx).passed
      // #2 Future De Morgan: G(p) == !F(!p) and G<=2(p) == !F<=2(!p)
      let f_dm = qc_eval("always (\{p})", idx).passed ==
        qc_eval("!eventually (!(\{p}))", idx).passed
      let fb_dm = qc_eval("always_within(2, \{p})", idx).passed ==
        qc_eval("!eventually_within(2, !(\{p}))", idx).passed
      // #3 Past De Morgan: H(p) == !O(!p) and H<=2(p) == !O<=2(!p)
      let p_dm = qc_eval("always (historically (\{p}))", idx).passed ==
        qc_eval("always (!once (!(\{p})))", idx).passed
      let pb_dm = qc_eval("always (historically_within(2, \{p}))", idx).passed ==
        qc_eval("always (!once_within(2, !(\{p})))", idx).passed
      dneg && f_dm && fb_dm && p_dm && pb_dm
    },
    count=200,
    max_size=20,
    seed=20261213UL,
  )
}

///|
test "QC #4-5: strong/weak Next and Prev duality laws" {
  @quickcheck.check(
    (bits : Array[Bool]) => {
      let idx = try! @trace.TraceIndex::build(qc_trace_from_bits(bits))
      let p = "call(\"a\")"
      // #4 !X!(p) == X(!p) everywhere along the trace
      let next_ok = qc_eval(
          "always (!next (\{p}) <-> weak_next (!(\{p})))",
          idx,
        ).passed
      // #5 !Y(p) == Y?(!p) everywhere along the trace
      let prev_ok = qc_eval(
          "always (!prev (\{p}) <-> weak_prev (!(\{p})))",
          idx,
        ).passed
      next_ok && prev_ok
    },
    count=200,
    max_size=20,
    seed=20261214UL,
  )
}

///|
test "QC #6-7: future and past fixed-point unfolding laws" {
  @quickcheck.check(
    (bits : Array[Bool]) => {
      if bits.is_empty() {
        return true
      }
      let idx = try! @trace.TraceIndex::build(qc_trace_from_bits(bits))
      let p = "call(\"a\")"
      // #6 F(p) == p || X!(F(p)) and G(p) == p && X(G(p))
      let f_uf = qc_eval("eventually (\{p})", idx).passed ==
        qc_eval("(\{p}) || next (eventually (\{p}))", idx).passed
      let g_uf = qc_eval("always (\{p})", idx).passed ==
        qc_eval("(\{p}) && weak_next (always (\{p}))", idx).passed
      // #7 O(p) == p || Y(O(p)), H(p) == p && Y?(H(p)), before(p) == Y(O(p))
      let o_uf = qc_eval(
          "always (once (\{p}) <-> ((\{p}) || prev (once (\{p}))))",
          idx,
        ).passed
      let h_uf = qc_eval(
          "always (historically (\{p}) <-> ((\{p}) && weak_prev (historically (\{p}))))",
          idx,
        ).passed
      let bef = qc_eval("always (before (\{p}) <-> prev (once (\{p})))", idx).passed
      f_uf && g_uf && o_uf && h_uf && bef
    },
    count=200,
    max_size=20,
    seed=20261215UL,
  )
}

///|
test "QC #8: Until, Release, Since, and Triggers duality and unfolding laws" {
  @quickcheck.check(
    (pairs : Array[(Bool, Bool)]) => {
      if pairs.is_empty() {
        return true
      }
      let events : Array[@trace.TraceEvent] = []
      for i, pair in pairs {
        let tool = match pair {
          (true, true) => "ab"
          (true, false) => "a"
          (false, true) => "b"
          (false, false) => "c"
        }
        events.push({
          seq: i,
          timestamp_ms: i.to_int64(),
          span_id: "s\{i}",
          parent_span_id: None,
          kind: ToolCall(
            call_id="c\{i}",
            tool~,
            args=Json::empty_object(),
            server=None,
          ),
        })
      }
      let tr : @trace.Trace = {
        schema_version: 1,
        trace_id: "qc8",
        task_id: "qc8",
        trial_index: 0,
        model: "qc",
        agent_version: "qc",
        metadata: Map([]),
        summary: @trace.compute_summary(events),
        events,
      }
      let idx = try! @trace.TraceIndex::build(tr)
      let p = "(call(\"a\") || call(\"ab\"))"
      let q = "(call(\"b\") || call(\"ab\"))"
      let u_uf = qc_eval("(\{p}) until (\{q})", idx).passed ==
        qc_eval("(\{q}) || ((\{p}) && next ((\{p}) until (\{q})))", idx).passed
      let r_dual = qc_eval("(\{p}) release (\{q})", idx).passed ==
        qc_eval("!(!(\{p}) until !(\{q}))", idx).passed
      let s_uf = qc_eval(
          "always (((\{p}) since (\{q})) <-> ((\{q}) || ((\{p}) && prev ((\{p}) since (\{q})))))",
          idx,
        ).passed
      let t_dual = qc_eval(
          "always (((\{p}) triggers (\{q})) <-> !(!(\{p}) since !(\{q})))",
          idx,
        ).passed
      u_uf && r_dual && s_uf && t_dual
    },
    count=200,
    max_size=15,
    seed=20261216UL,
  )
}

///|
test "QC #9: bounded temporal operators degenerate to unbounded when k >= N - 1" {
  @quickcheck.check(
    (bits : Array[Bool]) => {
      let tr = qc_trace_from_bits(bits)
      let k = if tr.events.is_empty() { 0 } else { tr.events.length() - 1 }
      let idx = try! @trace.TraceIndex::build(tr)
      let p = "call(\"a\")"
      let f_eq = qc_eval("eventually_within(\{k}, \{p})", idx).passed ==
        qc_eval("eventually (\{p})", idx).passed
      let g_eq = qc_eval("always_within(\{k}, \{p})", idx).passed ==
        qc_eval("always (\{p})", idx).passed
      let o_eq = qc_eval(
          "always (once_within(\{k}, \{p}) <-> once (\{p}))",
          idx,
        ).passed
      f_eq && g_eq && o_eq
    },
    count=200,
    max_size=20,
    seed=20261217UL,
  )
}

///|
test "QC #10: proof tree soundness and RV-LTLf OnlineMonitor monotonicity & exact equivalence" {
  @quickcheck.check(
    (bits : Array[Bool]) => {
      let tr = qc_trace_from_bits(bits)
      let idx = try! @trace.TraceIndex::build(tr)
      let specs = [
        "always (!call(\"b\"))", "eventually (call(\"a\"))", "eventually_within(2, call(\"a\"))",
        "always (call(\"a\") -> eventually_within(2, call(\"b\")))",
      ]
      for sp in specs {
        let pack = try! @ltlf.compile_spec(sp)
        let rule = pack.rules[0]
        let offline = try! @ltlf.evaluate_rule(rule, idx)
        if !offline.passed {
          if offline.proof.result != false {
            return false
          }
          for w in offline.witness_steps {
            if w < 0 || w >= tr.events.length() {
              return false
            }
          }
        }
        let mon = @ltlf.OnlineMonitor::new(rule)
        let mut locked : Int32 = 0 // 0=inconclusive, 1=sat, 2=violated
        for ev in tr.events {
          let st = try! mon.feed(ev)
          match (locked, st) {
            (1, Sat) | (2, Violated(..)) => ()
            (1, _) | (2, _) => return false // monotonicity broken!
            (0, Sat) => locked = 1
            (0, Violated(..)) => locked = 2
            (0, Inconclusive) => ()
            _ => return false
          }
        }
        let final_v = try! mon.finish_trace()
        if final_v.passed != offline.passed {
          return false
        }
      }
      true
    },
    count=200,
    max_size=18,
    seed=20261218UL,
  )
}
