///|
test "special functions match reference values to high accuracy" {
  // ln(Gamma(5)) = ln(24) = 3.1780538303479458
  assert_eq((@stats.ln_gamma(5.0) - 3.1780538303479458).abs() < 1.0e-12, true)
  // Phi(0) == 0.5, Phi(1.95996398454) ~= 0.975
  assert_eq((@stats.normal_cdf(0.0) - 0.5).abs() < 1.0e-14, true)
  assert_eq(
    (@stats.normal_cdf(1.959963984540054) - 0.975).abs() < 1.0e-12,
    true,
  )
  // Roundtrip Phi(Phi^-1(p)) == p
  let z = @stats.normal_inv_cdf(0.975)
  assert_eq((z - 1.959963984540054).abs() < 1.0e-12, true)
  // betainc_reg(0.5, 1, 1) == 0.5
  assert_eq((@stats.betainc_reg(0.5, 1.0, 1.0) - 0.5).abs() < 1.0e-12, true)
}

///|
test "pass@k and UMVUE pass^k satisfy monotonicity chain and exact values" {
  // n=5, c=3, k=3: UMVUE = C(3,3)/C(5,3) = 1/10 = 0.1; plugin = (3/5)^3 = 0.216
  assert_eq(
    (@stats.pass_pow_k_umvue_single(5, 3, 3) - 0.1).abs() < 1.0e-12,
    true,
  )
  assert_eq(
    (@stats.pass_pow_k_plugin_single(5, 3, 3) - 0.216).abs() < 1.0e-12,
    true,
  )
  assert_eq((@stats.pass_at_k_single(5, 3, 3) - 1.0).abs() < 1.0e-12, true)
}

///|
test "quickcheck: 0 <= pass^k_umvue <= pass^k_plugin <= pass@1 <= pass@k <= 1" {
  @quickcheck.check(
    (raw : (UInt32, UInt32, UInt32)) => {
      let n = (raw.0 % 20U).reinterpret_as_int() + 1
      let c = (raw.1 % (n + 1).reinterpret_as_uint()).reinterpret_as_int()
      let k = (raw.2 % n.reinterpret_as_uint()).reinterpret_as_int() + 1
      let umv = try! @stats.pass_pow_k_umvue_single(n, c, k)
      let plg = try! @stats.pass_pow_k_plugin_single(n, c, k)
      let p1 = try! @stats.pass_at_k_single(n, c, 1)
      let pk = try! @stats.pass_at_k_single(n, c, k)
      let eps = 1.0e-12
      umv >= -eps &&
      umv <= plg + eps &&
      plg <= p1 + eps &&
      p1 <= pk + eps &&
      pk <= 1.0 + eps
    },
    count=300,
    seed=20261213UL,
  )
}

///|
test "cluster BCa bootstrap degrades safely on zero variance without NaN" {
  let zeros = [0.0, 0.0, 0.0, 0.0, 0.0]
  let ci = @stats.cluster_bca_bootstrap_diff(zeros, resamples=500, seed=42UL)
  assert_eq(ci.method_used, DegenerateZeroVariance)
  assert_eq(ci.lower, 0.0)
  assert_eq(ci.upper, 0.0)
}

///|
test "Benjamini-Hochberg and Holm-Bonferroni preserve ordering and bounds" {
  let ps = [0.01, 0.04, 0.03, 0.20]
  let q_bh = @stats.benjamini_hochberg(ps)
  let p_holm = @stats.holm_bonferroni(ps)
  for i in 0..<ps.length() {
    assert_eq(q_bh[i] >= ps[i] - 1.0e-12 && q_bh[i] <= 1.0, true)
    assert_eq(p_holm[i] >= q_bh[i] - 1.0e-12 && p_holm[i] <= 1.0, true)
  }
}

///|
test "bench: cluster BCa bootstrap M=50 B=500" (it : @bench.T) {
  let deltas : Array[Double] = Array(capacity=50)
  for i in 0..<50 {
    deltas.push(if i % 3 == 0 { 0.2 } else if i % 5 == 0 { -0.1 } else { 0.0 })
  }
  it.bench(fn() {
    it.keep(
      try! @stats.cluster_bca_bootstrap_diff(deltas, resamples=500, seed=42UL),
    )
  })
}

///|
test "cluster pass@k/pass^k, Wilson, Clopper-Pearson, MDE/tasks_needed, TOST, and McNemar" {
  let clusters : Array[@stats.TaskCluster] = [
    { task_id: "t1", trials: [1.0, 1.0, 0.0, 1.0, 1.0], },
    { task_id: "t2", trials: [0.0, 1.0, 0.0, 0.0, 1.0], },
    { task_id: "t3", trials: [1.0, 1.0, 1.0, 1.0, 1.0], },
  ]
  let pk = @stats.pass_at_k_cluster(clusters, 3)
  let pu = @stats.pass_pow_k_umvue_cluster(clusters, 3)
  let pp = @stats.pass_pow_k_plugin_cluster(clusters, 3)
  assert_eq(pu <= pp + 1.0e-12 && pp <= pk + 1.0e-12, true)

  let (wl, wh) = @stats.wilson_score_ci(0, 10)
  assert_eq(wl == 0.0 && wh > 0.2 && wh < 0.35, true)
  let (cl, ch) = @stats.clopper_pearson_ci(5, 10)
  assert_eq(cl > 0.18 && ch < 0.82, true)

  let needed = @stats.tasks_needed_for_margin(0.3, 0.05)
  assert_eq(needed > 200 && needed < 350, true)
  assert_eq(
    @stats.tost_equivalent(
      [0.0, 0.001, -0.001, 0.0, 0.002],
      0.02,
      resamples=500,
    ),
    true,
  )

  let mc = @stats.mcnemar_test(2, 10)
  assert_eq(mc.p_mid < mc.p_exact, true)
  assert_eq(mc.p_exact < 0.05, true)
}

///|
test "QC #17: BH FDR and Holm-Bonferroni monotonicity, bounds, and ordering" {
  @quickcheck.check(
    (raw : Array[UInt32]) => {
      if raw.length() > 15 {
        return true
      }
      let ps = raw.map(fn(x) { (x % 1001U).to_double() / 1000.0 })
      let q_bh = try! @stats.benjamini_hochberg(ps)
      let p_hm = try! @stats.holm_bonferroni(ps)
      let eps = 1.0e-12
      for i in 0..<ps.length() {
        if q_bh[i] < ps[i] - eps || q_bh[i] > 1.0 + eps {
          return false
        }
        if p_hm[i] < q_bh[i] - eps || p_hm[i] > 1.0 + eps {
          return false
        }
        for j in 0..<ps.length() {
          if ps[i] <= ps[j] && q_bh[i] > q_bh[j] + eps {
            return false
          }
        }
      }
      true
    },
    count=200,
    max_size=15,
    seed=20261222UL,
  )
}

///|
test "QC #18: paired permutation symmetry and zero-delta degeneracy" {
  @quickcheck.check(
    (raw : Array[Int32]) => {
      if raw.is_empty() || raw.length() > 10 {
        return true
      }
      let ds = raw.map(fn(x) { (x % 11).to_double() / 10.0 })
      let neg_ds = ds.map(fn(x) { -x })
      let p1 = try! @stats.paired_permutation_test(ds)
      let p2 = try! @stats.paired_permutation_test(neg_ds)
      let zeros = Array::make(ds.length(), 0.0)
      let pz = try! @stats.paired_permutation_test(zeros)
      (p1 - p2).abs() < 1.0e-12 && pz == 1.0
    },
    count=200,
    max_size=10,
    seed=20261223UL,
  )
}
