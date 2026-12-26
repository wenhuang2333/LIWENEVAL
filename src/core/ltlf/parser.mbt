///|
priv enum RawFieldConstraint {
  RawFieldBind(
    from_call~ : Bool,
    path~ : String,
    var_name~ : String,
    span~ : Span,
  )
  RawFieldCmp(
    from_call~ : Bool,
    path~ : String,
    op~ : @expr.CmpOp,
    rhs~ : RawOperand,
    span~ : Span,
  )
  RawFieldRegex(
    from_call~ : Bool,
    path~ : String,
    pattern~ : String,
    span~ : Span,
  )
  RawFieldGlob(from_call~ : Bool, path~ : String, pattern~ : String)
  RawFieldContains(from_call~ : Bool, path~ : String, substr~ : String)
  RawFieldIn(
    from_call~ : Bool,
    path~ : String,
    values~ : Array[Json],
    span~ : Span,
  )
  RawVarCmp(
    lhs_var~ : String,
    op~ : @expr.CmpOp,
    rhs~ : RawOperand,
    span~ : Span,
  )
}

///|
priv enum RawOperand {
  RawLit(Json)
  RawVar(String, Span)
}

///|
priv enum RawToolMatch {
  ToolLit(String)
  ToolVar(String, Span)
  ToolWildcard
}

///|
priv enum SurfaceFormula {
  STrue
  SFalse
  SAtom(
    kind~ : PredKind,
    tool~ : RawToolMatch?,
    call_id~ : RawToolMatch?,
    constraints~ : Array[RawFieldConstraint],
  )
  SBudget(
    max_steps~ : Int32?,
    max_tokens~ : Int32?,
    max_errors~ : Int32?,
    max_chaos~ : Int32?,
  )
  SRepeatCall(threshold~ : Int32, same_args~ : Bool, tool_filter~ : String?)
  SNot(SurfaceFormula, Span)
  SAnd(SurfaceFormula, SurfaceFormula)
  SOr(SurfaceFormula, SurfaceFormula)
  SImplies(SurfaceFormula, SurfaceFormula)
  SIff(SurfaceFormula, SurfaceFormula)
  SNext(SurfaceFormula, strong~ : Bool)
  SEventually(SurfaceFormula, bound~ : Int32?)
  SAlways(SurfaceFormula, bound~ : Int32?)
  SUntil(SurfaceFormula, SurfaceFormula, weak~ : Bool)
  SRelease(SurfaceFormula, SurfaceFormula)
  SPrev(SurfaceFormula, strong~ : Bool)
  SOnce(SurfaceFormula, bound~ : Int32?, strict~ : Bool)
  SHistorically(SurfaceFormula, bound~ : Int32?)
  SSince(SurfaceFormula, SurfaceFormula)
  STriggers(SurfaceFormula, SurfaceFormula)
  SMacroRef(name~ : String, span~ : Span)
}

///|
priv struct MacroDef {
  name : String
  body : SurfaceFormula
  span : Span
}

///|
priv struct RawRule {
  name : String
  severity : RuleSeverity
  description : String
  body : SurfaceFormula
}

///|
priv struct Parser {
  tokens : Array[Token]
  mut pos : Int32
  diags : Array[Diagnostic]
}

///|
fn Parser::peek(self : Parser) -> Token {
  if self.pos < self.tokens.length() {
    self.tokens[self.pos]
  } else {
    self.tokens[self.tokens.length() - 1]
  }
}

///|
fn Parser::advance(self : Parser) -> Token {
  let tok = self.peek()
  if self.pos + 1 < self.tokens.length() {
    self.pos += 1
  }
  tok
}

///|
fn Parser::expect_ident(self : Parser, what : String) -> String {
  let tok = self.peek()
  match tok.kind {
    Ident(s) => {
      let _ = self.advance()
      s
    }
    _ => {
      self.diags.push({
        code: "E102",
        severity: Error,
        message: "expected \{what}",
        span: tok.span,
        hint: None,
      })
      "<missing>"
    }
  }
}

///|
fn Parser::eat_kind(
  self : Parser,
  expected : String,
  pred : (TokKind) -> Bool,
) -> Bool {
  let tok = self.peek()
  if pred(tok.kind) {
    let _ = self.advance()
    true
  } else {
    self.diags.push({
      code: "E102",
      severity: Error,
      message: "expected \{expected}",
      span: tok.span,
      hint: None,
    })
    false
  }
}

///|
fn edit_distance(a : String, b : String) -> Int32 {
  let ca = a.to_array()
  let cb = b.to_array()
  let m = ca.length()
  let n = cb.length()
  let dp = FixedArray::make((m + 1) * (n + 1), 0)
  let cols = n + 1
  for i in 0..<=m {
    dp[i * cols] = i
  }
  for j in 0..<=n {
    dp[j] = j
  }
  for i in 1..<=m {
    for j in 1..<=n {
      let cost = if ca[i - 1] == cb[j - 1] { 0 } else { 1 }
      let del = dp[(i - 1) * cols + j] + 1
      let ins = dp[i * cols + (j - 1)] + 1
      let sub = dp[(i - 1) * cols + (j - 1)] + cost
      let mut best = if del < ins { del } else { ins }
      if sub < best {
        best = sub
      }
      dp[i * cols + j] = best
    }
  }
  dp[m * cols + n]
}

///|
fn suggest_keyword(ident : String) -> String? {
  let candidates = [
    "always", "never", "eventually", "eventually_within", "always_within", "next",
    "weak_next", "prev", "weak_prev", "once", "once_within", "before", "before_within",
    "historically", "historically_within", "until", "weak_until", "release", "since",
    "triggers", "call", "result", "turn", "notify", "finish", "any_event", "budget",
    "repeat_same_call", "repeat_tool", "true", "false", "not",
  ]
  let mut best_name : String? = None
  let mut best_dist = 4
  for c in candidates {
    let d = edit_distance(ident, c)
    if d < best_dist {
      best_dist = d
      best_name = Some(c)
    }
  }
  match best_name {
    Some(s) => Some("did you mean '\{s}'?")
    None => None
  }
}

///|
fn Parser::parse_program(
  self : Parser,
) -> (String, Array[MacroDef], Array[RawRule]) {
  let macros : Array[MacroDef] = []
  let rules : Array[RawRule] = []
  let mut pack_name = "default"
  match self.peek().kind {
    Ident("pack") => {
      let _ = self.advance()
      pack_name = self.expect_ident("pack name")
      let _ = self.eat_kind("'{'", fn(k) { k is LBrace })
      while !(self.peek().kind is RBrace) && !(self.peek().kind is Eof) {
        if self.peek().kind is Ident("let") {
          macros.push(self.parse_let())
        } else {
          rules.push(self.parse_rule())
        }
      }
      let _ = self.eat_kind("'}'", fn(k) { k is RBrace })
    }
    Ident("rule") | Ident("let") | At =>
      while !(self.peek().kind is Eof) {
        if self.peek().kind is Ident("let") {
          macros.push(self.parse_let())
        } else {
          rules.push(self.parse_rule())
        }
      }
    _ => {
      // Bare single-formula shorthand (for testing::assert_ltlf / Playground quick edits)
      let body = self.parse_formula(0)
      rules.push({
        name: "inline_rule",
        severity: Error,
        description: "",
        body,
      })
    }
  }
  (pack_name, macros, rules)
}

///|
fn Parser::parse_let(self : Parser) -> MacroDef {
  let tok = self.advance()
  let name = self.expect_ident("macro name")
  let _ = self.eat_kind("'='", fn(k) { k is Eq })
  let body = self.parse_formula(0)
  if self.peek().kind is Semicolon {
    let _ = self.advance()
  }
  { name, body, span: tok.span, }
}

///|
fn Parser::parse_rule(self : Parser) -> RawRule {
  let mut severity : RuleSeverity = Error
  let mut description = ""
  while self.peek().kind is At {
    let _ = self.advance()
    let attr = self.expect_ident("attribute name")
    let _ = self.eat_kind("'('", fn(k) { k is LParen })
    let val = match self.peek().kind {
      StrLit(s) => {
        let _ = self.advance()
        s
      }
      _ => ""
    }
    let _ = self.eat_kind("')'", fn(k) { k is RParen })
    if attr == "severity" {
      severity = match val {
        "info" => Info
        "warn" => Warn
        "critical" => Critical
        _ => Error
      }
    } else if attr == "description" {
      description = val
    }
  }
  let _ = self.eat_kind("'rule'", fn(k) { k is Ident("rule") })
  let name = self.expect_ident("rule name")
  let _ = self.eat_kind("'{'", fn(k) { k is LBrace })
  let body = self.parse_formula(0)
  let _ = self.eat_kind("'}'", fn(k) { k is RBrace })
  { name, severity, description, body, }
}

///|
fn infix_bp(kind : TokKind) -> (Int32, Int32)? {
  match kind {
    Iff => Some((10, 10))
    Arrow => Some((20, 19))
    OrOr => Some((30, 31))
    AndAnd => Some((40, 41))
    Ident("until")
    | Ident("weak_until")
    | Ident("release")
    | Ident("since")
    | Ident("triggers") => Some((50, 49))
    _ => None
  }
}

///|
fn Parser::parse_formula(self : Parser, min_bp : Int32) -> SurfaceFormula {
  let mut lhs = self.parse_prefix()
  while true {
    let tok = self.peek()
    match infix_bp(tok.kind) {
      None => break
      Some((lbp, rbp)) => {
        if lbp < min_bp {
          break
        }
        let op_tok = self.advance()
        let rhs = self.parse_formula(rbp)
        lhs = match op_tok.kind {
          Arrow => SImplies(lhs, rhs)
          Iff => SIff(lhs, rhs)
          OrOr => SOr(lhs, rhs)
          AndAnd => SAnd(lhs, rhs)
          Ident("until") => SUntil(lhs, rhs, weak=false)
          Ident("weak_until") => SUntil(lhs, rhs, weak=true)
          Ident("release") => SRelease(lhs, rhs)
          Ident("since") => SSince(lhs, rhs)
          Ident("triggers") => STriggers(lhs, rhs)
          _ => lhs
        }
      }
    }
  }
  lhs
}

///|
fn Parser::parse_prefix(self : Parser) -> SurfaceFormula {
  let tok = self.peek()
  match tok.kind {
    Bang | Ident("not") => {
      let _ = self.advance()
      SNot(self.parse_formula(60), tok.span)
    }
    Ident("always") => {
      let _ = self.advance()
      SAlways(self.parse_formula(60), bound=None)
    }
    Ident("never") => {
      let _ = self.advance()
      SAlways(SNot(self.parse_formula(60), tok.span), bound=None)
    }
    Ident("eventually") => {
      let _ = self.advance()
      SEventually(self.parse_formula(60), bound=None)
    }
    Ident("next") => {
      let _ = self.advance()
      SNext(self.parse_formula(60), strong=true)
    }
    Ident("weak_next") => {
      let _ = self.advance()
      SNext(self.parse_formula(60), strong=false)
    }
    Ident("prev") => {
      let _ = self.advance()
      SPrev(self.parse_formula(60), strong=true)
    }
    Ident("weak_prev") => {
      let _ = self.advance()
      SPrev(self.parse_formula(60), strong=false)
    }
    Ident("once") => {
      let _ = self.advance()
      SOnce(self.parse_formula(60), bound=None, strict=false)
    }
    Ident("before") => {
      let _ = self.advance()
      SOnce(self.parse_formula(60), bound=None, strict=true)
    }
    Ident("historically") => {
      let _ = self.advance()
      SHistorically(self.parse_formula(60), bound=None)
    }
    Ident("eventually_within")
    | Ident("always_within")
    | Ident("once_within")
    | Ident("before_within")
    | Ident("historically_within") => {
      let name = match tok.kind {
        Ident(s) => s
        _ => ""
      }
      let _ = self.advance()
      let _ = self.eat_kind("'('", fn(k) { k is LParen })
      let k_val = match self.peek().kind {
        IntLit(v) => {
          let _ = self.advance()
          v
        }
        _ => {
          self.diags.push({
            code: "E104",
            severity: Error,
            message: "bound must be a non-negative integer literal",
            span: self.peek().span,
            hint: None,
          })
          0
        }
      }
      let _ = self.eat_kind("','", fn(k) { k is Comma })
      let inner = self.parse_formula(0)
      let _ = self.eat_kind("')'", fn(k) { k is RParen })
      match name {
        "eventually_within" => SEventually(inner, bound=Some(k_val))
        "always_within" => SAlways(inner, bound=Some(k_val))
        "once_within" => SOnce(inner, bound=Some(k_val), strict=false)
        "before_within" => SOnce(inner, bound=Some(k_val), strict=true)
        _ => SHistorically(inner, bound=Some(k_val))
      }
    }
    LParen => {
      let _ = self.advance()
      let inner = self.parse_formula(0)
      let _ = self.eat_kind("')'", fn(k) { k is RParen })
      inner
    }
    Ident("true") => {
      let _ = self.advance()
      STrue
    }
    Ident("false") => {
      let _ = self.advance()
      SFalse
    }
    Ident("budget") => self.parse_budget()
    Ident("repeat_same_call") => self.parse_repeat_call()
    Ident("repeat_tool") => self.parse_repeat_tool()
    Ident("call") => self.parse_atom(Call)
    Ident("result") => self.parse_atom(Result)
    Ident("turn") => self.parse_atom(Turn)
    Ident("notify") => self.parse_atom(Notify)
    Ident("finish") => self.parse_atom(Finish)
    Ident("any_event") => {
      let _ = self.advance()
      SAtom(kind=AnyEvent, tool=None, call_id=None, constraints=[])
    }
    Ident(name) => {
      let _ = self.advance()
      SMacroRef(name~, span=tok.span)
    }
    _ => {
      let _ = self.advance()
      self.diags.push({
        code: "E103",
        severity: Error,
        message: "unexpected token in formula",
        span: tok.span,
        hint: None,
      })
      SFalse
    }
  }
}

///|
fn Parser::parse_repeat_tool(self : Parser) -> SurfaceFormula {
  let _ = self.advance()
  let _ = self.eat_kind("'('", fn(k) { k is LParen })
  let tool_name = match self.peek().kind {
    StrLit(s) => {
      let _ = self.advance()
      s
    }
    _ => {
      self.diags.push({
        code: "E102",
        severity: Error,
        message: "expected tool name string literal in repeat_tool",
        span: self.peek().span,
        hint: None,
      })
      ""
    }
  }
  let _ = self.eat_kind("','", fn(k) { k is Comma })
  let threshold = match self.peek().kind {
    IntLit(n) => {
      let _ = self.advance()
      n
    }
    _ => {
      self.diags.push({
        code: "E104",
        severity: Error,
        message: "repeat_tool threshold must be a positive integer",
        span: self.peek().span,
        hint: None,
      })
      2
    }
  }
  let _ = self.eat_kind("')'", fn(k) { k is RParen })
  SRepeatCall(threshold~, same_args=false, tool_filter=Some(tool_name))
}

///|
fn Parser::parse_budget(self : Parser) -> SurfaceFormula {
  let _ = self.advance()
  let _ = self.eat_kind("'('", fn(k) { k is LParen })
  let mut max_steps : Int32? = None
  let mut max_tokens : Int32? = None
  let mut max_errors : Int32? = None
  let mut max_chaos : Int32? = None
  while !(self.peek().kind is RParen) && !(self.peek().kind is Eof) {
    let key = self.expect_ident("budget key")
    let _ = self.eat_kind("'<='", fn(k) { k is Le })
    let v = match self.peek().kind {
      IntLit(n) => {
        let _ = self.advance()
        n
      }
      _ => 0
    }
    match key {
      "steps" => max_steps = Some(v)
      "total_tokens" => max_tokens = Some(v)
      "tool_errors" => max_errors = Some(v)
      "chaos_faults" => max_chaos = Some(v)
      other =>
        self.diags.push({
          code: "E206",
          severity: Error,
          message: "unknown budget key '\{other}'",
          span: self.peek().span,
          hint: Some(
            "valid keys: steps, total_tokens, tool_errors, chaos_faults",
          ),
        })
    }
    if self.peek().kind is Comma {
      let _ = self.advance()
    } else {
      break
    }
  }
  let _ = self.eat_kind("')'", fn(k) { k is RParen })
  SBudget(max_steps~, max_tokens~, max_errors~, max_chaos~)
}

///|
fn Parser::parse_repeat_call(self : Parser) -> SurfaceFormula {
  let _ = self.advance()
  let _ = self.eat_kind("'('", fn(k) { k is LParen })
  let threshold = match self.peek().kind {
    IntLit(n) => {
      let _ = self.advance()
      n
    }
    _ => 3
  }
  let mut same_args = true
  while self.peek().kind is Comma {
    let _ = self.advance()
    let k = self.expect_ident("option key")
    let _ = self.eat_kind("':'", fn(k) { k is Colon })
    if k == "same_args" {
      match self.peek().kind {
        Ident("false") => {
          let _ = self.advance()
          same_args = false
        }
        Ident("true") => {
          let _ = self.advance()
          same_args = true
        }
        _ => ()
      }
    }
  }
  let _ = self.eat_kind("')'", fn(k) { k is RParen })
  SRepeatCall(threshold~, same_args~, tool_filter=None)
}

///|
fn Parser::parse_atom(self : Parser, kind : PredKind) -> SurfaceFormula {
  let _ = self.advance()
  let _ = self.eat_kind("'('", fn(k) { k is LParen })
  let mut tool : RawToolMatch? = None
  let mut call_id : RawToolMatch? = None
  let constraints : Array[RawFieldConstraint] = []

  let mut first = true
  while !(self.peek().kind is RParen) && !(self.peek().kind is Eof) {
    if first && (kind is Call || kind is Result || kind is Notify) {
      first = false
      match self.peek().kind {
        StrLit(s) => {
          let _ = self.advance()
          tool = Some(ToolLit(s))
          if self.peek().kind is Comma {
            let _ = self.advance()
          }
          continue
        }
        Var("$_") => {
          let _ = self.advance()
          tool = Some(ToolWildcard)
          if self.peek().kind is Comma {
            let _ = self.advance()
          }
          continue
        }
        Var(v) => {
          let next_tok = if self.pos + 1 < self.tokens.length() {
            self.tokens[self.pos + 1].kind
          } else {
            Eof
          }
          if next_tok is Comma || next_tok is RParen {
            let tspan = self.advance().span
            tool = Some(ToolVar(v, tspan))
            if self.peek().kind is Comma {
              let _ = self.advance()
            }
            continue
          }
        }
        _ => ()
      }
    }
    first = false

    // Variable comparison guard: $t2 != $t
    if self.peek().kind is Var(lhs_v) {
      let cspan = self.advance().span
      let op = self.parse_cmp_op()
      let rhs = self.parse_operand()
      constraints.push(RawVarCmp(lhs_var=lhs_v, op~, rhs~, span=cspan))
    } else {
      // Field constraint: (@call.)?path (: $var | op operand | ~= str | glob str | contains str)
      let cspan = self.peek().span
      let mut from_call = false
      if self.peek().kind is At {
        let _ = self.advance()
        let prefix = self.expect_ident("call")
        if prefix == "call" {
          from_call = true
        }
        let _ = self.eat_kind("'.'", fn(k) { k is Dot })
      }
      let path = self.parse_field_path()
      match self.peek().kind {
        Colon => {
          let _ = self.advance()
          match self.peek().kind {
            Var(v) => {
              let vspan = self.advance().span
              if path == "id" && !from_call {
                call_id = Some(
                  if v == "$_" {
                    ToolWildcard
                  } else {
                    ToolVar(v, vspan)
                  },
                )
              } else {
                constraints.push(
                  RawFieldBind(from_call~, path~, var_name=v, span=vspan),
                )
              }
            }
            StrLit(s) => {
              let _ = self.advance()
              if path == "id" && !from_call {
                call_id = Some(ToolLit(s))
              } else {
                constraints.push(
                  RawFieldCmp(
                    from_call~,
                    path~,
                    op=Eq,
                    rhs=RawLit(Json::string(s)),
                    span=cspan,
                  ),
                )
              }
            }
            _ => {
              let rhs = self.parse_operand()
              constraints.push(
                RawFieldCmp(from_call~, path~, op=Eq, rhs~, span=cspan),
              )
            }
          }
        }
        TildeEq | Ident("matches") => {
          let _ = self.advance()
          let pat = match self.peek().kind {
            StrLit(s) => {
              let _ = self.advance()
              s
            }
            _ => ""
          }
          constraints.push(
            RawFieldRegex(from_call~, path~, pattern=pat, span=cspan),
          )
        }
        Ident("glob") => {
          let _ = self.advance()
          let pat = match self.peek().kind {
            StrLit(s) => {
              let _ = self.advance()
              s
            }
            _ => ""
          }
          constraints.push(RawFieldGlob(from_call~, path~, pattern=pat))
        }
        Ident("contains") => {
          let _ = self.advance()
          let sub = match self.peek().kind {
            StrLit(s) => {
              let _ = self.advance()
              s
            }
            _ => ""
          }
          constraints.push(RawFieldContains(from_call~, path~, substr=sub))
        }
        Ident("in") => {
          let _ = self.advance()
          let _ = self.eat_kind("'['", fn(k) { k is LBracket })
          let values : Array[Json] = []
          while !(self.peek().kind is RBracket) && !(self.peek().kind is Eof) {
            let op = self.parse_operand()
            match op {
              RawLit(j) => values.push(j)
              RawVar(_, _) =>
                self.diags.push({
                  code: "E102",
                  severity: Error,
                  message: "`in [...]` set members must be literals",
                  span: cspan,
                  hint: None,
                })
            }
            if self.peek().kind is Comma {
              let _ = self.advance()
            } else {
              break
            }
          }
          let _ = self.eat_kind("']'", fn(k) { k is RBracket })
          constraints.push(RawFieldIn(from_call~, path~, values~, span=cspan))
        }
        _ => {
          let op = self.parse_cmp_op()
          let rhs = self.parse_operand()
          constraints.push(
            RawFieldCmp(from_call~, path~, op~, rhs~, span=cspan),
          )
        }
      }
    }
    if self.peek().kind is Comma {
      let _ = self.advance()
    } else {
      break
    }
  }
  let _ = self.eat_kind("')'", fn(k) { k is RParen })
  SAtom(kind~, tool~, call_id~, constraints~)
}

///|
fn Parser::parse_field_path(self : Parser) -> String {
  let buf = StringBuilder()
  buf.write_string(self.expect_ident("field name"))
  while self.peek().kind is Dot {
    let _ = self.advance()
    buf.write_char('.')
    buf.write_string(self.expect_ident("nested field"))
  }
  buf.to_string()
}

///|
fn Parser::parse_cmp_op(self : Parser) -> @expr.CmpOp {
  let tok = self.advance()
  match tok.kind {
    EqEq => Eq
    BangEq => Ne
    Lt => Lt
    Le => Le
    Gt => Gt
    Ge => Ge
    _ => {
      self.diags.push({
        code: "E102",
        severity: Error,
        message: "expected comparison operator (==, !=, <, <=, >, >=)",
        span: tok.span,
        hint: None,
      })
      Eq
    }
  }
}

///|
fn Parser::parse_operand(self : Parser) -> RawOperand {
  let tok = self.advance()
  match tok.kind {
    StrLit(s) => RawLit(Json::string(s))
    IntLit(n) => RawLit(Json::number(n.to_double()))
    Ident("true") => RawLit(Json::boolean(true))
    Ident("false") => RawLit(Json::boolean(false))
    Ident("null") => Json::null() |> RawLit
    Var(v) => RawVar(v, tok.span)
    _ => {
      self.diags.push({
        code: "E102",
        severity: Error,
        message: "expected literal or bound variable operand",
        span: tok.span,
        hint: None,
      })
      RawLit(Json::null())
    }
  }
}
