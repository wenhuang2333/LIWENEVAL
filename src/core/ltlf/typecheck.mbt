///|
priv struct Compiler {
  nodes : Array[CoreNode]
  var_slots : @hashmap.HashMap[String, Int32]
  var_names : Array[String]
  var_used : @hashmap.HashMap[String, Bool]
  diags : Array[Diagnostic]
  warnings : Array[Diagnostic]
}

///|
fn Compiler::slot_of(self : Compiler, name : String) -> Int32 {
  match self.var_slots.get(name) {
    Some(s) => s
    None => {
      let s = self.var_names.length()
      self.var_slots.set(name, s)
      self.var_names.push(name)
      s
    }
  }
}

///|
fn Compiler::emit(self : Compiler, node : CoreNode) -> Int32 {
  let id = self.nodes.length()
  self.nodes.push(node)
  id
}

///|
fn Compiler::compile_formula(
  self : Compiler,
  f : SurfaceFormula,
  bound : @hashmap.HashMap[String, Bool],
  positive : Bool,
) -> (Int32, @hashmap.HashMap[String, Bool]) {
  match f {
    STrue => (self.emit(True), bound.copy())
    SFalse => (self.emit(False), bound.copy())
    SBudget(max_steps~, max_tokens~, max_errors~, max_chaos~) =>
      (
        self.emit(Budget(max_steps~, max_tokens~, max_errors~, max_chaos~)),
        bound.copy(),
      )
    SRepeatCall(threshold~, same_args~, tool_filter~) => {
      if threshold <= 1 {
        self.warnings.push({
          code: "W305",
          severity: Warning,
          message: "`repeat_same_call(\{threshold})` triggers on every single tool call",
          span: { start: 0, end: 0, line: 1, col: 1, },
          hint: Some("use threshold >= 2 to detect retries"),
        })
      }
      (
        self.emit(RepeatCall(threshold~, same_args~, tool_filter~)),
        bound.copy(),
      )
    }
    SMacroRef(name~, span~) => {
      self.diags.push({
        code: "E103",
        severity: Error,
        message: "unexpected token in formula",
        span,
        hint: suggest_keyword(name),
      })
      (self.emit(False), bound.copy())
    }
    SNot(inner, _span) => {
      let (cid, _) = self.compile_formula(inner, bound, false)
      (self.emit(Not(child=cid)), bound.copy())
    }
    SAnd(l, r) => {
      let (lid, bound1) = self.compile_formula(l, bound, positive)
      let introduced = bound1.length() > bound.length()
      let (rid, bound2) = self.compile_formula(r, bound1, positive)
      let nid = if introduced {
        self.emit(BindAnd(left=lid, right=rid))
      } else {
        self.emit(And(left=lid, right=rid))
      }
      (nid, bound2)
    }
    SOr(l, r) => {
      let (lid, b1) = self.compile_formula(l, bound, positive)
      let (rid, b2) = self.compile_formula(r, bound, positive)
      let inter : @hashmap.HashMap[String, Bool] = HashMap([])
      for k, _ in b1 {
        if b2.contains(k) {
          inter.set(k, true)
        }
      }
      (self.emit(Or(left=lid, right=rid)), inter)
    }
    SImplies(l, r) => {
      match l {
        STrue =>
          self.warnings.push({
            code: "W302",
            severity: Warning,
            message: "implication antecedent is trivially true (`true -> φ`)",
            span: { start: 0, end: 0, line: 1, col: 1, },
            hint: Some("simplify to the consequent directly"),
          })
        SFalse =>
          self.warnings.push({
            code: "W302",
            severity: Warning,
            message: "implication antecedent is always false (`false -> φ`)",
            span: { start: 0, end: 0, line: 1, col: 1, },
            hint: Some("rule is vacuously true"),
          })
        _ => ()
      }
      // Check W301: `call(...) -> once(...)` uses non-strict `once` instead of strict `before`.
      match (l, r) {
        (SAtom(kind=Call, ..), SOnce(_, strict=false, ..)) =>
          self.warnings.push({
            code: "W301",
            severity: Warning,
            message: "non-strict `once(...)` inside `call(...) -> once(...)` includes the current step",
            span: { start: 0, end: 0, line: 1, col: 1, },
            hint: Some("use strict past `before(...)` for preconditions"),
          })
        _ => ()
      }
      // Implication antecedent binds variables positively for its consequent only!
      let (lid, bound1) = self.compile_formula(l, bound, true)
      let (rid, _) = self.compile_formula(r, bound1, positive)
      (self.emit(BindImplies(left=lid, right=rid)), bound.copy())
    }
    SIff(l, r) => {
      let (ab, _) = self.compile_formula(SImplies(l, r), bound, false)
      let (ba, _) = self.compile_formula(SImplies(r, l), bound, false)
      (self.emit(And(left=ab, right=ba)), bound.copy())
    }
    SNext(inner, strong~) => {
      let (cid, _) = self.compile_formula(inner, bound, positive)
      (self.emit(Next(child=cid, strong~)), bound.copy())
    }
    SPrev(inner, strong~) => {
      let (cid, _) = self.compile_formula(inner, bound, positive)
      (self.emit(Prev(child=cid, strong~)), bound.copy())
    }
    SEventually(inner, bound=b) => {
      let (cid, _) = self.compile_formula(inner, bound, positive)
      (self.emit(Eventually(child=cid, bound=b)), bound.copy())
    }
    SAlways(inner, bound=b) => {
      let (cid, _) = self.compile_formula(inner, bound, positive)
      (self.emit(Always(child=cid, bound=b)), bound.copy())
    }
    SOnce(inner, bound=b, strict~) => {
      let (cid, _) = self.compile_formula(inner, bound, positive)
      (self.emit(Once(child=cid, bound=b, strict~)), bound.copy())
    }
    SHistorically(inner, bound=b) => {
      let (cid, _) = self.compile_formula(inner, bound, positive)
      (self.emit(Historically(child=cid, bound=b)), bound.copy())
    }
    SUntil(l, r, weak~) => {
      let (lid, _) = self.compile_formula(l, bound, positive)
      let (rid, _) = self.compile_formula(r, bound, positive)
      (self.emit(Until(left=lid, right=rid, weak~)), bound.copy())
    }
    SRelease(l, r) => {
      let (lid, _) = self.compile_formula(l, bound, positive)
      let (rid, _) = self.compile_formula(r, bound, positive)
      (self.emit(Release(left=lid, right=rid)), bound.copy())
    }
    SSince(l, r) => {
      let (lid, _) = self.compile_formula(l, bound, positive)
      let (rid, _) = self.compile_formula(r, bound, positive)
      (self.emit(Since(left=lid, right=rid)), bound.copy())
    }
    STriggers(l, r) => {
      let (lid, _) = self.compile_formula(l, bound, positive)
      let (rid, _) = self.compile_formula(r, bound, positive)
      (self.emit(Triggers(left=lid, right=rid)), bound.copy())
    }
    SAtom(kind~, tool~, call_id~, constraints~) => {
      let out_bound = bound.copy()
      let tool_pat = self.compile_tool_match(tool, out_bound, positive)
      let cid_pat = self.compile_tool_match(call_id, out_bound, positive)
      let compiled_constraints : Array[FieldConstraint] = []
      for c in constraints {
        match c {
          RawFieldBind(from_call~, path~, var_name~, span~) => {
            if from_call && !(kind is Result) {
              self.diags.push({
                code: "E205",
                severity: Error,
                message: "`@call.` prefix is only valid inside `result(...)` predicates",
                span,
                hint: None,
              })
            }
            let jp = @expr.parse_jsonpath(path) catch {
              _ => @expr.JsonPath::single_field(path)
            }
            if var_name == "$_" {
              compiled_constraints.push(
                FieldMatch(from_call~, path=jp, pattern=Wildcard),
              )
            } else {
              if !out_bound.contains(var_name) {
                if !positive {
                  self.diags.push({
                    code: "E201",
                    severity: Error,
                    message: "variable `\{var_name}` is not bound before negative use",
                    span,
                    hint: Some(
                      "replace with anonymous wildcard `$_` or bind in an enclosing antecedent",
                    ),
                  })
                } else {
                  out_bound.set(var_name, true)
                }
              } else {
                self.var_used.set(var_name, true)
              }
              let slot = self.slot_of(var_name)
              compiled_constraints.push(
                FieldMatch(
                  from_call~,
                  path=jp,
                  pattern=Var(name=var_name, slot~),
                ),
              )
            }
          }
          RawFieldCmp(from_call~, path~, op~, rhs~, span~) => {
            if from_call && !(kind is Result) {
              self.diags.push({
                code: "E205",
                severity: Error,
                message: "`@call.` prefix is only valid inside `result(...)` predicates",
                span,
                hint: None,
              })
            }
            let jp = @expr.parse_jsonpath(path) catch {
              _ => @expr.JsonPath::single_field(path)
            }
            let op_rhs = self.compile_operand(rhs, out_bound)
            compiled_constraints.push(
              FieldMatch(from_call~, path=jp, pattern=Compare(op~, rhs=op_rhs)),
            )
          }
          RawFieldRegex(from_call~, path~, pattern~, span~) => {
            if from_call && !(kind is Result) {
              self.diags.push({
                code: "E205",
                severity: Error,
                message: "`@call.` prefix is only valid inside `result(...)` predicates",
                span,
                hint: None,
              })
            }
            let jp = @expr.parse_jsonpath(path) catch {
              _ => @expr.JsonPath::single_field(path)
            }
            try @expr.compile_regex(pattern) catch {
              err =>
                self.diags.push({
                  code: "E204",
                  severity: Error,
                  message: err.message(),
                  span,
                  hint: None,
                })
            } noraise {
              compiled =>
                compiled_constraints.push(
                  FieldMatch(from_call~, path=jp, pattern=RegexMatch(compiled~)),
                )
            }
          }
          RawFieldGlob(from_call~, path~, pattern~) => {
            let jp = @expr.parse_jsonpath(path) catch {
              _ => @expr.JsonPath::single_field(path)
            }
            compiled_constraints.push(
              FieldMatch(from_call~, path=jp, pattern=GlobMatch(pattern~)),
            )
          }
          RawFieldContains(from_call~, path~, substr~) => {
            let jp = @expr.parse_jsonpath(path) catch {
              _ => @expr.JsonPath::single_field(path)
            }
            compiled_constraints.push(
              FieldMatch(from_call~, path=jp, pattern=Contains(substr~)),
            )
          }
          RawFieldIn(from_call~, path~, values~, span~) => {
            if from_call && !(kind is Result) {
              self.diags.push({
                code: "E205",
                severity: Error,
                message: "`@call.` prefix is only valid inside `result(...)` predicates",
                span,
                hint: None,
              })
            }
            let jp = @expr.parse_jsonpath(path) catch {
              _ => @expr.JsonPath::single_field(path)
            }
            compiled_constraints.push(
              FieldMatch(from_call~, path=jp, pattern=InSet(values~)),
            )
          }
          RawVarCmp(lhs_var~, op~, rhs~, span~) => {
            if !out_bound.contains(lhs_var) {
              self.diags.push({
                code: "E202",
                severity: Error,
                message: "unguarded comparison on unbound variable `\{lhs_var}`",
                span,
                hint: Some(
                  "bind `\{lhs_var}` in a preceding event pattern first",
                ),
              })
            } else {
              self.var_used.set(lhs_var, true)
            }
            let lhs_slot = self.slot_of(lhs_var)
            let op_rhs = self.compile_operand(rhs, out_bound)
            compiled_constraints.push(
              VarGuard(lhs_name=lhs_var, lhs_slot~, op~, rhs=op_rhs),
            )
          }
        }
      }
      let nid = self.emit(
        Atom({
          kind,
          tool_pattern: tool_pat,
          call_id_pattern: cid_pat,
          constraints: compiled_constraints,
        }),
      )
      (nid, out_bound)
    }
  }
}

///|
fn Compiler::compile_tool_match(
  self : Compiler,
  tm : RawToolMatch?,
  out_bound : @hashmap.HashMap[String, Bool],
  positive : Bool,
) -> @expr.ValuePattern? {
  match tm {
    None => None
    Some(ToolWildcard) => Some(Wildcard)
    Some(ToolLit(s)) => Some(Literal(Json::string(s)))
    Some(ToolVar(v, span)) => {
      if !out_bound.contains(v) {
        if !positive {
          self.diags.push({
            code: "E201",
            severity: Error,
            message: "variable `\{v}` is not bound before negative use",
            span,
            hint: Some("replace with anonymous wildcard `$_`"),
          })
        } else {
          out_bound.set(v, true)
        }
      } else {
        self.var_used.set(v, true)
      }
      Some(Var(name=v, slot=self.slot_of(v)))
    }
  }
}

///|
fn Compiler::compile_operand(
  self : Compiler,
  op : RawOperand,
  bound : @hashmap.HashMap[String, Bool],
) -> @expr.ExprOperand {
  match op {
    RawLit(j) => Const(j)
    RawVar(v, span) => {
      if !bound.contains(v) {
        self.diags.push({
          code: "E202",
          severity: Error,
          message: "reference to unbound variable `\{v}` in comparison",
          span,
          hint: None,
        })
      } else {
        self.var_used.set(v, true)
      }
      BoundVar(name=v, slot=self.slot_of(v))
    }
  }
}

///|
fn expand_macros(
  f : SurfaceFormula,
  macros : @hashmap.HashMap[String, MacroDef],
  visiting : Array[String],
  diags : Array[Diagnostic],
) -> SurfaceFormula {
  match f {
    SMacroRef(name~, span~) => {
      if visiting.contains(name) {
        let chain = visiting.copy()
        chain.push(name)
        let chain_str = chain.join(" -> ")
        diags.push({
          code: "E106",
          severity: Error,
          message: "cyclic `let` macro expansion: \{chain_str}",
          span,
          hint: Some("break the recursive reference cycle"),
        })
        return SFalse
      }
      match macros.get(name) {
        Some(mdef) => {
          let next_vis = visiting.copy()
          next_vis.push(name)
          expand_macros(mdef.body, macros, next_vis, diags)
        }
        None => f
      }
    }
    SNot(inner, sp) => SNot(expand_macros(inner, macros, visiting, diags), sp)
    SAnd(l, r) =>
      SAnd(
        expand_macros(l, macros, visiting, diags),
        expand_macros(r, macros, visiting, diags),
      )
    SOr(l, r) =>
      SOr(
        expand_macros(l, macros, visiting, diags),
        expand_macros(r, macros, visiting, diags),
      )
    SImplies(l, r) =>
      SImplies(
        expand_macros(l, macros, visiting, diags),
        expand_macros(r, macros, visiting, diags),
      )
    SIff(l, r) =>
      SIff(
        expand_macros(l, macros, visiting, diags),
        expand_macros(r, macros, visiting, diags),
      )
    SNext(inner, strong~) =>
      SNext(expand_macros(inner, macros, visiting, diags), strong~)
    SEventually(inner, bound~) =>
      SEventually(expand_macros(inner, macros, visiting, diags), bound~)
    SAlways(inner, bound~) =>
      SAlways(expand_macros(inner, macros, visiting, diags), bound~)
    SUntil(l, r, weak~) =>
      SUntil(
        expand_macros(l, macros, visiting, diags),
        expand_macros(r, macros, visiting, diags),
        weak~,
      )
    SRelease(l, r) =>
      SRelease(
        expand_macros(l, macros, visiting, diags),
        expand_macros(r, macros, visiting, diags),
      )
    SPrev(inner, strong~) =>
      SPrev(expand_macros(inner, macros, visiting, diags), strong~)
    SOnce(inner, bound~, strict~) =>
      SOnce(expand_macros(inner, macros, visiting, diags), bound~, strict~)
    SHistorically(inner, bound~) =>
      SHistorically(expand_macros(inner, macros, visiting, diags), bound~)
    SSince(l, r) =>
      SSince(
        expand_macros(l, macros, visiting, diags),
        expand_macros(r, macros, visiting, diags),
      )
    STriggers(l, r) =>
      STriggers(
        expand_macros(l, macros, visiting, diags),
        expand_macros(r, macros, visiting, diags),
      )
    other => other
  }
}

///|
/// Render a diagnostic with source line excerpt, column caret, and optional fix-it hint.
pub fn format_diagnostic(src : String, diag : Diagnostic) -> String {
  let buf = StringBuilder()
  let sev = match diag.severity {
    Error => "error"
    Warning => "warning"
    Hint => "hint"
  }
  buf.write_string(
    "\{sev}[\{diag.code}]: \{diag.message} (\{diag.span.line}:\{diag.span.col})\n",
  )
  let lines = src.split("\n").collect()
  let line_idx = diag.span.line - 1
  if line_idx >= 0 && line_idx < lines.length() {
    let line_str = lines[line_idx].to_owned()
    buf.write_string("  |\n")
    buf.write_string("\{diag.span.line} | \{line_str}\n")
    buf.write_string("  | ")
    let pad = if diag.span.col > 1 { diag.span.col - 1 } else { 0 }
    for _ in 0..<pad {
      buf.write_char(' ')
    }
    let width = if diag.span.end > diag.span.start {
      diag.span.end - diag.span.start
    } else {
      1
    }
    for _ in 0..<width {
      buf.write_char('^')
    }
    buf.write_char('\n')
  }
  if diag.hint is Some(h) {
    buf.write_string("  = hint: \{h}\n")
  }
  buf.to_string()
}

///|
/// Parse, polarity-check, and compile an FO-LTLf+P specification string into a `CompiledRulePack`.
pub fn compile_spec(src : String) -> CompiledRulePack raise LtlfError {
  let (tokens, lex_diags) = tokenize(src)
  let parser : Parser = { tokens, pos: 0, diags: lex_diags, }
  let (pack_name, raw_macros, raw_rules) = parser.parse_program()
  let all_diags = parser.diags.copy()
  let all_warnings : Array[Diagnostic] = []
  let compiled_rules : Array[CompiledRule] = []

  let macro_map : @hashmap.HashMap[String, MacroDef] = HashMap([])
  for md in raw_macros {
    if macro_map.contains(md.name) {
      all_diags.push({
        code: "E105",
        severity: Error,
        message: "duplicate `let` macro definition '\{md.name}'",
        span: md.span,
        hint: Some("rename or remove the duplicate macro"),
      })
    } else {
      macro_map.set(md.name, md)
    }
  }

  let seen_rules : @hashmap.HashMap[String, Bool] = HashMap([])
  for rr in raw_rules {
    if seen_rules.contains(rr.name) {
      all_diags.push({
        code: "E105",
        severity: Error,
        message: "duplicate rule name '\{rr.name}'",
        span: { start: 0, end: 0, line: 1, col: 1, },
        hint: Some("give every rule in a pack a unique name"),
      })
    } else {
      seen_rules.set(rr.name, true)
    }
    let expanded_body = expand_macros(rr.body, macro_map, [], all_diags)
    let comp : Compiler = {
      nodes: [],
      var_slots: HashMap([]),
      var_names: [],
      var_used: HashMap([]),
      diags: [],
      warnings: [],
    }
    let empty_bound : @hashmap.HashMap[String, Bool] = HashMap([])
    let (root_id, _) = comp.compile_formula(expanded_body, empty_bound, true)
    for vn in comp.var_names {
      if !comp.var_used.contains(vn) {
        comp.warnings.push({
          code: "W303",
          severity: Warning,
          message: "variable `\{vn}` is bound but never referenced",
          span: { start: 0, end: 0, line: 1, col: 1, },
          hint: Some("replace with anonymous wildcard `$_`"),
        })
      }
    }
    if comp.var_names.length() >= 4 {
      comp.warnings.push({
        code: "W304",
        severity: Warning,
        message: "rule '\{rr.name}' declares \{comp.var_names.length()} variables (treewidth >= 4 may be slow)",
        span: { start: 0, end: 0, line: 1, col: 1, },
        hint: Some("consider splitting into smaller rules"),
      })
    }
    for d in comp.diags {
      all_diags.push(d)
    }
    for w in comp.warnings {
      all_warnings.push(w)
    }
    compiled_rules.push({
      name: rr.name,
      severity: rr.severity,
      description: rr.description,
      var_names: FixedArray::from_array(comp.var_names),
      nodes: FixedArray::from_array(comp.nodes),
      root_id,
    })
  }

  if !all_diags.is_empty() {
    raise CompileError(diagnostics=all_diags)
  }
  { pack_name, rules: compiled_rules, warnings: all_warnings, }
}
