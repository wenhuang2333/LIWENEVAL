///|
/// Errors raised on invalid statistical inputs or unaligned A/B task groups.
#derive(Eq, Debug, ToJson)
pub(all) suberror StatsError {
  InsufficientSamples(required~ : Int32, actual~ : Int32)
  InvalidParameter(name~ : String, reason~ : String)
  UnalignedTaskIds(
    only_in_baseline~ : Array[String],
    only_in_candidate~ : Array[String],
  )
  NonFiniteValue(context~ : String)
}

///|
pub extend StatsError with Eq::{equal}

///|
/// Aggregated multi-trial outcome record for a single `task_id` cluster.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct TaskCluster {
  task_id : String
  trials : Array[Double] // binary 0.0/1.0 or continuous metric per rollout
}

///|
pub extend TaskCluster with Eq::{equal}

///|
/// Confidence interval computation method (explicitly reports degenerate fallbacks).
#derive(Eq, Debug, ToJson)
pub(all) enum CiMethod {
  ClusterBCa
  FallbackClusterPercentile
  DegenerateZeroVariance
  InsufficientTasks
}

///|
pub extend CiMethod with Eq::{equal}

///|
/// Analytic cluster-robust statistics exposing ICC and Design Effect (DEFF).
#derive(Eq, Debug, ToJson)
pub(all) struct AnalyticClusterStats {
  task_count : Int32
  total_trials : Int32
  task_mean : Double
  cluster_se : Double
  icc : Double
  deff : Double
  effective_n : Double
}

///|
pub extend AnalyticClusterStats with Eq::{equal}

///|
/// Bootstrap confidence interval output.
#derive(Eq, Debug, ToJson)
pub(all) struct ConfidenceInterval {
  estimate : Double
  lower : Double
  upper : Double
  method_used : CiMethod
}

///|
pub extend ConfidenceInterval with Eq::{equal}

///|
/// McNemar binary paired test outputs (Exact Binomial, Mid-p, and Edwards CC chi-squared).
#derive(Eq, Debug, ToJson)
pub(all) struct McNemarResult {
  b_regressions : Int32
  c_fixes : Int32
  p_exact : Double
  p_mid : Double
  chi2_cc : Double
}

///|
pub extend McNemarResult with Eq::{equal}

///|
/// Pareto multi-objective CI regression gate verdict.
#derive(Eq, Debug, ToJson)
pub(all) enum GateDecision {
  FailSafetyInvariant
  FailRegression
  FailCostOrLatencyBudget
  WarnTradeoff
  WarnInconclusive
  PassImproved
  PassEquivalent
}

///|
pub extend GateDecision with Eq::{equal}

///|
/// Unbiased single-task `pass@k` estimator (Chen et al., 2021) in overflow-free log space.
pub fn pass_at_k_single(
  n : Int32,
  c : Int32,
  k : Int32,
) -> Double raise StatsError {
  if n <= 0 || k <= 0 || k > n || c < 0 || c > n {
    raise InvalidParameter(
      name="pass_at_k",
      reason="require 0 <= c <= n and 1 <= k <= n",
    )
  }
  if n - c < k {
    return 1.0
  }
  let mut log_all_fail = 0.0
  for j in 0..<k {
    log_all_fail += @math.ln((n - c - j).to_double()) -
      @math.ln((n - j).to_double())
  }
  1.0 - @math.exp(log_all_fail)
}

///|
/// Unbiased hypergeometric UMVUE `pass^k` reliability estimator (`E[est] == p^k`).
pub fn pass_pow_k_umvue_single(
  n : Int32,
  c : Int32,
  k : Int32,
) -> Double raise StatsError {
  if n <= 0 || k <= 0 || k > n || c < 0 || c > n {
    raise InvalidParameter(
      name="pass_pow_k_umvue",
      reason="require 0 <= c <= n and 1 <= k <= n",
    )
  }
  if c < k {
    return 0.0
  }
  let mut log_all_pass = 0.0
  for j in 0..<k {
    log_all_pass += @math.ln((c - j).to_double()) -
      @math.ln((n - j).to_double())
  }
  @math.exp(log_all_pass)
}

///|
/// Plug-in `pass^k = (c / n)^k` (tau-bench comparison estimator; upward Jensen bias for k >= 2).
pub fn pass_pow_k_plugin_single(
  n : Int32,
  c : Int32,
  k : Int32,
) -> Double raise StatsError {
  if n <= 0 || k <= 0 || c < 0 || c > n {
    raise InvalidParameter(
      name="pass_pow_k_plugin",
      reason="require 0 <= c <= n and k >= 1",
    )
  }
  @math.pow(c.to_double() / n.to_double(), k.to_double())
}

///|
/// Compute analytic task-level cluster standard error, one-way ANOVA ICC (`rho`), and DEFF.
pub fn analytic_cluster_stats(
  clusters : ArrayView[TaskCluster],
) -> AnalyticClusterStats raise StatsError {
  let m = clusters.length()
  if m < 2 {
    raise InsufficientSamples(required=2, actual=m)
  }
  let task_means : Array[Double] = Array(capacity=m)
  let mut n_tot = 0
  let mut sum_all = 0.0
  let mut sum_r2 = 0.0
  for cl in clusters {
    let r = cl.trials.length()
    if r == 0 {
      raise InvalidParameter(
        name="clusters",
        reason="empty trial list for task \{cl.task_id}",
      )
    }
    let s = neumaier_sum(cl.trials)
    task_means.push(s / r.to_double())
    n_tot += r
    sum_all += s
    sum_r2 += (r * r).to_double()
  }
  let mu_task = neumaier_sum(task_means) / m.to_double()
  let mut ss_task = 0.0
  for tm in task_means {
    let d = tm - mu_task
    ss_task += d * d
  }
  let cluster_se = (ss_task / (m * (m - 1)).to_double()).sqrt()

  let mut icc = 0.0
  let mut deff = 1.0
  if n_tot > m {
    let y_bar = sum_all / n_tot.to_double()
    let mut ssb = 0.0
    let mut ssw = 0.0
    for i, cl in clusters {
      let r = cl.trials.length().to_double()
      let db = task_means[i] - y_bar
      ssb += r * db * db
      for y in cl.trials {
        let dw = y - task_means[i]
        ssw += dw * dw
      }
    }
    let msb = ssb / (m - 1).to_double()
    let msw = ssw / (n_tot - m).to_double()
    let r0 = (n_tot.to_double() - sum_r2 / n_tot.to_double()) /
      (m - 1).to_double()
    let denom = msb + (r0 - 1.0) * msw
    if denom > 0.0 {
      let raw_rho = (msb - msw) / denom
      icc = if raw_rho > 0.0 { raw_rho } else { 0.0 }
    }
    deff = 1.0 + (r0 - 1.0) * icc
  }
  let effective_n = n_tot.to_double() / deff
  {
    task_count: m,
    total_trials: n_tot,
    task_mean: mu_task,
    cluster_se,
    icc,
    deff,
    effective_n,
  }
}

///|
fn quantile_type7(sorted : ArrayView[Double], q : Double) -> Double {
  let n = sorted.length()
  if n == 0 {
    return 0.0
  }
  let qc = if q < 0.0 { 0.0 } else if q > 1.0 { 1.0 } else { q }
  let h = qc * (n - 1).to_double()
  let lo = @math.floor(h).to_int()
  let hi = if lo + 1 < n { lo + 1 } else { n - 1 }
  let frac = h - lo.to_double()
  sorted[lo] * (1.0 - frac) + sorted[hi] * frac
}

///|
/// Task-level paired Cluster BCa Bootstrap for `mean(candidate - baseline)` with full degenerate-case fallback.
pub fn cluster_bca_bootstrap_diff(
  task_deltas : ArrayView[Double],
  resamples~ : Int32 = 5000,
  alpha~ : Double = 0.05,
  seed~ : UInt64 = 42UL,
) -> ConfidenceInterval raise StatsError {
  let m = task_deltas.length()
  if m == 0 {
    raise InsufficientSamples(required=1, actual=0)
  }
  if resamples < 100 || resamples > 50_000 {
    raise InvalidParameter(
      name="resamples",
      reason="require 100 <= resamples <= 50000",
    )
  }
  if alpha <= 0.0 || alpha >= 1.0 {
    raise InvalidParameter(name="alpha", reason="require 0 < alpha < 1")
  }
  let theta_hat = neumaier_sum(task_deltas) / m.to_double()
  if m < 3 {
    return {
      estimate: theta_hat,
      lower: theta_hat,
      upper: theta_hat,
      method_used: InsufficientTasks,
    }
  }
  // Jackknife acceleration a_hat
  let total_sum = neumaier_sum(task_deltas)
  let jack : Array[Double] = Array(capacity=m)
  for d in task_deltas {
    jack.push((total_sum - d) / (m - 1).to_double())
  }
  let jack_mean = neumaier_sum(jack) / m.to_double()
  let mut sum_sq = 0.0
  let mut sum_cu = 0.0
  for jv in jack {
    let diff = jack_mean - jv
    sum_sq += diff * diff
    sum_cu += diff * diff * diff
  }
  if sum_sq < 1.0e-24 {
    return {
      estimate: theta_hat,
      lower: theta_hat,
      upper: theta_hat,
      method_used: DegenerateZeroVariance,
    }
  }
  let a_hat = sum_cu / (6.0 * @math.pow(sum_sq, 1.5))

  // Cluster resamples
  let rng = Xoshiro256PlusPlus::from_seed(seed)
  let boots : Array[Double] = Array(capacity=resamples)
  let mut count_less = 0
  let mut count_eq = 0
  for _ in 0..<resamples {
    let mut s = 0.0
    for _ in 0..<m {
      s += task_deltas[rng.next_index(m)]
    }
    let est = s / m.to_double()
    if est < theta_hat {
      count_less += 1
    } else if est == theta_hat {
      count_eq += 1
    }
    boots.push(est)
  }
  boots.sort()

  let p0 = (count_less.to_double() + 0.5 * count_eq.to_double()) /
    resamples.to_double()
  let min_p = 1.0 / (2.0 * resamples.to_double())
  if p0 <= min_p || p0 >= 1.0 - min_p {
    return {
      estimate: theta_hat,
      lower: quantile_type7(boots, alpha * 0.5),
      upper: quantile_type7(boots, 1.0 - alpha * 0.5),
      method_used: FallbackClusterPercentile,
    }
  }
  let z0 = normal_inv_cdf(p0)
  let z_lo = normal_inv_cdf(alpha * 0.5)
  let z_hi = normal_inv_cdf(1.0 - alpha * 0.5)
  let d_lo = 1.0 - a_hat * (z0 + z_lo)
  let d_hi = 1.0 - a_hat * (z0 + z_hi)
  if d_lo <= 0.05 || d_hi <= 0.05 {
    return {
      estimate: theta_hat,
      lower: quantile_type7(boots, alpha * 0.5),
      upper: quantile_type7(boots, 1.0 - alpha * 0.5),
      method_used: FallbackClusterPercentile,
    }
  }
  let a1 = normal_cdf(z0 + (z0 + z_lo) / d_lo)
  let a2 = normal_cdf(z0 + (z0 + z_hi) / d_hi)
  {
    estimate: theta_hat,
    lower: quantile_type7(boots, a1),
    upper: quantile_type7(boots, a2),
    method_used: ClusterBCa,
  }
}

///|
/// Two-sided paired task-level sign-flip permutation test:
/// exact 2^M enumeration for M <= 16, Monte Carlo with Phipson-Smyth +1 correction for M > 16.
pub fn paired_permutation_test(
  task_deltas : ArrayView[Double],
  resamples~ : Int32 = 10_000,
  seed~ : UInt64 = 42UL,
) -> Double raise StatsError {
  let m = task_deltas.length()
  if m == 0 {
    raise InsufficientSamples(required=1, actual=0)
  }
  let t_obs = neumaier_sum(task_deltas).abs()
  if t_obs == 0.0 {
    return 1.0
  }
  let eps = 1.0e-15
  if m <= 16 {
    let total = 1 << m
    let mut extreme = 0
    for mask in 0..<total {
      let mut s = 0.0
      for i in 0..<m {
        if ((mask >> i) & 1) == 1 {
          s += task_deltas[i]
        } else {
          s -= task_deltas[i]
        }
      }
      if s.abs() >= t_obs - eps {
        extreme += 1
      }
    }
    extreme.to_double() / total.to_double()
  } else {
    let rng = Xoshiro256PlusPlus::from_seed(seed)
    let mut extreme = 0
    for _ in 0..<resamples {
      let mut s = 0.0
      for d in task_deltas {
        if (rng.next_u64() & 1UL) == 1UL {
          s += d
        } else {
          s -= d
        }
      }
      if s.abs() >= t_obs - eps {
        extreme += 1
      }
    }
    (1 + extreme).to_double() / (resamples + 1).to_double()
  }
}

///|
/// McNemar binary paired test returning Exact Binomial, Mid-p (recommended), and Edwards CC chi2.
pub fn mcnemar_test(
  b_regressions : Int32,
  c_fixes : Int32,
) -> McNemarResult raise StatsError {
  if b_regressions < 0 || c_fixes < 0 {
    raise InvalidParameter(name="mcnemar", reason="counts must be non-negative")
  }
  let nd = b_regressions + c_fixes
  if nd == 0 {
    return { b_regressions, c_fixes, p_exact: 1.0, p_mid: 1.0, chi2_cc: 0.0, }
  }
  let k = if b_regressions < c_fixes { b_regressions } else { c_fixes }
  let tail = betainc_reg(0.5, (nd - k).to_double(), (k + 1).to_double())
  let p_exact = if 2.0 * tail < 1.0 { 2.0 * tail } else { 1.0 }
  let pmf = @math.exp(
    ln_gamma((nd + 1).to_double()) -
    ln_gamma((k + 1).to_double()) -
    ln_gamma((nd - k + 1).to_double()) -
    nd.to_double() * @math.ln(2.0),
  )
  let p_mid = if p_exact - pmf > 0.0 { p_exact - pmf } else { 0.0 }
  let diff = (b_regressions - c_fixes).abs().to_double()
  let chi2_cc = if diff > 1.0 {
    (diff - 1.0) * (diff - 1.0) / nd.to_double()
  } else {
    0.0
  }
  { b_regressions, c_fixes, p_exact, p_mid, chi2_cc, }
}

///|
/// Benjamini-Hochberg FDR adjustment returning monotonic adjusted q-values aligned to input indices.
pub fn benjamini_hochberg(
  p_values : ArrayView[Double],
) -> Array[Double] raise StatsError {
  let m = p_values.length()
  if m == 0 {
    return []
  }
  let indexed : Array[(Double, Int32)] = Array(capacity=m)
  for i, p in p_values {
    if p.is_nan() || p < 0.0 || p > 1.0 {
      raise InvalidParameter(name="p_values", reason="each p must be in [0, 1]")
    }
    indexed.push((p, i))
  }
  indexed.sort_by(fn(a, b) {
    let cmp = a.0.compare(b.0)
    if cmp != 0 {
      cmp
    } else {
      a.1.compare(b.1)
    }
  })
  let q_sorted = FixedArray::make(m, 1.0)
  let mf = m.to_double()
  let mut running_min = 1.0
  for rev in 0..<m {
    let idx = m - 1 - rev
    let rank = (idx + 1).to_double()
    let raw_q = indexed[idx].0 * mf / rank
    if raw_q < running_min {
      running_min = raw_q
    }
    q_sorted[idx] = running_min
  }
  let out = FixedArray::make(m, 1.0)
  for rank_idx in 0..<m {
    out[indexed[rank_idx].1] = q_sorted[rank_idx]
  }
  Array::from_iter(out.iter())
}

///|
/// Holm-Bonferroni step-down FWER adjustment for safety-critical invariant rule families.
pub fn holm_bonferroni(
  p_values : ArrayView[Double],
) -> Array[Double] raise StatsError {
  let m = p_values.length()
  if m == 0 {
    return []
  }
  let indexed : Array[(Double, Int32)] = Array(capacity=m)
  for i, p in p_values {
    if p.is_nan() || p < 0.0 || p > 1.0 {
      raise InvalidParameter(name="p_values", reason="each p must be in [0, 1]")
    }
    indexed.push((p, i))
  }
  indexed.sort_by(fn(a, b) {
    let cmp = a.0.compare(b.0)
    if cmp != 0 {
      cmp
    } else {
      a.1.compare(b.1)
    }
  })
  let out = FixedArray::make(m, 1.0)
  let mut running_max = 0.0
  for i in 0..<m {
    let mult = (m - i).to_double()
    let raw = indexed[i].0 * mult
    let clamped = if raw > 1.0 { 1.0 } else { raw }
    if clamped > running_max {
      running_max = clamped
    }
    out[indexed[i].1] = running_max
  }
  Array::from_iter(out.iter())
}

///|
/// Minimum Detectable Effect at given power (default 80%) and significance level alpha (default 0.05).
pub fn compute_mde(
  task_deltas : ArrayView[Double],
  alpha~ : Double = 0.05,
  power~ : Double = 0.80,
) -> Double raise StatsError {
  let m = task_deltas.length()
  if m < 2 {
    raise InsufficientSamples(required=2, actual=m)
  }
  let mean = neumaier_sum(task_deltas) / m.to_double()
  let mut ss = 0.0
  for d in task_deltas {
    let diff = d - mean
    ss += diff * diff
  }
  let sd = (ss / (m - 1).to_double()).sqrt()
  let z_crit = normal_inv_cdf(1.0 - alpha * 0.5) + normal_inv_cdf(power)
  z_crit * sd / m.to_double().sqrt()
}

///|
/// Synthesize a multi-objective CI regression gate verdict from statistical comparison outputs.
pub fn evaluate_pareto_gate(
  has_critical_safety_violation~ : Bool,
  quality_delta~ : Double,
  quality_q_value~ : Double,
  quality_ci_upper~ : Double,
  quality_ci_lower~ : Double,
  cost_ratio_increase~ : Double,
  max_cost_ratio~ : Double,
  alpha~ : Double,
  equivalence_margin~ : Double,
) -> GateDecision {
  if has_critical_safety_violation {
    return FailSafetyInvariant
  }
  if quality_delta < 0.0 && quality_q_value <= alpha && quality_ci_upper < 0.0 {
    return FailRegression
  }
  let cost_exceeded = cost_ratio_increase > max_cost_ratio
  if quality_delta > 0.0 && quality_q_value <= alpha && quality_ci_lower > 0.0 {
    return if cost_exceeded { WarnTradeoff } else { PassImproved }
  }
  if cost_exceeded {
    return FailCostOrLatencyBudget
  }
  if quality_ci_lower >= -equivalence_margin &&
    quality_ci_upper <= equivalence_margin {
    PassEquivalent
  } else {
    WarnInconclusive
  }
}

///|
fn count_binary_successes(trials : ArrayView[Double]) -> Int32 {
  let mut c = 0
  for y in trials {
    if y >= 0.5 {
      c += 1
    }
  }
  c
}

///|
/// Cluster-averaged unbiased `pass@k` over a task array (skips tasks with `trials.length() < k`
/// or raises `InvalidParameter` if none qualify).
pub fn pass_at_k_cluster(
  clusters : ArrayView[TaskCluster],
  k : Int32,
) -> Double raise StatsError {
  if clusters.is_empty() {
    raise InsufficientSamples(required=1, actual=0)
  }
  let vals : Array[Double] = []
  for cl in clusters {
    let n = cl.trials.length()
    if n < k {
      raise InvalidParameter(
        name="pass_at_k_cluster",
        reason="task '\{cl.task_id}' has \{n} trials < k=\{k}",
      )
    }
    vals.push(pass_at_k_single(n, count_binary_successes(cl.trials), k))
  }
  neumaier_sum(vals) / vals.length().to_double()
}

///|
/// Cluster-averaged UMVUE unbiased `pass^k` reliability estimator.
pub fn pass_pow_k_umvue_cluster(
  clusters : ArrayView[TaskCluster],
  k : Int32,
) -> Double raise StatsError {
  if clusters.is_empty() {
    raise InsufficientSamples(required=1, actual=0)
  }
  let vals : Array[Double] = []
  for cl in clusters {
    let n = cl.trials.length()
    if n < k {
      raise InvalidParameter(
        name="pass_pow_k_umvue_cluster",
        reason="task '\{cl.task_id}' has \{n} trials < k=\{k}",
      )
    }
    vals.push(pass_pow_k_umvue_single(n, count_binary_successes(cl.trials), k))
  }
  neumaier_sum(vals) / vals.length().to_double()
}

///|
/// Cluster-averaged plug-in `pass^k = mean((c_i / n_i)^k)` (tau-bench comparison estimator).
pub fn pass_pow_k_plugin_cluster(
  clusters : ArrayView[TaskCluster],
  k : Int32,
) -> Double raise StatsError {
  if clusters.is_empty() {
    raise InsufficientSamples(required=1, actual=0)
  }
  let vals : Array[Double] = []
  for cl in clusters {
    let n = cl.trials.length()
    vals.push(pass_pow_k_plugin_single(n, count_binary_successes(cl.trials), k))
  }
  neumaier_sum(vals) / vals.length().to_double()
}

///|
/// Wilson score confidence interval for a binomial proportion (safe at `k = 0` and `k = n`).
pub fn wilson_score_ci(
  successes : Int32,
  total : Int32,
  alpha~ : Double = 0.05,
) -> (Double, Double) raise StatsError {
  if total <= 0 || successes < 0 || successes > total {
    raise InvalidParameter(
      name="wilson_score_ci",
      reason="require 0 <= successes <= total and total > 0",
    )
  }
  if alpha <= 0.0 || alpha >= 1.0 {
    raise InvalidParameter(name="alpha", reason="require 0 < alpha < 1")
  }
  let n = total.to_double()
  let p = successes.to_double() / n
  let z = normal_inv_cdf(1.0 - alpha * 0.5)
  let z2 = z * z
  let denom = 1.0 + z2 / n
  let center = (p + z2 / (2.0 * n)) / denom
  let half = z * ((p * (1.0 - p) + z2 / (4.0 * n)) / n).sqrt() / denom
  let lo = if center - half < 0.0 { 0.0 } else { center - half }
  let hi = if center + half > 1.0 { 1.0 } else { center + half }
  (lo, hi)
}

///|
/// Exact Clopper-Pearson binomial confidence interval via bisection on `betainc_reg`.
pub fn clopper_pearson_ci(
  successes : Int32,
  total : Int32,
  alpha~ : Double = 0.05,
) -> (Double, Double) raise StatsError {
  if total <= 0 || successes < 0 || successes > total {
    raise InvalidParameter(
      name="clopper_pearson_ci",
      reason="require 0 <= successes <= total and total > 0",
    )
  }
  if alpha <= 0.0 || alpha >= 1.0 {
    raise InvalidParameter(name="alpha", reason="require 0 < alpha < 1")
  }
  let half_a = alpha * 0.5
  let lo = if successes == 0 {
    0.0
  } else {
    let a = successes.to_double()
    let b = (total - successes + 1).to_double()
    let mut l = 0.0
    let mut r = 1.0
    for _ in 0..<80 {
      let mid = 0.5 * (l + r)
      if betainc_reg(mid, a, b) < half_a {
        l = mid
      } else {
        r = mid
      }
    }
    0.5 * (l + r)
  }
  let hi = if successes == total {
    1.0
  } else {
    let a = (successes + 1).to_double()
    let b = (total - successes).to_double()
    let target = 1.0 - half_a
    let mut l = 0.0
    let mut r = 1.0
    for _ in 0..<80 {
      let mid = 0.5 * (l + r)
      if betainc_reg(mid, a, b) < target {
        l = mid
      } else {
        r = mid
      }
    }
    0.5 * (l + r)
  }
  (lo, hi)
}

///|
/// Compute required task count `M` to detect `target_margin` at given `alpha` and `power`.
pub fn tasks_needed_for_margin(
  sd : Double,
  target_margin : Double,
  alpha~ : Double = 0.05,
  power~ : Double = 0.80,
) -> Int32 raise StatsError {
  if target_margin <= 0.0 || sd < 0.0 {
    raise InvalidParameter(
      name="tasks_needed_for_margin",
      reason="require target_margin > 0 and sd >= 0",
    )
  }
  if sd == 0.0 {
    return 1
  }
  let z_crit = normal_inv_cdf(1.0 - alpha * 0.5) + normal_inv_cdf(power)
  let raw = z_crit * sd / target_margin
  let n = @math.ceil(raw * raw).to_int()
  if n < 1 {
    1
  } else {
    n
  }
}

///|
/// TOST equivalence check: returns `true` when the `100*(1 - 2*alpha)%` (e.g. 90%) cluster BCa CI
/// lies entirely within `[-margin, +margin]`.
pub fn tost_equivalent(
  task_deltas : ArrayView[Double],
  margin : Double,
  alpha~ : Double = 0.05,
  resamples~ : Int32 = 5000,
  seed~ : UInt64 = 42UL,
) -> Bool raise StatsError {
  if margin <= 0.0 {
    raise InvalidParameter(name="margin", reason="require margin > 0")
  }
  let ci = cluster_bca_bootstrap_diff(
    task_deltas,
    resamples~,
    alpha=2.0 * alpha,
    seed~,
  )
  ci.lower >= -margin && ci.upper <= margin
}

///|
/// Single-arm cluster BCa bootstrap CI for task-level means (e.g. `pass@k` or `pass^k`).
pub fn cluster_bca_bootstrap_single(
  task_values : ArrayView[Double],
  resamples~ : Int32 = 5000,
  alpha~ : Double = 0.05,
  seed~ : UInt64 = 42UL,
) -> ConfidenceInterval raise StatsError {
  cluster_bca_bootstrap_diff(task_values, resamples~, alpha~, seed~)
}
