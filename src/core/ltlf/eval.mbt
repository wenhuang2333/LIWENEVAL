///|
priv struct EvalCtx {
  idx : @trace.TraceIndex
  rule : CompiledRule
  env_pool : Array[FixedArray[Int32]]
  env_dedup : @hashmap.HashMap[String, Int32]
  memo : @hashmap.HashMap[UInt64, Bool]
  mut fuel : Int32
  max_fuel : Int32
}

///|
fn EvalCtx::new(
  idx : @trace.TraceIndex,
  rule : CompiledRule,
  max_fuel : Int32,
) -> EvalCtx {
  let init_env = FixedArray::make(rule.var_names.length(), -1)
  let dedup : @hashmap.HashMap[String, Int32] = HashMap([])
  dedup.set(env_key(init_env), 0)
  {
    idx,
    rule,
    env_pool: [init_env],
    env_dedup: dedup,
    memo: HashMap([]),
    fuel: max_fuel,
    max_fuel,
  }
}

///|
fn env_key(env : FixedArray[Int32]) -> String {
  let buf = StringBuilder()
  for i, v in env {
    if i > 0 {
      buf.write_char(',')
    }
    buf.write_string(v.to_string())
  }
  buf.to_string()
}

///|
const MAX_BINDINGS : Int32 = 100_000

///|
fn EvalCtx::intern_env(
  self : EvalCtx,
  env : FixedArray[Int32],
) -> Int32 raise LtlfError {
  let k = env_key(env)
  match self.env_dedup.get(k) {
    Some(id) => id
    None => {
      if self.env_pool.length() >= MAX_BINDINGS {
        raise DomainLimitExceeded(
          rule_name=self.rule.name,
          max_bindings=MAX_BINDINGS,
        )
      }
      let id = self.env_pool.length()
      self.env_pool.push(env)
      self.env_dedup.set(k, id)
      id
    }
  }
}

///|
fn make_memo_key(node_id : Int32, step : Int32, env_id : Int32) -> UInt64 {
  (node_id.to_uint64() << 40) | (step.to_uint64() << 20) | env_id.to_uint64()
}

///|
fn EvalCtx::consume_fuel(self : EvalCtx, step : Int32) -> Unit raise LtlfError {
  self.fuel -= 1
  if self.fuel < 0 {
    raise FuelExhausted(rule_name=self.rule.name, max_fuel=self.max_fuel, step~)
  }
}

///|
fn EvalCtx::env_to_map(self : EvalCtx, env_id : Int32) -> Map[String, Json] {
  let out : Map[String, Json] = Map([])
  let env = self.env_pool[env_id]
  for i in 0..<env.length() {
    let vid = env[i]
    if vid >= 0 && self.idx.interner.get_raw(vid) is Some(j) {
      out[self.rule.var_names[i]] = j
    }
  }
  out
}

///|
fn match_pattern_val(
  ctx : EvalCtx,
  val : Json,
  pat : @expr.ValuePattern,
  env : FixedArray[Int32],
) -> FixedArray[Int32]? {
  match pat {
    Wildcard => Some(env)
    Var(slot~, ..) => {
      let vid = ctx.idx.interner.intern(val).0
      if env[slot] == -1 {
        let next = env.copy()
        next[slot] = vid
        Some(next)
      } else if env[slot] == vid {
        Some(env)
      } else {
        None
      }
    }
    Literal(expected) => if val == expected { Some(env) } else { None }
    Compare(op~, rhs~) => {
      let rhs_val : Json? = match rhs {
        Const(j) => Some(j)
        BoundVar(slot~, ..) =>
          if env[slot] >= 0 {
            ctx.idx.interner.get_raw(env[slot])
          } else {
            None
          }
      }
      match rhs_val {
        Some(rv) =>
          if @expr.compare_json(val, op, rv) {
            Some(env)
          } else {
            None
          }
        None => None
      }
    }
    Contains(substr~) =>
      match val {
        String(s) => if s.contains(substr) { Some(env) } else { None }
        _ => None
      }
    StartsWith(prefix~) =>
      match val {
        String(s) => if s.has_prefix(prefix) { Some(env) } else { None }
        _ => None
      }
    EndsWith(suffix~) =>
      match val {
        String(s) => if s.has_suffix(suffix) { Some(env) } else { None }
        _ => None
      }
    RegexMatch(compiled~) =>
      match val {
        String(s) => if compiled.is_match(s) { Some(env) } else { None }
        _ => None
      }
    GlobMatch(pattern~) =>
      match val {
        String(s) => if @expr.glob_match(pattern, s) { Some(env) } else { None }
        _ => None
      }
    InSet(values~) => if values.contains(val) { Some(env) } else { None }
    Exists(expected~) => if expected { Some(env) } else { None }
    TypeIs(kind~) =>
      if @expr.json_type_of(val) == kind {
        Some(env)
      } else {
        None
      }
    Not(inner) =>
      match match_pattern_val(ctx, val, inner, env) {
        Some(_) => None
        None => Some(env)
      }
    AllOf(pats) => {
      let mut cur = env
      for p in pats {
        match match_pattern_val(ctx, val, p, cur) {
          Some(next) => cur = next
          None => return None
        }
      }
      Some(cur)
    }
    AnyOf(pats) => {
      for p in pats {
        if match_pattern_val(ctx, val, p, env) is Some(next) {
          return Some(next)
        }
      }
      None
    }
  }
}

///|
fn EvalCtx::extract_event_root(
  self : EvalCtx,
  step : Int32,
  from_call : Bool,
) -> Json {
  let ev = self.idx.trace.events[step]
  if from_call {
    match self.idx.linked_call(step) {
      Some(call_ev) =>
        match call_ev.kind {
          ToolCall(args~, ..) => args
          _ => Json::null()
        }
      None => Json::null()
    }
  } else {
    match ev.kind {
      ToolCall(args~, ..) => args
      ToolResult(status~, output~, duration_ms~, ..) => {
        let status_str = match status {
          Ok => "Ok"
          ToolError(..) => "ToolError"
          Timeout(..) => "Timeout"
          PermissionDenied(..) => "PermissionDenied"
          ChaosInjected(..) => "ChaosInjected"
        }
        let m : Map[String, Json] = Map([
          ("status", Json::string(status_str)),
          ("output", output),
          ("duration_ms", Json::number(duration_ms.to_double())),
        ])
        Json::object(m)
      }
      LlmTurn(text~, prompt_tokens~, completion_tokens~, finish_reason~, ..) =>
        Json::object(
          Map([
            ("text", Json::string(text)),
            ("prompt_tokens", Json::number(prompt_tokens.to_double())),
            ("completion_tokens", Json::number(completion_tokens.to_double())),
            ("finish_reason", Json::string(finish_reason)),
          ]),
        )
      McpNotification(params~, ..) => params
      AgentFinish(outcome~, final_answer~) => {
        let oc = match outcome {
          Success => "Success"
          GracefulAbort(..) => "GracefulAbort"
          Failed(..) => "Failed"
          BudgetExceeded(..) => "BudgetExceeded"
          GuardrailAborted(..) => "GuardrailAborted"
        }
        Json::object(
          Map([
            ("outcome", Json::string(oc)),
            (
              "final_answer",
              match final_answer {
                Some(s) => Json::string(s)
                None => Json::null()
              },
            ),
          ]),
        )
      }
      _ => Json::null()
    }
  }
}

///|
fn EvalCtx::match_atom_envs(
  self : EvalCtx,
  pred : EventPredicate,
  step : Int32,
  env_id : Int32,
) -> Array[Int32] raise LtlfError {
  let ev = self.idx.trace.events[step]
  let kind_ok = match (pred.kind, ev.kind) {
    (AnyEvent, _) => true
    (Call, ToolCall(..)) => true
    (Result, ToolResult(..)) => true
    (Turn, LlmTurn(..)) => true
    (Notify, McpNotification(..)) => true
    (Finish, AgentFinish(..)) => true
    _ => false
  }
  if !kind_ok {
    return []
  }

  let mut envs : Array[FixedArray[Int32]] = [self.env_pool[env_id]]

  // Match tool / notification method name
  if pred.tool_pattern is Some(tpat) {
    let tval : Json? = match ev.kind {
      ToolCall(tool~, ..) => Some(Json::string(tool))
      ToolResult(tool~, ..) => Some(Json::string(tool))
      McpNotification(method_name~, ..) => Some(Json::string(method_name))
      _ => None
    }
    match tval {
      None => return []
      Some(tv) => {
        let next : Array[FixedArray[Int32]] = []
        for e in envs {
          if match_pattern_val(self, tv, tpat, e) is Some(e2) {
            next.push(e2)
          }
        }
        envs = next
        if envs.is_empty() {
          return []
        }
      }
    }
  }

  // Match call_id
  if pred.call_id_pattern is Some(cpat) {
    let cid_val : Json? = match ev.kind {
      ToolCall(call_id~, ..) => Some(Json::string(call_id))
      ToolResult(call_id~, ..) => Some(Json::string(call_id))
      _ => None
    }
    match cid_val {
      None => return []
      Some(cv) => {
        let next : Array[FixedArray[Int32]] = []
        for e in envs {
          if match_pattern_val(self, cv, cpat, e) is Some(e2) {
            next.push(e2)
          }
        }
        envs = next
        if envs.is_empty() {
          return []
        }
      }
    }
  }

  // Match each field constraint or variable guard
  for c in pred.constraints {
    let next : Array[FixedArray[Int32]] = []
    match c {
      FieldMatch(from_call~, path~, pattern~) => {
        let root = self.extract_event_root(step, from_call)
        let values = @expr.query_jsonpath(root, path)
        for e in envs {
          for v in values {
            if match_pattern_val(self, v, pattern, e) is Some(e2) {
              next.push(e2)
            }
          }
        }
      }
      VarGuard(lhs_slot~, op~, rhs~, ..) =>
        for e in envs {
          if e[lhs_slot] >= 0 &&
            self.idx.interner.get_raw(e[lhs_slot]) is Some(lv) {
            let rv_opt : Json? = match rhs {
              Const(j) => Some(j)
              BoundVar(slot~, ..) =>
                if e[slot] >= 0 {
                  self.idx.interner.get_raw(e[slot])
                } else {
                  None
                }
            }
            if rv_opt is Some(rv) && @expr.compare_json(lv, op, rv) {
              next.push(e)
            }
          }
        }
    }
    envs = next
    if envs.is_empty() {
      return []
    }
  }

  let out : Array[Int32] = []
  for e in envs {
    out.push(self.intern_env(e))
  }
  out
}

///|
fn EvalCtx::bind_node_envs(
  self : EvalCtx,
  node_id : Int32,
  step : Int32,
  env_id : Int32,
) -> Array[Int32] raise LtlfError {
  match self.rule.nodes[node_id] {
    Atom(pred) => self.match_atom_envs(pred, step, env_id)
    BindAnd(left~, right~) | And(left~, right~) => {
      let left_envs = self.bind_node_envs(left, step, env_id)
      let out : Array[Int32] = []
      for le in left_envs {
        for re in self.bind_node_envs(right, step, le) {
          out.push(re)
        }
      }
      out
    }
    _ => if self.eval_node(node_id, step, env_id) { [env_id] } else { [] }
  }
}

///|
fn EvalCtx::eval_node(
  self : EvalCtx,
  node_id : Int32,
  step : Int32,
  env_id : Int32,
) -> Bool raise LtlfError {
  self.consume_fuel(step)
  let key = make_memo_key(node_id, step, env_id)
  if self.memo.get(key) is Some(cached) {
    return cached
  }
  let n = self.idx.trace.events.length()
  let res = match self.rule.nodes[node_id] {
    True => true
    False => false
    Atom(pred) => !self.match_atom_envs(pred, step, env_id).is_empty()
    Budget(max_steps~, max_tokens~, max_errors~, max_chaos~) => {
      let s = self.idx.trace.summary
      let ok_s = match max_steps {
        Some(lim) => s.total_steps <= lim
        None => true
      }
      let ok_t = match max_tokens {
        Some(lim) => s.total_tokens <= lim
        None => true
      }
      let ok_e = match max_errors {
        Some(lim) => s.total_tool_errors <= lim
        None => true
      }
      let ok_c = match max_chaos {
        Some(lim) => s.total_chaos_faults <= lim
        None => true
      }
      ok_s && ok_t && ok_e && ok_c
    }
    RepeatCall(threshold~, same_args~, tool_filter~) => {
      let run_len = if same_args {
        self.idx.consecutive_same_call[step]
      } else {
        self.idx.consecutive_same_tool[step]
      }
      let filter_ok = match (tool_filter, self.idx.trace.events[step].kind) {
        (None, _) => true
        (Some(tf), ToolCall(tool~, ..)) => tool == tf
        _ => false
      }
      filter_ok && run_len >= threshold
    }
    Not(child~) => !self.eval_node(child, step, env_id)
    And(left~, right~) =>
      self.eval_node(left, step, env_id) && self.eval_node(right, step, env_id)
    Or(left~, right~) =>
      self.eval_node(left, step, env_id) || self.eval_node(right, step, env_id)
    BindImplies(left~, right~) => {
      let envs = self.bind_node_envs(left, step, env_id)
      let mut ok = true
      for e in envs {
        if !self.eval_node(right, step, e) {
          ok = false
          break
        }
      }
      ok
    }
    BindAnd(left~, right~) => {
      let envs = self.bind_node_envs(left, step, env_id)
      let mut ok = false
      for e in envs {
        if self.eval_node(right, step, e) {
          ok = true
          break
        }
      }
      ok
    }
    Next(child~, strong~) =>
      if step + 1 >= n {
        !strong
      } else {
        self.eval_node(child, step + 1, env_id)
      }
    Prev(child~, strong~) =>
      if step <= 0 {
        !strong
      } else {
        self.eval_node(child, step - 1, env_id)
      }
    Eventually(child~, bound~) => {
      let hi = match bound {
        Some(k) => if step + k < n - 1 { step + k } else { n - 1 }
        None => n - 1
      }
      let mut found = false
      for j in step..<=hi {
        if self.eval_node(child, j, env_id) {
          found = true
          break
        }
      }
      found
    }
    Always(child~, bound~) => {
      let hi = match bound {
        Some(k) => if step + k < n - 1 { step + k } else { n - 1 }
        None => n - 1
      }
      let mut ok = true
      for j in step..<=hi {
        if !self.eval_node(child, j, env_id) {
          ok = false
          break
        }
      }
      ok
    }
    Once(child~, bound~, strict~) => {
      let hi = if strict { step - 1 } else { step }
      if hi < 0 {
        false
      } else {
        let lo = match bound {
          Some(k) => if step - k > 0 { step - k } else { 0 }
          None => 0
        }
        let mut found = false
        for j in lo..<=hi {
          if self.eval_node(child, j, env_id) {
            found = true
            break
          }
        }
        found
      }
    }
    Historically(child~, bound~) => {
      let lo = match bound {
        Some(k) => if step - k > 0 { step - k } else { 0 }
        None => 0
      }
      let mut ok = true
      for j in lo..<=step {
        if !self.eval_node(child, j, env_id) {
          ok = false
          break
        }
      }
      ok
    }
    Until(left~, right~, weak~) => {
      let mut ok = false
      let mut left_holds_all = true
      for j in step..<n {
        if self.eval_node(right, j, env_id) {
          ok = true
          break
        }
        if !self.eval_node(left, j, env_id) {
          left_holds_all = false
          break
        }
      }
      ok || (weak && left_holds_all)
    }
    Release(left~, right~) => {
      // phi R psi === !(!phi U !psi)
      let mut ok = true
      for j in step..<n {
        if !self.eval_node(right, j, env_id) {
          ok = false
          break
        }
        if self.eval_node(left, j, env_id) {
          break
        }
      }
      ok
    }
    Since(left~, right~) => {
      let mut ok = false
      let mut j = step
      while j >= 0 {
        if self.eval_node(right, j, env_id) {
          ok = true
          break
        }
        if !self.eval_node(left, j, env_id) {
          break
        }
        j -= 1
      }
      ok
    }
    Triggers(left~, right~) => {
      let mut ok = true
      let mut j = step
      while j >= 0 {
        if !self.eval_node(right, j, env_id) {
          ok = false
          break
        }
        if self.eval_node(left, j, env_id) {
          break
        }
        j -= 1
      }
      ok
    }
  }
  self.memo.set(key, res)
  res
}

///|
fn EvalCtx::find_near_miss_notes(
  self : EvalCtx,
  node_id : Int32,
  lo : Int32,
  hi : Int32,
) -> Array[ProofNode] {
  let notes : Array[ProofNode] = []
  if hi < lo || hi < 0 {
    return notes
  }
  let target_pred : EventPredicate? = match self.rule.nodes[node_id] {
    Atom(p) => Some(p)
    _ => None
  }
  guard target_pred is Some(pred) else { return notes }
  let want_tool : String? = match pred.tool_pattern {
    Some(Literal(String(s))) => Some(s)
    _ => None
  }
  let n = self.idx.trace.events.length()
  let clamped_lo = if lo < 0 { 0 } else { lo }
  let clamped_hi = if hi >= n { n - 1 } else { hi }
  for j in clamped_lo..<=clamped_hi {
    if notes.length() >= 3 {
      break
    }
    let ev = self.idx.trace.events[j]
    match (pred.kind, ev.kind) {
      (Result, ToolResult(tool~, status~, ..)) =>
        if want_tool is None || want_tool == Some(tool) {
          let st_str = match status {
            Ok => "Ok"
            ToolError(message~, ..) => "ToolError(\{message})"
            Timeout(elapsed_ms~) => "Timeout(\{elapsed_ms}ms)"
            PermissionDenied(reason~) => "PermissionDenied(\{reason})"
            ChaosInjected(rule_id~, fault_kind~, ..) =>
              "ChaosInjected(rule=\{rule_id}, kind=\{fault_kind})"
          }
          let call_hint = match self.idx.result_to_call[j] {
            -1 => ""
            cs => " (linked call at step \{cs})"
          }
          notes.push({
            op: "NearMiss",
            step: j,
            result: false,
            summary: "Near-miss at step \{j}\{call_hint}: result(\"\{tool}\") had status=\{st_str}",
            bindings: Map([]),
            children: [],
          })
        }
      (Call, ToolCall(tool~, ..)) =>
        if want_tool is None || want_tool == Some(tool) {
          notes.push({
            op: "NearMiss",
            step: j,
            result: false,
            summary: "Near-miss at step \{j}: call(\"\{tool}\") matched tool name but failed field constraints",
            bindings: Map([]),
            children: [],
          })
        }
      _ => ()
    }
  }
  notes
}

///|
fn EvalCtx::extract_proof(
  self : EvalCtx,
  node_id : Int32,
  step : Int32,
  env_id : Int32,
  witness : Array[Int32],
) -> ProofNode raise LtlfError {
  let result = self.eval_node(node_id, step, env_id)
  let bindings = self.env_to_map(env_id)
  let n = self.idx.trace.events.length()
  match self.rule.nodes[node_id] {
    Always(child~, bound~) => {
      let hi = match bound {
        Some(k) => if step + k < n - 1 { step + k } else { n - 1 }
        None => n - 1
      }
      if !result {
        for j in step..<=hi {
          if !self.eval_node(child, j, env_id) {
            witness.push(j)
            let cproof = self.extract_proof(child, j, env_id, witness)
            return {
              op: "Always",
              step,
              result: false,
              summary: "Always [\{step}..\{hi}] violated at step \{j}",
              bindings,
              children: [cproof],
            }
          }
        }
      }
      {
        op: "Always",
        step,
        result,
        summary: "Always [\{step}..\{hi}] satisfied",
        bindings,
        children: [],
      }
    }
    Eventually(child~, bound~) => {
      let hi = match bound {
        Some(k) => if step + k < n - 1 { step + k } else { n - 1 }
        None => n - 1
      }
      if result {
        for j in step..<=hi {
          if self.eval_node(child, j, env_id) {
            let cproof = self.extract_proof(child, j, env_id, witness)
            return {
              op: "Eventually",
              step,
              result: true,
              summary: "Eventually [\{step}..\{hi}] satisfied at step \{j}",
              bindings,
              children: [cproof],
            }
          }
        }
        {
          op: "Eventually",
          step,
          result: true,
          summary: "Eventually [\{step}..\{hi}] satisfied",
          bindings,
          children: [],
        }
      } else {
        let near = self.find_near_miss_notes(child, step, hi)
        {
          op: "Eventually",
          step,
          result: false,
          summary: "Eventually [\{step}..\{hi}] found no matching event",
          bindings,
          children: near,
        }
      }
    }
    BindImplies(left~, right~) => {
      if !result {
        let envs = self.bind_node_envs(left, step, env_id)
        for e in envs {
          if !self.eval_node(right, step, e) {
            witness.push(step)
            let lproof = self.extract_proof(left, step, e, witness)
            let rproof = self.extract_proof(right, step, e, witness)
            return {
              op: "BindImplies",
              step,
              result: false,
              summary: "Antecedent matched at step \{step} but consequent failed",
              bindings: self.env_to_map(e),
              children: [lproof, rproof],
            }
          }
        }
      }
      {
        op: "BindImplies",
        step,
        result,
        summary: "Implication satisfied at step \{step}",
        bindings,
        children: [],
      }
    }
    And(left~, right~) =>
      if !result {
        if !self.eval_node(left, step, env_id) {
          let lp = self.extract_proof(left, step, env_id, witness)
          {
            op: "And",
            step,
            result: false,
            summary: "Left conjunct failed at step \{step}",
            bindings,
            children: [lp],
          }
        } else {
          let rp = self.extract_proof(right, step, env_id, witness)
          {
            op: "And",
            step,
            result: false,
            summary: "Right conjunct failed at step \{step}",
            bindings,
            children: [rp],
          }
        }
      } else {
        {
          op: "And",
          step,
          result: true,
          summary: "Both conjuncts satisfied at step \{step}",
          bindings,
          children: [],
        }
      }
    Or(left~, right~) =>
      if !result {
        let lp = self.extract_proof(left, step, env_id, witness)
        let rp = self.extract_proof(right, step, env_id, witness)
        {
          op: "Or",
          step,
          result: false,
          summary: "Both disjuncts failed at step \{step}",
          bindings,
          children: [lp, rp],
        }
      } else {
        {
          op: "Or",
          step,
          result: true,
          summary: "Disjunction satisfied at step \{step}",
          bindings,
          children: [],
        }
      }
    Not(child~) => {
      let cproof = self.extract_proof(child, step, env_id, witness)
      {
        op: "Not",
        step,
        result,
        summary: if result {
          "Negated formula did not match at step \{step}"
        } else {
          "Forbidden subformula matched at step \{step}"
        },
        bindings,
        children: [cproof],
      }
    }
    Once(child~, bound~, strict~) => {
      let hi = if strict { step - 1 } else { step }
      let lo = match bound {
        Some(k) => if step - k > 0 { step - k } else { 0 }
        None => 0
      }
      let op_name = if strict { "Before" } else { "Once" }
      if !result {
        let near = self.find_near_miss_notes(child, lo, hi)
        {
          op: op_name,
          step,
          result: false,
          summary: "\{op_name} [\{lo}..\{hi}] found no matching prior event",
          bindings,
          children: near,
        }
      } else {
        {
          op: op_name,
          step,
          result: true,
          summary: "\{op_name} [\{lo}..\{hi}] satisfied",
          bindings,
          children: [],
        }
      }
    }
    Until(left~, right~, weak~) =>
      if !result {
        for j in step..<n {
          if self.eval_node(right, j, env_id) {
            break
          }
          if !self.eval_node(left, j, env_id) {
            witness.push(j)
            let lp = self.extract_proof(left, j, env_id, witness)
            return {
              op: if weak {
                "WeakUntil"
              } else {
                "Until"
              },
              step,
              result: false,
              summary: "Left operand failed at step \{j} before right operand held",
              bindings,
              children: [lp],
            }
          }
        }
        {
          op: if weak {
            "WeakUntil"
          } else {
            "Until"
          },
          step,
          result: false,
          summary: "Right operand never held in [\{step}..\{n - 1}]",
          bindings,
          children: [],
        }
      } else {
        {
          op: if weak {
            "WeakUntil"
          } else {
            "Until"
          },
          step,
          result: true,
          summary: "Until satisfied from step \{step}",
          bindings,
          children: [],
        }
      }
    RepeatCall(threshold~, same_args~, ..) =>
      if result {
        witness.push(step)
        let mut collected = 1
        let mut j = step - 1
        while j >= 0 && collected < threshold {
          if self.idx.trace.events[j].kind is ToolCall(..) {
            witness.push(j)
            collected += 1
          }
          j -= 1
        }
        let mode_label = if same_args { "same args" } else { "same tool" }
        {
          op: "RepeatCall",
          step,
          result: true,
          summary: "Repeated tool call (\{mode_label}) hit threshold \{threshold} at step \{step}",
          bindings,
          children: [],
        }
      } else {
        {
          op: "RepeatCall",
          step,
          result: false,
          summary: "Repeat threshold not met at step \{step}",
          bindings,
          children: [],
        }
      }
    Budget(max_steps~, max_tokens~, max_errors~, max_chaos~) => {
      let mut summary = if result {
        "Resource budget satisfied"
      } else {
        "Resource budget exceeded"
      }
      if !result {
        let s = self.idx.trace.summary
        if max_tokens is Some(lim) && s.total_tokens > lim {
          if self.idx.first_token_exceed_step(lim) is Some(st) {
            witness.push(st)
            summary = "Token budget (\{lim}) first exceeded at step \{st}"
          }
        } else if max_steps is Some(lim) && s.total_steps > lim {
          witness.push(lim)
          summary = "Step budget (\{lim}) exceeded (total=\{s.total_steps})"
        } else if max_errors is Some(lim) && s.total_tool_errors > lim {
          summary = "Tool error budget (\{lim}) exceeded (total=\{s.total_tool_errors})"
        } else if max_chaos is Some(lim) && s.total_chaos_faults > lim {
          summary = "Chaos fault budget (\{lim}) exceeded (total=\{s.total_chaos_faults})"
        }
      }
      { op: "Budget", step: -1, result, summary, bindings, children: [], }
    }
    Atom(pred) => {
      let kind_label = match pred.kind {
        Call => "call"
        Result => "result"
        Turn => "turn"
        Notify => "notify"
        Finish => "finish"
        AnyEvent => "any_event"
      }
      {
        op: "Atom(\{kind_label})",
        step,
        result,
        summary: if result {
          "Atom(\{kind_label}) matched at step \{step}"
        } else {
          "Atom(\{kind_label}) did not match at step \{step}"
        },
        bindings,
        children: [],
      }
    }
    _ =>
      {
        op: "Node",
        step,
        result,
        summary: if result {
          "Satisfied at step \{step}"
        } else {
          "Violated at step \{step}"
        },
        bindings,
        children: [],
      }
  }
}

///|
/// Evaluate a compiled FO-LTLf+P rule over an indexed finite trace.
pub fn evaluate_rule(
  rule : CompiledRule,
  idx : @trace.TraceIndex,
  max_fuel~ : Int32 = 1_000_000,
  explain_pass~ : Bool = false,
) -> EvalVerdict raise LtlfError {
  let n = idx.trace.events.length()
  if n == 0 {
    let passed = eval_empty_trace(rule, rule.root_id)
    return {
      rule_name: rule.name,
      severity: rule.severity,
      passed,
      bindings: Map([]),
      witness_steps: [],
      proof: {
        op: "EmptyTrace",
        step: -1,
        result: passed,
        summary: if passed {
          "Vacuously satisfied on empty trace"
        } else {
          "Violated on empty trace"
        },
        bindings: Map([]),
        children: [],
      },
      fuel_used: 0,
    }
  }
  let ctx = EvalCtx::new(idx, rule, max_fuel)
  let passed = ctx.eval_node(rule.root_id, 0, 0)
  let witness : Array[Int32] = []
  let proof = if passed && !explain_pass {
    {
      op: "Root",
      step: 0,
      result: true,
      summary: "Rule `\{rule.name}` satisfied across \{n} steps",
      bindings: Map([]),
      children: [],
    }
  } else {
    ctx.extract_proof(rule.root_id, 0, 0, witness)
  }
  witness.sort()
  let dedup_witness : Array[Int32] = []
  for w in witness {
    if dedup_witness.is_empty() ||
      dedup_witness[dedup_witness.length() - 1] != w {
      dedup_witness.push(w)
    }
  }
  let trigger_bindings : Map[String, Json] = Map([])
  collect_proof_bindings(proof, trigger_bindings)
  {
    rule_name: rule.name,
    severity: rule.severity,
    passed,
    bindings: trigger_bindings,
    witness_steps: dedup_witness,
    proof,
    fuel_used: max_fuel - ctx.fuel,
  }
}

///|
fn collect_proof_bindings(node : ProofNode, out : Map[String, Json]) -> Unit {
  for k, v in node.bindings {
    if !out.contains(k) {
      out[k] = v
    }
  }
  for child in node.children {
    collect_proof_bindings(child, out)
  }
}

///|
fn eval_empty_trace(rule : CompiledRule, node_id : Int32) -> Bool {
  match rule.nodes[node_id] {
    True | Always(..) | Historically(..) | Budget(..) => true
    Next(strong~, ..) | Prev(strong~, ..) => !strong
    False
    | Atom(_)
    | Eventually(..)
    | Once(..)
    | RepeatCall(..)
    | Until(..)
    | Since(..) => false
    Not(child~) => !eval_empty_trace(rule, child)
    And(left~, right~) | BindAnd(left~, right~) =>
      eval_empty_trace(rule, left) && eval_empty_trace(rule, right)
    Or(left~, right~) =>
      eval_empty_trace(rule, left) || eval_empty_trace(rule, right)
    BindImplies(left~, right~) =>
      !eval_empty_trace(rule, left) || eval_empty_trace(rule, right)
    Release(left~, right~) | Triggers(left~, right~) =>
      eval_empty_trace(rule, right) || eval_empty_trace(rule, left)
  }
}

///|
/// Convenience helper to evaluate every rule in a `CompiledRulePack` against a trace.
pub fn evaluate_pack(
  pack : CompiledRulePack,
  idx : @trace.TraceIndex,
  max_fuel~ : Int32 = 1_000_000,
  explain_pass~ : Bool = false,
) -> Array[EvalVerdict] raise LtlfError {
  let out : Array[EvalVerdict] = []
  for rule in pack.rules {
    out.push(evaluate_rule(rule, idx, max_fuel~, explain_pass~))
  }
  out
}
