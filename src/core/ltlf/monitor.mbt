///|
/// Stateful RV-LTLf three-valued online prefix monitor for live streaming guardrails.
pub struct OnlineMonitor {
  priv rule : CompiledRule
  priv events : Array[@trace.TraceEvent]
  priv mut status : OnlineStatus
}

///|
/// Create a new streaming online monitor for a single compiled safety/bounded-liveness rule.
pub fn OnlineMonitor::new(rule : CompiledRule) -> OnlineMonitor {
  { rule, events: [], status: Inconclusive, }
}

///|
/// Feed the next observed `TraceEvent` into the monitor and return its sound three-valued verdict.
pub fn OnlineMonitor::feed(
  self : OnlineMonitor,
  event : @trace.TraceEvent,
  max_fuel~ : Int32 = 200_000,
) -> OnlineStatus raise LtlfError {
  match self.status {
    Sat | Violated(..) => return self.status
    Inconclusive => ()
  }
  self.events.push(event)
  let prefix_trace : @trace.Trace = {
    schema_version: 1,
    trace_id: "live_prefix",
    task_id: "live",
    trial_index: 0,
    model: "live",
    agent_version: "live",
    metadata: Map([]),
    summary: @trace.compute_summary(self.events),
    events: self.events,
  }
  let idx = @trace.TraceIndex::build(prefix_trace) catch {
    _ => return Inconclusive
  }
  let root = self.rule.root_id
  let node = self.rule.nodes[root]
  // 1) Pure-past safety `Always(inner)` with no future ops: any prefix failure is permanent.
  if is_pure_past_safety(self.rule, root) {
    let verdict = evaluate_rule(self.rule, idx, max_fuel~)
    if !verdict.passed {
      self.status = Violated(verdict~)
    }
    return self.status
  }
  // 2) Monotonic `Budget(...)`: once cumulative totals exceed limits, violation is permanent.
  if node is Budget(..) {
    let verdict = evaluate_rule(self.rule, idx, max_fuel~)
    if !verdict.passed {
      self.status = Violated(verdict~)
    }
    return self.status
  }
  // 3) Pure-past root formula evaluated at step 0 is settled after step 0.
  if has_no_future(self.rule, root) {
    let verdict = evaluate_rule(self.rule, idx, max_fuel~)
    if verdict.passed {
      self.status = Sat
    } else {
      self.status = Violated(verdict~)
    }
    return self.status
  }
  // 4) Top-level `Eventually(inner, bound=...)` where `inner` is pure-past:
  //    satisfaction is permanent; bounded miss past deadline is permanent violation!
  match node {
    Eventually(child~, bound~) if has_no_future(self.rule, child) => {
      let verdict = evaluate_rule(self.rule, idx, max_fuel~)
      if verdict.passed {
        self.status = Sat
      } else if bound is Some(k) && self.events.length() - 1 >= k {
        self.status = Violated(verdict~)
      }
    }
    // 5) Top-level bounded response `Always(BindImplies(left, Eventually(right, bound=Some(k))))`
    //    where left/right are pure-past: if any step `i` with `i + k <= last` fails its window,
    //    violation is permanent regardless of future extensions.
    Always(child=inner_id, bound=None) =>
      match self.rule.nodes[inner_id] {
        BindImplies(left~, right=ev_id) if has_no_future(self.rule, left) =>
          match self.rule.nodes[ev_id] {
            Eventually(child=resp, bound=Some(k)) if has_no_future(
                self.rule,
                resp,
              ) => {
              let last = self.events.length() - 1
              if last >= k {
                let ctx = EvalCtx::new(idx, self.rule, max_fuel)
                let settled_hi = last - k
                for i in 0..<=settled_hi {
                  let ok = ctx.eval_node(inner_id, i, 0)
                  if !ok {
                    let verdict = evaluate_rule(self.rule, idx, max_fuel~)
                    if !verdict.passed {
                      self.status = Violated(verdict~)
                    }
                    break
                  }
                }
              }
            }
            _ => ()
          }
        _ => ()
      }
    _ => ()
  }
  self.status
}

///|
/// Finalize the trace stream and settle any `Inconclusive` status to exact offline verdict.
pub fn OnlineMonitor::finish_trace(
  self : OnlineMonitor,
  max_fuel~ : Int32 = 1_000_000,
) -> EvalVerdict raise LtlfError {
  match self.status {
    Violated(verdict~) => verdict
    _ => {
      let full_trace : @trace.Trace = {
        schema_version: 1,
        trace_id: "live_final",
        task_id: "live",
        trial_index: 0,
        model: "live",
        agent_version: "live",
        metadata: Map([]),
        summary: @trace.compute_summary(self.events),
        events: self.events,
      }
      let idx = @trace.TraceIndex::build(full_trace) catch {
        _ =>
          return {
            rule_name: self.rule.name,
            severity: self.rule.severity,
            passed: false,
            bindings: Map([]),
            witness_steps: [],
            proof: {
              op: "MonitorError",
              step: -1,
              result: false,
              summary: "Invalid event sequence fed into OnlineMonitor",
              bindings: Map([]),
              children: [],
            },
            fuel_used: 0,
          }
      }
      evaluate_rule(self.rule, idx, max_fuel~)
    }
  }
}

///|
fn is_pure_past_safety(rule : CompiledRule, node_id : Int32) -> Bool {
  match rule.nodes[node_id] {
    Always(child~, bound=None) => has_no_future(rule, child)
    _ => false
  }
}

///|
fn has_no_future(rule : CompiledRule, node_id : Int32) -> Bool {
  match rule.nodes[node_id] {
    Next(..) | Eventually(..) | Always(..) | Until(..) | Release(..) => false
    Not(child~)
    | Prev(child~, ..)
    | Once(child~, ..)
    | Historically(child~, ..) => has_no_future(rule, child)
    And(left~, right~)
    | Or(left~, right~)
    | BindImplies(left~, right~)
    | BindAnd(left~, right~)
    | Since(left~, right~)
    | Triggers(left~, right~) =>
      has_no_future(rule, left) && has_no_future(rule, right)
    _ => true
  }
}
