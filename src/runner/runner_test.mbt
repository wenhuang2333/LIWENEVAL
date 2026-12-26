///|
test "expand_matrix generates deterministic Cartesian cells and BudgetBreaker trips accurately" {
  let spec : @runner.MatrixSpec = {
    base_seed: 42UL,
    task_ids: ["t1", "t2"],
    models: ["m_a", "m_b"],
    chaos_profiles: ["flaky-io"],
    trials_per_cell: 3,
    max_total_cost_usd: 1.0,
  }
  let cases = @runner.expand_matrix(spec)
  assert_eq(cases.length(), 12)
  assert_eq(cases[0].derived_seed != cases[1].derived_seed, true)

  let breaker = @runner.BudgetBreaker::new(1.0)
  assert_eq(breaker.charge(0.6), false)
  assert_eq(breaker.charge(0.5), true)
  assert_eq(breaker.is_tripped(), true)
}
