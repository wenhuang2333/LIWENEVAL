# Statistical Methodology (`core/stats`)

`core/stats` is a zero-dependency numerical inference engine designed for clustered AI agent evaluations where each `task_id` has $R_i$ correlated rollouts.

## Implemented Estimators & Tests

1. **Special Functions (`src/core/stats/special.mbt`)**
   - `ln_gamma`: Lanczos ($g=7, n=9$) with Euler reflection; verified `< 1e-12` vs `scipy.special.gammaln`.
   - `erfc` / `erf` / `normal_cdf`: W. J. Cody (1969) rational Chebyshev approximation; verified `< 1e-12` vs `scipy.special`.
   - `normal_inv_cdf`: Peter Acklam rational approximation + 1 Halley refinement step; verified `< 1e-12` vs `scipy.special.ndtri`.
   - `betainc_reg`: Modified Lentz continued fraction; verified `< 1e-12` vs `scipy.special.betainc`.
2. **Capability & Reliability**
   - `pass@k` (Chen et al., 2021) in overflow-free log space.
   - `pass^k` UMVUE $\binom{c}{k}/\binom{n}{k}$ (strictly unbiased, $\mathbb{E}[\hat{\theta}] = p^k$) alongside plug-in $(c/n)^k$ for $\tau$-bench comparison.
   - Monotonic chain verified by QuickCheck #16: $0 \le \widehat{\text{pass}^k}_{\text{UMVUE}} \le \widehat{\text{pass}^k}_{\text{plugin}} \le \widehat{\text{pass@}1} \le \widehat{\text{pass@}k} \le 1$.
3. **Cluster-Aware Inference**
   - One-way random-effects ANOVA ICC ($\hat{\rho}$), design effect (DEFF), effective sample size ($M_{\text{eff}}$), and task-level cluster SE.
   - Deterministic `SplitMix64` + `Xoshiro256++` PRNG (bit-exact across all 4 MoonBit backends).
   - Task-level paired Cluster BCa Bootstrap with automatic degenerate fallback (`InsufficientTasks`, `DegenerateZeroVariance`, `FallbackClusterPercentile`).
   - Wilson score and exact Clopper-Pearson binomial intervals.
4. **Hypothesis Testing & Multiple Comparisons**
   - Two-sided paired task-level sign-flip permutation test: exact $2^M$ enumeration ($M \le 16$), Monte Carlo with Phipson-Smyth `+1` correction ($M > 16$).
   - McNemar test: exact binomial, mid-p, and Edwards continuity-corrected $\chi^2$.
   - Benjamini-Hochberg FDR (`q`-values) and Holm-Bonferroni FWER.
   - MDE (80% power), `tasks_needed_for_margin`, TOST equivalence check, and 7-state Pareto regression gate.

## Calibration Results

Executed by `python3 scripts/verify_stats.py`:
- **43/43** `special_functions.json` points match `scipy.special` within `1e-12`.
- **12/12** live CLI paired permutation tests match exact Python $2^M$ enumeration with `0.0e+00` error.
- **1,000-trial clustered $H_0$ calibration** ($M=50, R=5, p_i \sim \text{Beta}(1.5, 1.5)$): naive i.i.d. sample CI produces **16.0%** false positives (3.2x inflation), whereas task-level cluster inference lands at **5.0%** (nominal `5.0%`).
- **10,000-trial `pass^3` simulation** ($p=0.6, n=5$, true $p^3 = 0.2160$): UMVUE mean = **0.2188** vs Plug-in mean = **0.3029** (**+40.2%** upward Jensen bias).
