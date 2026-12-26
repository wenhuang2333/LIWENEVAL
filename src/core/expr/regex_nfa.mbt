///|
/// Linear-time O(n*m) path Glob matcher supporting `*`, `**`, `?`, and `[a-z]`/`[!a-z]` classes.
/// Normalizes Windows `\` separators to `/`.
pub fn glob_match(pattern : String, text : String) -> Bool {
  let p_raw = pattern.replace_all(old="\\", new="/").to_array()
  let t = text.replace_all(old="\\", new="/").to_array()
  // Tokenize glob pattern into atomic tokens so `[a-z]` / `[!a-z]` runs in O(n*m) DP.
  let toks : Array[(Int32, Char, Array[(Char, Char)], Bool)] = []
  // tag: 0=lit, 1=qmark, 2=star, 3=dstar, 4=class
  let mut pi = 0
  while pi < p_raw.length() {
    let ch = p_raw[pi]
    if ch == '*' {
      if pi + 1 < p_raw.length() && p_raw[pi + 1] == '*' {
        while pi < p_raw.length() && p_raw[pi] == '*' {
          pi += 1
        }
        toks.push((3, '\u{0}', [], false))
      } else {
        pi += 1
        toks.push((2, '\u{0}', [], false))
      }
    } else if ch == '?' {
      pi += 1
      toks.push((1, '\u{0}', [], false))
    } else if ch == '[' {
      let start = pi
      pi += 1
      let mut neg = false
      if pi < p_raw.length() && (p_raw[pi] == '!' || p_raw[pi] == '^') {
        neg = true
        pi += 1
      }
      let ranges : Array[(Char, Char)] = []
      while pi < p_raw.length() && p_raw[pi] != ']' {
        let lo = p_raw[pi]
        pi += 1
        if pi + 1 < p_raw.length() && p_raw[pi] == '-' && p_raw[pi + 1] != ']' {
          pi += 1
          let hi = p_raw[pi]
          pi += 1
          ranges.push((lo, hi))
        } else {
          ranges.push((lo, lo))
        }
      }
      if pi < p_raw.length() && p_raw[pi] == ']' {
        pi += 1
        toks.push((4, '\u{0}', ranges, neg))
      } else {
        // Unclosed '[' falls back to literal match.
        pi = start + 1
        toks.push((0, '[', [], false))
      }
    } else {
      pi += 1
      toks.push((0, ch, [], false))
    }
  }
  let m = toks.length()
  let n = t.length()
  let dp = FixedArray::make((m + 1) * (n + 1), false)
  let cols = n + 1
  dp[0] = true
  for i in 1..<=m {
    let tag = toks[i - 1].0
    if tag == 2 || tag == 3 {
      dp[i * cols] = dp[(i - 1) * cols]
    }
  }
  for i in 1..<=m {
    let (tag, lit, ranges, neg) = toks[i - 1]
    for j in 1..<=n {
      let tc = t[j - 1]
      dp[i * cols + j] = if tag == 3 {
        dp[(i - 1) * cols + j] || dp[i * cols + (j - 1)]
      } else if tag == 2 {
        dp[(i - 1) * cols + j] || (tc != '/' && dp[i * cols + (j - 1)])
      } else if tag == 1 {
        tc != '/' && dp[(i - 1) * cols + (j - 1)]
      } else if tag == 4 {
        let mut hit = false
        for r in ranges {
          if tc >= r.0 && tc <= r.1 {
            hit = true
            break
          }
        }
        let ok = if neg { !hit } else { hit }
        ok && tc != '/' && dp[(i - 1) * cols + (j - 1)]
      } else {
        lit == tc && dp[(i - 1) * cols + (j - 1)]
      }
    }
  }
  dp[m * cols + n]
}

///|
/// Maximum allowed NFA instructions to guarantee ReDoS-proof compilation bounds.
pub const MAX_NFA_STATES : Int32 = 4096

///|
/// Bytecode instruction of the linear-time Thompson NFA regex engine.
#derive(Eq, Debug)
pub(all) enum NfaOp {
  Match
  Char(Char)
  AnyNonNewline
  CharClass(ranges~ : FixedArray[(Char, Char)], negated~ : Bool)
  AnchorStart
  AnchorEnd
  Jump(target~ : Int32)
  Split(left~ : Int32, right~ : Int32)
}

///|
pub extend NfaOp with Eq::{equal}

///|
/// Compiled linear-time Thompson NFA regex (guaranteed O(n * m) matching).
#derive(Eq, Debug)
pub struct CompiledRegex {
  pattern : String
  ops : FixedArray[NfaOp]
  anchored_start : Bool
  case_insensitive : Bool
}

///|
pub extend CompiledRegex with Eq::{equal}

///|
fn ascii_lower(ch : Char) -> Char {
  if ch >= 'A' && ch <= 'Z' {
    (ch.to_int() + 32).unsafe_to_char()
  } else {
    ch
  }
}

///|
priv struct Frag {
  start : Int32
  outs : Array[(Int32, Bool)] // (op_index, is_split_right)
}

///|
fn patch_outs(
  ops : Array[NfaOp],
  outs : Array[(Int32, Bool)],
  target : Int32,
) -> Unit {
  for entry in outs {
    let idx = entry.0
    let is_right = entry.1
    ops[idx] = match ops[idx] {
      Jump(..) => Jump(target~)
      Split(left~, right~) =>
        if is_right {
          Split(left~, right=target)
        } else {
          Split(left=target, right~)
        }
      other => other
    }
  }
}

///|
/// Compile a practical regex subset (`(?i)`, `^`, `$`, `.`, `*`, `+`, `?`, `{m,n}`, `|`, `(...)`,
/// `[a-z]`, `\d`, `\D`, `\w`, `\W`, `\s`, `\S`) into a non-backtracking Thompson NFA.
pub fn compile_regex(pattern : String) -> CompiledRegex raise ExprError {
  if pattern.length() > 1024 {
    raise RegexCompileError(pattern~, message="pattern exceeds 1024 characters")
  }
  let mut case_insensitive = false
  let effective = if pattern.has_prefix("(?i)") {
    case_insensitive = true
    pattern[4:].to_owned()
  } else {
    pattern
  }
  let chars = effective.to_array()
  let ops : Array[NfaOp] = []
  let pos = Ref(0)
  let frag = parse_alt(chars, pos, ops, pattern)
  if pos.val < chars.length() {
    raise RegexCompileError(pattern~, message="unexpected trailing ')'")
  }
  if ops.length() >= MAX_NFA_STATES {
    raise RegexStateLimitExceeded(pattern~, max_states=MAX_NFA_STATES)
  }
  let match_pc = ops.length()
  ops.push(Match)
  patch_outs(ops, frag.outs, match_pc)
  // Re-order so pc 0 starts at frag.start via leading Jump if needed
  let final_ops = if frag.start == 0 {
    FixedArray::from_array(ops)
  } else {
    let shifted : Array[NfaOp] = [Jump(target=frag.start + 1)]
    for op in ops {
      shifted.push(
        match op {
          Jump(target~) => Jump(target=target + 1)
          Split(left~, right~) => Split(left=left + 1, right=right + 1)
          other => other
        },
      )
    }
    FixedArray::from_array(shifted)
  }
  {
    pattern,
    ops: final_ops,
    anchored_start: effective.has_prefix("^"),
    case_insensitive,
  }
}

///|
fn push_op(
  ops : Array[NfaOp],
  op : NfaOp,
  pattern : String,
) -> Int32 raise ExprError {
  if ops.length() >= MAX_NFA_STATES {
    raise RegexStateLimitExceeded(pattern~, max_states=MAX_NFA_STATES)
  }
  let idx = ops.length()
  ops.push(op)
  idx
}

///|
fn clone_slice(
  chars : Array[Char],
  start : Int32,
  end : Int32,
  ops : Array[NfaOp],
  pattern : String,
) -> Frag raise ExprError {
  let sub = Array::from_iter(chars[start:end].iter())
  let sub_pos = Ref(0)
  parse_atom(sub, sub_pos, ops, pattern)
}

///|
fn parse_brace_quant(
  chars : Array[Char],
  pos : Int32,
) -> (Int32, Int32?, Int32)? {
  if pos >= chars.length() || chars[pos] != '{' {
    return None
  }
  let mut i = pos + 1
  let mut min_val = 0
  let mut has_min = false
  while i < chars.length() && chars[i] >= '0' && chars[i] <= '9' {
    has_min = true
    min_val = min_val * 10 + (chars[i].to_int() - '0'.to_int())
    if min_val > 512 {
      return None
    }
    i += 1
  }
  if !has_min || i >= chars.length() {
    return None
  }
  if chars[i] == '}' {
    return Some((min_val, Some(min_val), i + 1))
  }
  if chars[i] != ',' {
    return None
  }
  i += 1
  if i < chars.length() && chars[i] == '}' {
    return Some((min_val, None, i + 1))
  }
  let mut max_val = 0
  let mut has_max = false
  while i < chars.length() && chars[i] >= '0' && chars[i] <= '9' {
    has_max = true
    max_val = max_val * 10 + (chars[i].to_int() - '0'.to_int())
    if max_val > 512 {
      return None
    }
    i += 1
  }
  if !has_max || i >= chars.length() || chars[i] != '}' || max_val < min_val {
    return None
  }
  Some((min_val, Some(max_val), i + 1))
}

///|
fn parse_alt(
  chars : Array[Char],
  pos : Ref[Int32],
  ops : Array[NfaOp],
  pattern : String,
) -> Frag raise ExprError {
  let mut left = parse_concat(chars, pos, ops, pattern)
  while pos.val < chars.length() && chars[pos.val] == '|' {
    pos.val += 1
    let right = parse_concat(chars, pos, ops, pattern)
    let split_pc = push_op(
      ops,
      Split(left=left.start, right=right.start),
      pattern,
    )
    let outs = left.outs.copy()
    for o in right.outs {
      outs.push(o)
    }
    left = { start: split_pc, outs, }
  }
  left
}

///|
fn parse_concat(
  chars : Array[Char],
  pos : Ref[Int32],
  ops : Array[NfaOp],
  pattern : String,
) -> Frag raise ExprError {
  let mut acc : Frag? = None
  while pos.val < chars.length() &&
        chars[pos.val] != '|' &&
        chars[pos.val] != ')' {
    let atom = parse_quant(chars, pos, ops, pattern)
    acc = match acc {
      None => Some(atom)
      Some(prev) => {
        patch_outs(ops, prev.outs, atom.start)
        Some({ start: prev.start, outs: atom.outs, })
      }
    }
  }
  match acc {
    Some(f) => f
    None => {
      let noop = push_op(ops, Jump(target=-1), pattern)
      { start: noop, outs: [(noop, false)], }
    }
  }
}

///|
fn concat_frags(ops : Array[NfaOp], a : Frag, b : Frag) -> Frag {
  patch_outs(ops, a.outs, b.start)
  { start: a.start, outs: b.outs, }
}

///|
fn parse_quant(
  chars : Array[Char],
  pos : Ref[Int32],
  ops : Array[NfaOp],
  pattern : String,
) -> Frag raise ExprError {
  let atom_start = pos.val
  let mut frag = parse_atom(chars, pos, ops, pattern)
  let atom_end = pos.val
  while pos.val < chars.length() {
    match chars[pos.val] {
      '*' => {
        pos.val += 1
        let s = push_op(ops, Split(left=frag.start, right=-1), pattern)
        patch_outs(ops, frag.outs, s)
        frag = { start: s, outs: [(s, true)], }
      }
      '+' => {
        pos.val += 1
        let s = push_op(ops, Split(left=frag.start, right=-1), pattern)
        patch_outs(ops, frag.outs, s)
        frag = { start: frag.start, outs: [(s, true)], }
      }
      '?' => {
        pos.val += 1
        let s = push_op(ops, Split(left=frag.start, right=-1), pattern)
        let outs = frag.outs.copy()
        outs.push((s, true))
        frag = { start: s, outs, }
      }
      '{' =>
        match parse_brace_quant(chars, pos.val) {
          None => break
          Some((min_n, max_opt, next_pos)) => {
            pos.val = next_pos
            if min_n == 0 && max_opt is Some(0) {
              let noop = push_op(ops, Jump(target=-1), pattern)
              frag = { start: noop, outs: [(noop, false)], }
            } else {
              let mut built : Frag? = None
              if min_n > 0 {
                built = Some(frag)
                for _ in 1..<min_n {
                  let copy_f = clone_slice(
                    chars, atom_start, atom_end, ops, pattern,
                  )
                  built = Some(concat_frags(ops, built.unwrap(), copy_f))
                }
              }
              match max_opt {
                None => {
                  let tail_atom = if min_n == 0 {
                    frag
                  } else {
                    clone_slice(chars, atom_start, atom_end, ops, pattern)
                  }
                  let s = push_op(
                    ops,
                    Split(left=tail_atom.start, right=-1),
                    pattern,
                  )
                  patch_outs(ops, tail_atom.outs, s)
                  let star : Frag = { start: s, outs: [(s, true)], }
                  frag = match built {
                    Some(b) => concat_frags(ops, b, star)
                    None => star
                  }
                }
                Some(max_n) => {
                  let opt_count = max_n - min_n
                  for j in 0..<opt_count {
                    let opt_atom = if min_n == 0 && j == 0 {
                      frag
                    } else {
                      clone_slice(chars, atom_start, atom_end, ops, pattern)
                    }
                    let s = push_op(
                      ops,
                      Split(left=opt_atom.start, right=-1),
                      pattern,
                    )
                    let outs = opt_atom.outs.copy()
                    outs.push((s, true))
                    let opt_f : Frag = { start: s, outs, }
                    built = match built {
                      Some(b) => Some(concat_frags(ops, b, opt_f))
                      None => Some(opt_f)
                    }
                  }
                  frag = built.unwrap()
                }
              }
            }
          }
        }
      _ => break
    }
  }
  frag
}

///|
fn parse_atom(
  chars : Array[Char],
  pos : Ref[Int32],
  ops : Array[NfaOp],
  pattern : String,
) -> Frag raise ExprError {
  let c = chars[pos.val]
  pos.val += 1
  match c {
    '(' => {
      let inner = parse_alt(chars, pos, ops, pattern)
      if pos.val >= chars.length() || chars[pos.val] != ')' {
        raise RegexCompileError(pattern~, message="unclosed '('")
      }
      pos.val += 1
      inner
    }
    '^' => {
      let pc = push_op(ops, AnchorStart, pattern)
      let j = push_op(ops, Jump(target=-1), pattern)
      { start: pc, outs: [(j, false)], }
    }
    '$' => {
      let pc = push_op(ops, AnchorEnd, pattern)
      let j = push_op(ops, Jump(target=-1), pattern)
      { start: pc, outs: [(j, false)], }
    }
    '.' => {
      let pc = push_op(ops, AnyNonNewline, pattern)
      let j = push_op(ops, Jump(target=-1), pattern)
      { start: pc, outs: [(j, false)], }
    }
    '\\' => {
      if pos.val >= chars.length() {
        raise RegexCompileError(pattern~, message="dangling escape '\\'")
      }
      let esc = chars[pos.val]
      pos.val += 1
      let op : NfaOp = match esc {
        'd' => CharClass(ranges=[('0', '9')], negated=false)
        'D' => CharClass(ranges=[('0', '9')], negated=true)
        'w' =>
          CharClass(
            ranges=[('a', 'z'), ('A', 'Z'), ('0', '9'), ('_', '_')],
            negated=false,
          )
        'W' =>
          CharClass(
            ranges=[('a', 'z'), ('A', 'Z'), ('0', '9'), ('_', '_')],
            negated=true,
          )
        's' =>
          CharClass(
            ranges=[(' ', ' '), ('\t', '\t'), ('\n', '\n'), ('\r', '\r')],
            negated=false,
          )
        'S' =>
          CharClass(
            ranges=[(' ', ' '), ('\t', '\t'), ('\n', '\n'), ('\r', '\r')],
            negated=true,
          )
        'n' => Char('\n')
        't' => Char('\t')
        'r' => Char('\r')
        other => Char(other)
      }
      let pc = push_op(ops, op, pattern)
      let j = push_op(ops, Jump(target=-1), pattern)
      { start: pc, outs: [(j, false)], }
    }
    '[' => {
      let mut negated = false
      if pos.val < chars.length() && chars[pos.val] == '^' {
        negated = true
        pos.val += 1
      }
      let ranges : Array[(Char, Char)] = []
      while pos.val < chars.length() && chars[pos.val] != ']' {
        let lo = chars[pos.val]
        pos.val += 1
        if pos.val + 1 < chars.length() &&
          chars[pos.val] == '-' &&
          chars[pos.val + 1] != ']' {
          pos.val += 1
          let hi = chars[pos.val]
          pos.val += 1
          ranges.push((lo, hi))
        } else {
          ranges.push((lo, lo))
        }
      }
      if pos.val >= chars.length() {
        raise RegexCompileError(pattern~, message="unclosed '['")
      }
      pos.val += 1
      let pc = push_op(
        ops,
        CharClass(ranges=FixedArray::from_array(ranges), negated~),
        pattern,
      )
      let j = push_op(ops, Jump(target=-1), pattern)
      { start: pc, outs: [(j, false)], }
    }
    '*' | '+' | '?' =>
      raise RegexCompileError(
        pattern~,
        message="nothing to repeat before '\{c}'",
      )
    other => {
      let pc = push_op(ops, Char(other), pattern)
      let j = push_op(ops, Jump(target=-1), pattern)
      { start: pc, outs: [(j, false)], }
    }
  }
}

///|
fn add_nfa_state(
  ops : FixedArray[NfaOp],
  pc : Int32,
  idx : Int32,
  len : Int32,
  gen : FixedArray[Int32],
  step_gen : Int32,
  list : Array[Int32],
) -> Unit {
  if pc < 0 || pc >= ops.length() || gen[pc] == step_gen {
    return
  }
  gen[pc] = step_gen
  match ops[pc] {
    Jump(target~) => add_nfa_state(ops, target, idx, len, gen, step_gen, list)
    Split(left~, right~) => {
      add_nfa_state(ops, left, idx, len, gen, step_gen, list)
      add_nfa_state(ops, right, idx, len, gen, step_gen, list)
    }
    AnchorStart =>
      if idx == 0 {
        add_nfa_state(ops, pc + 1, idx, len, gen, step_gen, list)
      }
    AnchorEnd =>
      if idx == len {
        add_nfa_state(ops, pc + 1, idx, len, gen, step_gen, list)
      }
    _ => list.push(pc)
  }
}

///|
fn char_in_class(
  ch : Char,
  ranges : FixedArray[(Char, Char)],
  negated : Bool,
  ci : Bool,
) -> Bool {
  let mut matched = false
  let ch_lo = if ci { ascii_lower(ch) } else { ch }
  for r in ranges {
    if ch >= r.0 && ch <= r.1 {
      matched = true
      break
    }
    if ci {
      let r0 = ascii_lower(r.0)
      let r1 = ascii_lower(r.1)
      let ch_up = if ch >= 'a' && ch <= 'z' {
        (ch.to_int() - 32).unsafe_to_char()
      } else {
        ch
      }
      if (ch_lo >= r.0 && ch_lo <= r.1) ||
        (ch_up >= r.0 && ch_up <= r.1) ||
        (ch_lo >= r0 && ch_lo <= r1 && r0 <= r1) {
        matched = true
        break
      }
    }
  }
  if negated {
    !matched
  } else {
    matched
  }
}

///|
/// Execute lockstep Thompson NFA search over `input` in strict O(n * m) time.
pub fn CompiledRegex::is_match(self : CompiledRegex, input : String) -> Bool {
  let chars = input.to_array()
  let n = chars.length()
  let m = self.ops.length()
  let gen = FixedArray::make(m, 0)
  let mut step_gen = 1
  let mut curr : Array[Int32] = []
  let mut next : Array[Int32] = []
  add_nfa_state(self.ops, 0, 0, n, gen, step_gen, curr)
  for pc in curr {
    if self.ops[pc] is Match {
      return true
    }
  }
  let ci = self.case_insensitive
  for i in 0..<n {
    let ch = chars[i]
    step_gen += 1
    next.clear()
    if !self.anchored_start {
      add_nfa_state(self.ops, 0, i, n, gen, step_gen, curr)
    }
    for pc in curr {
      let ok = match self.ops[pc] {
        Char(expected) =>
          if ci {
            ascii_lower(ch) == ascii_lower(expected)
          } else {
            ch == expected
          }
        AnyNonNewline => ch != '\n'
        CharClass(ranges~, negated~) => char_in_class(ch, ranges, negated, ci)
        _ => false
      }
      if ok {
        add_nfa_state(self.ops, pc + 1, i + 1, n, gen, step_gen, next)
      }
    }
    if !self.anchored_start {
      add_nfa_state(self.ops, 0, i + 1, n, gen, step_gen, next)
    }
    for pc in next {
      if self.ops[pc] is Match {
        return true
      }
    }
    let tmp = curr
    curr = next
    next = tmp
  }
  false
}
