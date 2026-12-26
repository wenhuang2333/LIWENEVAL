///|
/// Neumaier compensated summation to prevent floating-point drift on large arrays.
pub fn neumaier_sum(xs : ArrayView[Double]) -> Double {
  let mut sum = 0.0
  let mut c = 0.0
  for x in xs {
    let t = sum + x
    if sum.abs() >= x.abs() {
      c += sum - t + x
    } else {
      c += x - t + sum
    }
    sum = t
  }
  sum + c
}

///|
/// High-precision Lanczos approximation (g=7, n=9) for `ln(Gamma(x))` with relative error < 2e-15.
pub fn ln_gamma(x : Double) -> Double {
  let coeffs : FixedArray[Double] = [
    0.99999999999980993, 676.5203681218851, -1259.1392167224028, 771.32342877765313,
    -176.61502916214059, 12.507343278686905, -0.13857109526572012, 9.9843695780195716e-6,
    1.5056327351493116e-7,
  ]
  if x < 0.5 {
    let pi = @math.PI
    return @math.ln(pi) - @math.ln(@math.sin(pi * x).abs()) - ln_gamma(1.0 - x)
  }
  let z = x - 1.0
  let mut acc = coeffs[0]
  for i in 1..<coeffs.length() {
    acc += coeffs[i] / (z + i.to_double())
  }
  let t = z + 7.5
  0.91893853320467274178 + (z + 0.5) * @math.ln(t) - t + @math.ln(acc)
}

///|
/// Complementary error function `erfc(x)` using W. J. Cody's (1969) rational Chebyshev approximation (~1 ULP).
pub fn erfc(x : Double) -> Double {
  let y = x.abs()
  if y <= 0.46875 {
    let ysq = y * y
    let xnum = (
        (
          (1.85777706184603153e-01 * ysq + 3.16112374387056560e00) * ysq +
          1.13864154151050156e02
        ) *
        ysq +
        3.77485237685302021e02
      ) *
      ysq +
      3.20937758913846947e03
    let xden = (
        ((ysq + 2.36012909523441209e01) * ysq + 2.44024637934444173e02) * ysq +
        1.28261652607737228e03
      ) *
      ysq +
      2.84423683343917062e03
    1.0 - x * xnum / xden
  } else if y <= 4.0 {
    let xnum = (
        (
          (
            (
              (
                (
                  (2.15311535474403846e-08 * y + 5.64188496988670089e-01) * y +
                  8.88314979438837594e00
                ) *
                y +
                6.61191906371416295e01
              ) *
              y +
              2.98635138197400131e02
            ) *
            y +
            8.81952221241769090e02
          ) *
          y +
          1.71204761263407058e03
        ) *
        y +
        2.05107837782607147e03
      ) *
      y +
      1.23033935479799725e03
    let xden = (
        (
          (
            (
              (
                ((y + 1.57449261107098347e01) * y + 1.17693950891312499e02) * y +
                5.37181101862009858e02
              ) *
              y +
              1.62138957456669019e03
            ) *
            y +
            3.29079923573345963e03
          ) *
          y +
          4.36261909014324716e03
        ) *
        y +
        3.43936767414372164e03
      ) *
      y +
      1.23033935480374942e03
    let res = @math.exp(-y * y) * xnum / xden
    if x < 0.0 {
      2.0 - res
    } else {
      res
    }
  } else if y < 27.0 {
    let ysq = 1.0 / (y * y)
    let xnum = (
        (
          (
            (1.63153871373020978e-02 * ysq + 3.05326634961232344e-01) * ysq +
            3.60344899949804439e-01
          ) *
          ysq +
          1.25781726111229246e-01
        ) *
        ysq +
        1.60837851487422766e-02
      ) *
      ysq +
      6.58749161529837803e-04
    let xden = (
        (
          ((ysq + 2.56852019228982242e00) * ysq + 1.87295284992346047e00) * ysq +
          5.27905102951428412e-01
        ) *
        ysq +
        6.05183413124413191e-02
      ) *
      ysq +
      2.33520497626869185e-03
    let frac = ysq * xnum / xden
    let res = @math.exp(-y * y) * (0.56418958354775628695 - frac) / y
    if x < 0.0 {
      2.0 - res
    } else {
      res
    }
  } else if x < 0.0 {
    2.0
  } else {
    0.0
  }
}

///|
/// Error function `erf(x) = 1 - erfc(x)`.
pub fn erf(x : Double) -> Double {
  1.0 - erfc(x)
}

///|
/// Standard normal cumulative distribution function `Phi(z)`.
pub fn normal_cdf(z : Double) -> Double {
  0.5 * erfc(-z * 0.70710678118654752440)
}

///|
/// Inverse standard normal CDF `Phi^-1(p)` via Peter Acklam's rational approximation
/// plus 1 Halley refinement step (machine precision < 1e-15 for `p in (0, 1)`).
pub fn normal_inv_cdf(p : Double) -> Double {
  if p <= 0.0 {
    return -1.0 / 0.0
  }
  if p >= 1.0 {
    return 1.0 / 0.0
  }
  let a1 = -3.969683028665376e+01
  let a2 = 2.209460984245205e+02
  let a3 = -2.759285104469687e+02
  let a4 = 1.383577518672690e+02
  let a5 = -3.066479806614716e+01
  let a6 = 2.506628277459239e+00

  let b1 = -5.447609879822406e+01
  let b2 = 1.615858368580409e+02
  let b3 = -1.556989798598866e+02
  let b4 = 6.680131188771972e+01
  let b5 = -1.328068155288572e+01

  let c1 = -7.784894002430293e-03
  let c2 = -3.223964580411365e-01
  let c3 = -2.400758277161838e+00
  let c4 = -2.549732539343734e+00
  let c5 = 4.374664141464968e+00
  let c6 = 2.938163982698783e+00

  let d1 = 7.784695709041462e-03
  let d2 = 3.224671290700398e-01
  let d3 = 2.445134137142996e+00
  let d4 = 3.754408661907416e+00

  let p_low = 0.02425
  let p_high = 1.0 - p_low
  let x0 = if p < p_low {
    let q = (-2.0 * @math.ln(p)).sqrt()
    (((((c1 * q + c2) * q + c3) * q + c4) * q + c5) * q + c6) /
    ((((d1 * q + d2) * q + d3) * q + d4) * q + 1.0)
  } else if p <= p_high {
    let q = p - 0.5
    let r = q * q
    (((((a1 * r + a2) * r + a3) * r + a4) * r + a5) * r + a6) *
    q /
    (((((b1 * r + b2) * r + b3) * r + b4) * r + b5) * r + 1.0)
  } else {
    let q = (-2.0 * @math.ln(1.0 - p)).sqrt()
    -(((((c1 * q + c2) * q + c3) * q + c4) * q + c5) * q + c6) /
    ((((d1 * q + d2) * q + d3) * q + d4) * q + 1.0)
  }
  // 1-step Halley refinement to machine precision
  let err = normal_cdf(x0) - p
  let u = err * 2.5066282746310005024 * @math.exp(0.5 * x0 * x0)
  x0 - u / (1.0 + 0.5 * x0 * u)
}

///|
/// Regularized incomplete beta function `I_x(a, b)` via Modified Lentz continued fraction.
pub fn betainc_reg(x : Double, a : Double, b : Double) -> Double {
  if x <= 0.0 {
    return 0.0
  }
  if x >= 1.0 {
    return 1.0
  }
  let bt = @math.exp(
    ln_gamma(a + b) -
    ln_gamma(a) -
    ln_gamma(b) +
    a * @math.ln(x) +
    b * @math.ln(1.0 - x),
  )
  if x < (a + 1.0) / (a + b + 2.0) {
    bt * betacf(a, b, x) / a
  } else {
    1.0 - bt * betacf(b, a, 1.0 - x) / b
  }
}

///|
fn betacf(a : Double, b : Double, x : Double) -> Double {
  let max_iter = 300
  let eps = 3.0e-15
  let fpmin = 1.0e-30
  let qab = a + b
  let qap = a + 1.0
  let qam = a - 1.0
  let mut c = 1.0
  let mut d = 1.0 - qab * x / qap
  if d.abs() < fpmin {
    d = fpmin
  }
  d = 1.0 / d
  let mut h = d
  for m in 1..<=max_iter {
    let mf = m.to_double()
    let m2 = 2.0 * mf
    let aa1 = mf * (b - mf) * x / ((qam + m2) * (a + m2))
    d = 1.0 + aa1 * d
    if d.abs() < fpmin {
      d = fpmin
    }
    c = 1.0 + aa1 / c
    if c.abs() < fpmin {
      c = fpmin
    }
    d = 1.0 / d
    h *= d * c

    let aa2 = -(a + mf) * (qab + mf) * x / ((a + m2) * (qap + m2))
    d = 1.0 + aa2 * d
    if d.abs() < fpmin {
      d = fpmin
    }
    c = 1.0 + aa2 / c
    if c.abs() < fpmin {
      c = fpmin
    }
    d = 1.0 / d
    let del = d * c
    h *= del
    if (del - 1.0).abs() < eps {
      break
    }
  }
  h
}
