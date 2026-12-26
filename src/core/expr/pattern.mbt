///|
/// Comparison operators supported in predicates and field guards.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum CmpOp {
  Eq
  Ne
  Lt
  Le
  Gt
  Ge
}

///|
pub extend CmpOp with Eq::{equal}

///|
/// JSON runtime type tags for `TypeIs` pattern checks.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum JsonTypeKind {
  Null
  Bool
  Number
  String
  Array
  Object
}

///|
pub extend JsonTypeKind with Eq::{equal}

///|
/// Operand in a comparison predicate: either a constant JSON value or an already-bound variable slot.
#derive(Eq, Debug)
pub(all) enum ExprOperand {
  Const(Json)
  BoundVar(name~ : String, slot~ : Int32)
}

///|
pub extend ExprOperand with Eq::{equal}

///|
/// Declarative JSON value pattern used across `core/ltlf`, `core/graders`, and `mcp/chaos`.
#derive(Eq, Debug)
pub(all) enum ValuePattern {
  Wildcard
  Var(name~ : String, slot~ : Int32)
  Literal(Json)
  Compare(op~ : CmpOp, rhs~ : ExprOperand)
  Contains(substr~ : String)
  StartsWith(prefix~ : String)
  EndsWith(suffix~ : String)
  RegexMatch(compiled~ : CompiledRegex)
  GlobMatch(pattern~ : String)
  InSet(values~ : Array[Json])
  Exists(expected~ : Bool)
  TypeIs(kind~ : JsonTypeKind)
  Not(ValuePattern)
  AllOf(Array[ValuePattern])
  AnyOf(Array[ValuePattern])
}

///|
pub extend ValuePattern with Eq::{equal}

///|
/// Compare two JSON values under deterministic numeric/string ordering.
/// Type mismatches safely evaluate to `false` rather than raising.
pub fn compare_json(lhs : Json, op : CmpOp, rhs : Json) -> Bool {
  match (lhs, rhs) {
    (Number(a, ..), Number(b, ..)) => {
      if a.is_nan() || b.is_nan() {
        return false
      }
      match op {
        Eq => a == b
        Ne => a != b
        Lt => a < b
        Le => a <= b
        Gt => a > b
        Ge => a >= b
      }
    }
    (String(a), String(b)) =>
      match op {
        Eq => a == b
        Ne => a != b
        Lt => a < b
        Le => a <= b
        Gt => a > b
        Ge => a >= b
      }
    _ =>
      match op {
        Eq => lhs == rhs
        Ne => lhs != rhs
        _ => false
      }
  }
}

///|
/// Return the runtime JSON type tag of a value.
pub fn json_type_of(val : Json) -> JsonTypeKind {
  match val {
    Null => Null
    True | False => Bool
    Number(_, ..) => Number
    String(_) => String
    Array(_) => Array
    Object(_) => Object
  }
}
