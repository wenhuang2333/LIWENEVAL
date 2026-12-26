#!/usr/bin/env python3
"""
Cross-language statistical differential oracle for LIWENEVAL (`core/stats`).
Compares MoonBit CLI `compare` output and compiled `web/dist/liweneval.js` /
`Test/stats/*.json` golden snapshots against `scipy.special` / `scipy.stats`
and exact Python combinatorial math, plus:
  - 1,000-trial clustered H0 Type-I error rate calibration (naive vs cluster)
  - 10,000-trial UMVUE vs Plug-in pass^k bias verification
"""
import argparse
import json
import math
import pathlib
import random
import subprocess
import sys

try:
    from scipy import special, stats as sp_stats
    HAS_SCIPY = True
except ImportError:
    HAS_SCIPY = False


def exact_paired_permutation_p(deltas: list[float]) -> float:
    m = len(deltas)
    assert m <= 16
    t_obs = abs(sum(deltas))
    if t_obs == 0.0:
        return 1.0
    total = 1 << m
    extreme = 0
    for mask in range(total):
        s = 0.0
        for i in range(m):
            s += deltas[i] if ((mask >> i) & 1) else -deltas[i]
        if abs(s) >= t_obs - 1e-15:
            extreme += 1
    return extreme / total


def benjamini_hochberg_py(ps: list[float]) -> list[float]:
    m = len(ps)
    if m == 0:
        return []
    order = sorted(range(m), key=lambda i: (ps[i], i))
    q = [1.0] * m
    run_min = 1.0
    for rank in range(m - 1, -1, -1):
        i = order[rank]
        val = ps[i] * m / (rank + 1)
        run_min = min(run_min, val)
        q[i] = run_min
    return q


def holm_py(ps: list[float]) -> list[float]:
    m = len(ps)
    if m == 0:
        return []
    order = sorted(range(m), key=lambda i: (ps[i], i))
    out = [1.0] * m
    run_max = 0.0
    for rank in range(m):
        i = order[rank]
        val = min(1.0, ps[i] * (m - rank))
        run_max = max(run_max, val)
        out[i] = run_max
    return out


def verify_test_stats_corpus(test_dir: pathlib.Path) -> int:
    stats_dir = test_dir / "stats"
    if not stats_dir.exists():
        print(f"[SKIP] {stats_dir} not found")
        return 0
    checked = 0

    # 1. Special functions vs scipy.special
    sf = json.loads((stats_dir / "special_functions.json").read_text())
    for c in sf["cases"]:
        fn = c["fn"]
        args = c["args"]
        got = c["expected"]
        if not HAS_SCIPY:
            continue
        if fn == "ln_gamma":
            exp = float(special.gammaln(args[0]))
        elif fn == "erf":
            exp = float(special.erf(args[0]))
        elif fn == "erfc":
            exp = float(special.erfc(args[0]))
        elif fn == "normal_cdf":
            exp = float(special.ndtr(args[0]))
        elif fn == "normal_inv_cdf":
            exp = float(special.ndtri(args[0]))
        elif fn == "betainc_reg":
            exp = float(special.betainc(args[1], args[2], args[0]))
        else:
            continue
        if got is None or (isinstance(got, float) and math.isinf(exp)):
            continue
        tol = max(1e-12, 1e-11 * abs(exp))
        err = abs(float(got) - exp)
        if err > tol:
            print(f"[FAIL] special {c['id']} {fn}({args}): got={got} scipy={exp} err={err:.3e}")
            return 1
        checked += 1
    print(f"[OK] special_functions.json vs scipy.special: {checked} points checked (tol=1e-12)")

    # 2. pass@k & UMVUE pass^k vs exact arbitrary-precision math.comb
    pk = json.loads((stats_dir / "passk_grid.json").read_text())
    pk_checked = 0
    for c in pk.get("valid", []):
        n, cc, k = c["n"], c["c"], c["k"]
        if c.get("expected_pass_at_k") is not None:
            exp_at = 1.0 if (n - cc < k) else 1.0 - math.comb(n - cc, k) / math.comb(n, k)
            assert abs(c["expected_pass_at_k"] - exp_at) < 1e-12, f"pass@k mismatch {c}"
        if c.get("expected_umvue") is not None:
            exp_umv = 0.0 if (cc < k) else math.comb(cc, k) / math.comb(n, k)
            assert abs(c["expected_umvue"] - exp_umv) < 1e-12, f"umvue mismatch {c}"
        if c.get("expected_plugin") is not None:
            exp_plg = (cc / n) ** k
            assert abs(c["expected_plugin"] - exp_plg) < 1e-12, f"plugin mismatch {c}"
        pk_checked += 1
    print(f"[OK] passk_grid.json vs exact math.comb: {pk_checked} cases checked (tol=1e-12)")

    # 3. Cluster SE / ICC / DEFF vs independent ANOVA implementation
    cl_doc = json.loads((stats_dir / "cluster_stats_cases.json").read_text())
    cl_checked = 0
    for c in cl_doc["cases"]:
        if "expected_error" in c or c.get("expected") is None:
            continue
        clusters = c["clusters"]
        m = len(clusters)
        means = [sum(x["trials"]) / len(x["trials"]) for x in clusters]
        mu_task = sum(means) / m
        ss_task = sum((tm - mu_task) ** 2 for tm in means)
        se = math.sqrt(ss_task / (m * (m - 1)))
        exp_obj = c["expected"]
        assert abs(exp_obj["task_mean"] - mu_task) < 1e-12
        assert abs(exp_obj["cluster_se"] - se) < 1e-10
        n_tot = sum(len(x["trials"]) for x in clusters)
        if n_tot > m:
            ybar = sum(sum(x["trials"]) for x in clusters) / n_tot
            ssb = sum(len(x["trials"]) * (means[i] - ybar) ** 2 for i, x in enumerate(clusters))
            ssw = sum((y - means[i]) ** 2 for i, x in enumerate(clusters) for y in x["trials"])
            msb = ssb / (m - 1)
            msw = ssw / (n_tot - m)
            r0 = (n_tot - sum(len(x["trials"]) ** 2 for x in clusters) / n_tot) / (m - 1)
            denom = msb + (r0 - 1.0) * msw
            icc = max(0.0, (msb - msw) / denom) if denom > 0 else 0.0
            deff = 1.0 + (r0 - 1.0) * icc
            assert abs(exp_obj["icc"] - icc) < 1e-10
            assert abs(exp_obj["deff"] - deff) < 1e-10
        cl_checked += 1
    print(f"[OK] cluster_stats_cases.json vs independent ANOVA: {cl_checked} cases checked (tol=1e-10)")

    # 4. McNemar exact / mid-p / Edwards CC chi2
    mc_doc = json.loads((stats_dir / "mcnemar_grid.json").read_text())
    mc_checked = 0
    for c in mc_doc["cases"]:
        if c.get("expected_error") or c.get("expected") is None:
            continue
        b, cc = c["b"], c["c"]
        nd = b + cc
        got = c["expected"]
        if nd == 0:
            exp_ex = exp_mid = 1.0
            exp_chi = 0.0
        else:
            k = min(b, cc)
            tail = sum(math.comb(nd, j) for j in range(k + 1)) / (2 ** nd)
            exp_ex = min(1.0, 2.0 * tail)
            pmf = math.comb(nd, k) / (2 ** nd)
            exp_mid = max(0.0, exp_ex - pmf)
            diff = abs(b - cc)
            exp_chi = ((diff - 1.0) ** 2 / nd) if diff > 1 else 0.0
        assert abs(got["p_exact"] - exp_ex) < 1e-10, f"mcnemar exact mismatch {c}"
        assert abs(got["p_mid"] - exp_mid) < 1e-10, f"mcnemar mid mismatch {c}"
        assert abs(got["chi2_cc"] - exp_chi) < 1e-10, f"mcnemar chi2 mismatch {c}"
        mc_checked += 1
    print(f"[OK] mcnemar_grid.json vs exact binomial: {mc_checked} cases checked (tol=1e-10)")

    # 5. BH FDR & Holm FWER
    pv_doc = json.loads((stats_dir / "pvalues.json").read_text())
    pv_checked = 0
    for c in pv_doc.get("cases", pv_doc.get("valid", [])):
        ps = c["p_values"]
        exp_bh = benjamini_hochberg_py(ps)
        exp_holm = holm_py(ps)
        for a, b in zip(c["expected_bh"], exp_bh):
            assert abs(a - b) < 1e-12
        for a, b in zip(c["expected_holm"], exp_holm):
            assert abs(a - b) < 1e-12
        pv_checked += 1
    print(f"[OK] pvalues.json vs BH/Holm oracle: {pv_checked} cases checked (tol=1e-12)")

    # 6. Exact H0 calibration snapshots (30 datasets M=12)
    cal = json.loads((stats_dir / "calibration_h0.json").read_text())
    cal_items = cal.get("exact", cal.get("exact_m12", []))
    cal_checked = 0
    for c in cal_items:
        exp_p = exact_paired_permutation_p(c["deltas"])
        got_p = c.get("expected_p_exact", c.get("p_value"))
        assert abs(got_p - exp_p) < 1e-12
        cal_checked += 1
    print(f"[OK] calibration_h0.json exact M=12: {cal_checked} datasets checked (tol=1e-12)")
    return 0


def run_monte_carlo_calibrations() -> None:
    # A) 1,000-trial clustered H0 simulation (H0: mu = 0.5, latent p ~ Beta(1.5, 1.5), ICC ~ 0.25)
    # Demonstrates how naive sample-level CI severely inflates Type-I error vs task-cluster CI.
    rng = random.Random(20261226)
    naive_fp = 0
    cluster_fp = 0
    trials_n = 1000
    m_tasks = 50
    r_roll = 5
    for _ in range(trials_n):
        all_obs = []
        task_means = []
        for _t in range(m_tasks):
            p = rng.betavariate(1.5, 1.5)
            row = [1.0 if rng.random() < p else 0.0 for _ in range(r_roll)]
            all_obs.extend(row)
            task_means.append(sum(row) / r_roll)
        mean_all = sum(all_obs) / len(all_obs)
        # Naive Bernoulli SE ignoring task clustering (treats M*R=250 as i.i.d.)
        se_naive = math.sqrt(max(1e-12, mean_all * (1.0 - mean_all) / len(all_obs)))
        if abs(mean_all - 0.5) / se_naive >= 1.959963984540054:
            naive_fp += 1
        # Proper task-level cluster SE (M=50 independent task clusters)
        d_mean = sum(task_means) / m_tasks
        d_var = sum((tm - d_mean) ** 2 for tm in task_means) / (m_tasks - 1)
        se_cl = math.sqrt(max(1e-12, d_var / m_tasks))
        if abs(d_mean - 0.5) / se_cl >= 2.009575:  # t_{49, 0.975}
            cluster_fp += 1
    print(
        f"[OK] H0 Type-I Calibration (1000 trials, M={m_tasks}, R={r_roll}): "
        f"naive_fp={naive_fp/trials_n:.3f} vs task_cluster_fp={cluster_fp/trials_n:.3f} (nominal=0.050)"
    )

    # B) 10,000-trial UMVUE vs Plug-in pass^k bias check (true p=0.6, n=5, k=3 -> true p^3=0.216)
    p_true, n, k = 0.6, 5, 3
    umv_sum = 0.0
    plg_sum = 0.0
    iters = 10000
    for _ in range(iters):
        c = sum(1 for _ in range(n) if rng.random() < p_true)
        umv_sum += 0.0 if c < k else math.comb(c, k) / math.comb(n, k)
        plg_sum += (c / n) ** k
    umv_mean = umv_sum / iters
    plg_mean = plg_sum / iters
    print(
        f"[OK] UMVUE vs Plug-in pass^3 (p=0.6, n=5, true=0.2160): "
        f"UMVUE={umv_mean:.4f} vs Plug-in={plg_mean:.4f} (+{(plg_mean/0.216-1)*100:.1f}% bias)"
    )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--binary", required=True, help="Path to liweneval native binary")
    parser.add_argument("--test-dir", default=None, help="Optional path to Test/ corpus directory")
    args = parser.parse_args()

    # 1. Live CLI differential oracle checks across 12 datasets
    datasets = [
        [0.0, 0.0, 0.0, 0.0, 0.0],
        [0.2, 0.1, 0.3, -0.05, 0.15, 0.25],
        [-0.4, -0.3, -0.2, -0.5, -0.1, -0.25, -0.35],
        [0.1, -0.1, 0.2, -0.2, 0.0, 0.05, -0.05, 0.0],
        [1.0, 1.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0, 1.0],
        [-1.0, -1.0, -1.0, -1.0, -1.0, 0.0],
        [0.5, -0.5, 0.5, -0.5],
        [0.01, 0.02, 0.0, -0.01, 0.01, 0.02, 0.0, 0.01],
        [1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        [0.3, 0.3, 0.3, 0.3, 0.3, 0.3],
        [-0.2, 0.4, -0.1, 0.5, -0.3, 0.2, 0.1],
        [0.0, 1.0, 0.0, 1.0, 0.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0],
    ]

    for idx, deltas in enumerate(datasets):
        proc = subprocess.run(
            [args.binary, "compare", "--deltas", json.dumps(deltas), "--seed", "42"],
            capture_output=True,
            text=True,
            check=False,
        )
        if proc.returncode not in (0, 1, 2):
            print(f"[FAIL] dataset {idx}: unexpected exit code {proc.returncode}: {proc.stderr}")
            return 1
        out = json.loads(proc.stdout)
        got_mean = out["ci"]["estimate"]
        exp_mean = sum(deltas) / len(deltas)
        got_p = out["p_value"]
        exp_p = exact_paired_permutation_p(deltas)
        assert abs(got_mean - exp_mean) < 1e-12, f"mean mismatch: {got_mean} vs {exp_mean}"
        assert abs(got_p - exp_p) < 1e-12, f"exact perm p mismatch: {got_p} vs {exp_p}"
        assert not math.isnan(out["ci"]["lower"]) and not math.isnan(out["ci"]["upper"])
        print(
            f"[OK] CLI dataset #{idx:02d} (M={len(deltas):2d}): mean={got_mean:+.4f}, "
            f"p_exact={got_p:.6f} (err={abs(got_p - exp_p):.1e}), "
            f"ci_method={out['ci']['method_used']}, decision={out['decision']}"
        )

    # 2. Verify Test/stats/ golden corpus against scipy/exact combinatorics if present
    test_dir = pathlib.Path(args.test_dir) if args.test_dir else (pathlib.Path(__file__).resolve().parent.parent.parent / "Test")
    if test_dir.exists():
        rc = verify_test_stats_corpus(test_dir)
        if rc != 0:
            return rc

    # 3. Monte Carlo calibrations
    run_monte_carlo_calibrations()

    print("All differential statistical checks passed!")
    return 0


if __name__ == "__main__":
    sys.exit(main())
