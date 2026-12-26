///|
/// Source span in an FO-LTLf+P specification file.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Span {
  start : Int32
  end : Int32
  line : Int32
  col : Int32
}

///|
/// Diagnostic severity level emitted by the compiler frontend or linter.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum DiagSeverity {
  Error
  Warning
  Hint
}

///|
/// Structured compiler/linter diagnostic with exact span and optional fix-it hint.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Diagnostic {
  code : String
  severity : DiagSeverity
  message : String
  span : Span
  hint : String?
}

///|
/// Rule enforcement severity level attached via `@severity("...")`.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum RuleSeverity {
  Info
  Warn
  Error
  Critical
}

///|
/// Errors raised by `core/ltlf` compilation or evaluation.
#derive(Eq, Debug, ToJson)
pub(all) suberror LtlfError {
  CompileError(diagnostics~ : Array[Diagnostic])
  FuelExhausted(rule_name~ : String, max_fuel~ : Int32, step~ : Int32)
  DomainLimitExceeded(rule_name~ : String, max_bindings~ : Int32)
  RegexCompileError(pattern~ : String, message~ : String)
}

///|
/// Kind of event matched by an atomic predicate in FO-LTLf+P.
#derive(Eq, Debug)
pub(all) enum PredKind {
  Call
  Result
  Turn
  Notify
  Finish
  AnyEvent
}

///|
/// Single field/variable constraint attached to an atomic event predicate.
#derive(Eq, Debug)
pub(all) enum FieldConstraint {
  /// Match `field_path` (optionally prefixed with `@call.`) against a `ValuePattern`.
  FieldMatch(
    from_call~ : Bool,
    path~ : @expr.JsonPath,
    pattern~ : @expr.ValuePattern,
  )
  /// Guard comparing an already-bound variable slot against an operand (e.g. `$t2 != $t`).
  VarGuard(
    lhs_name~ : String,
    lhs_slot~ : Int32,
    op~ : @expr.CmpOp,
    rhs~ : @expr.ExprOperand,
  )
}

///|
/// Atomic event predicate inside a compiled `CoreNode::Atom`.
#derive(Eq, Debug)
pub(all) struct EventPredicate {
  kind : PredKind
  tool_pattern : @expr.ValuePattern?
  call_id_pattern : @expr.ValuePattern?
  constraints : Array[FieldConstraint]
}

///|
/// Flattened node in a compiled FO-LTLf+P rule DAG (indexed 0..nodes.length()-1).
#derive(Eq, Debug)
pub(all) enum CoreNode {
  True
  False
  Atom(EventPredicate)
  Budget(
    max_steps~ : Int32?,
    max_tokens~ : Int32?,
    max_errors~ : Int32?,
    max_chaos~ : Int32?,
  )
  RepeatCall(threshold~ : Int32, same_args~ : Bool, tool_filter~ : String?)
  Not(child~ : Int32)
  And(left~ : Int32, right~ : Int32)
  Or(left~ : Int32, right~ : Int32)
  BindImplies(left~ : Int32, right~ : Int32)
  BindAnd(left~ : Int32, right~ : Int32)
  Next(child~ : Int32, strong~ : Bool)
  Eventually(child~ : Int32, bound~ : Int32?)
  Always(child~ : Int32, bound~ : Int32?)
  Until(left~ : Int32, right~ : Int32, weak~ : Bool)
  Release(left~ : Int32, right~ : Int32)
  Prev(child~ : Int32, strong~ : Bool)
  Once(child~ : Int32, bound~ : Int32?, strict~ : Bool)
  Historically(child~ : Int32, bound~ : Int32?)
  Since(left~ : Int32, right~ : Int32)
  Triggers(left~ : Int32, right~ : Int32)
}

///|
/// Compiled single FO-LTLf+P rule with slot-indexed variable table.
#derive(Eq, Debug)
pub struct CompiledRule {
  name : String
  severity : RuleSeverity
  description : String
  var_names : FixedArray[String]
  nodes : FixedArray[CoreNode]
  root_id : Int32
}

///|
/// Compiled pack of one or more FO-LTLf+P rules plus non-fatal lint diagnostics.
#derive(Eq, Debug)
pub struct CompiledRulePack {
  pack_name : String
  rules : Array[CompiledRule]
  warnings : Array[Diagnostic]
}

///|
/// Structured causal proof/counterexample tree node for blame attribution.
#derive(Eq, Debug, ToJson)
pub(all) struct ProofNode {
  op : String
  step : Int32
  result : Bool
  summary : String
  bindings : Map[String, Json]
  children : Array[ProofNode]
}

///|
/// Full evaluation verdict of a single rule against a trace.
#derive(Eq, Debug, ToJson)
pub(all) struct EvalVerdict {
  rule_name : String
  severity : RuleSeverity
  passed : Bool
  bindings : Map[String, Json]
  witness_steps : Array[Int32]
  proof : ProofNode
  fuel_used : Int32
}

///|
/// Three-valued RV-LTLf verdict returned by `OnlineMonitor` on a streaming prefix.
#derive(Eq, Debug, ToJson)
pub(all) enum OnlineStatus {
  Sat
  Violated(verdict~ : EvalVerdict)
  Inconclusive
}
