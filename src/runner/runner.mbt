///|
/// Evaluation matrix specification (Tasks x Models x Chaos Profiles x Trials).
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct MatrixSpec {
  base_seed : UInt64
  task_ids : Array[String]
  models : Array[String]
  chaos_profiles : Array[String]
  trials_per_cell : Int32
  max_total_cost_usd : Double
}

///|
pub extend MatrixSpec with Eq::{equal}

///|
/// Single expanded deterministic evaluation work unit with derived seed.
#derive(Eq, Debug, ToJson)
pub(all) struct MatrixCase {
  case_index : Int32
  task_id : String
  model : String
  chaos_profile : String
  trial_index : Int32
  derived_seed : UInt64
}

///|
pub extend MatrixCase with Eq::{equal}

///|
/// Stateful budget circuit breaker halting matrix execution when spend exceeds ceiling.
pub struct BudgetBreaker {
  max_cost_usd : Double
  priv mut spent_usd : Double
  priv mut tripped : Bool
}

///|
/// Construct a new `BudgetBreaker` with a hard USD ceiling.
pub fn BudgetBreaker::new(max_cost_usd : Double) -> BudgetBreaker {
  { max_cost_usd, spent_usd: 0.0, tripped: false, }
}

///|
/// Record additional USD cost and return `true` if the circuit breaker has tripped.
pub fn BudgetBreaker::charge(self : BudgetBreaker, cost_usd : Double) -> Bool {
  self.spent_usd += cost_usd
  if self.spent_usd > self.max_cost_usd {
    self.tripped = true
  }
  self.tripped
}

///|
/// Return whether the circuit breaker is currently tripped.
pub fn BudgetBreaker::is_tripped(self : BudgetBreaker) -> Bool {
  self.tripped
}

///|
/// Return cumulative spend charged so far.
pub fn BudgetBreaker::spent_usd(self : BudgetBreaker) -> Double {
  self.spent_usd
}

///|
/// Deterministically expand a `MatrixSpec` into ordered `MatrixCase` entries with unique derived seeds.
pub fn expand_matrix(spec : MatrixSpec) -> Array[MatrixCase] {
  let out : Array[MatrixCase] = []
  let trials = if spec.trials_per_cell > 0 { spec.trials_per_cell } else { 1 }
  let profiles = if spec.chaos_profiles.is_empty() {
    ["none"]
  } else {
    spec.chaos_profiles
  }
  let mut idx = 0
  for task_id in spec.task_ids {
    for model in spec.models {
      for profile in profiles {
        for trial in 0..<trials {
          let key = "\{task_id}\u{1F}\{model}\u{1F}\{profile}\u{1F}\{trial}"
          let derived_seed = @stats.splitmix64(
            spec.base_seed ^ @trace.fnv1a_64(key),
          )
          out.push({
            case_index: idx,
            task_id,
            model,
            chaos_profile: profile,
            trial_index: trial,
            derived_seed,
          })
          idx += 1
        }
      }
    }
  }
  out
}
