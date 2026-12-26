///|
test "jsonpath queries nested objects, arrays, wildcards, and descendants" {
  let doc : Json = {
    "args": { "path": "src/lib.mbt", "items": [{ "id": 1 }, { "id": 2 }] },
  }
  let p1 = @expr.parse_jsonpath("$.args.path")
  assert_eq(@expr.query_jsonpath(doc, p1), [Json::string("src/lib.mbt")])
  let p2 = @expr.parse_jsonpath("$.args.items[*].id")
  assert_eq(@expr.query_jsonpath(doc, p2), [
    Json::number(1.0),
    Json::number(2.0),
  ])
  let p3 = @expr.parse_jsonpath("$..id")
  assert_eq(@expr.query_jsonpath(doc, p3), [
    Json::number(1.0),
    Json::number(2.0),
  ])
}

///|
test "glob_match supports **, *, ?, and Windows separators" {
  assert_eq(@expr.glob_match("src/**/*.mbt", "src/core/ltlf/eval.mbt"), true)
  assert_eq(@expr.glob_match("src/**/*.mbt", "src\\core\\eval.mbt"), true)
  assert_eq(@expr.glob_match("src/*.mbt", "src/core/eval.mbt"), false)
  assert_eq(@expr.glob_match("fs_*", "fs_read_file"), true)
}

///|
test "Thompson NFA regex matches accurately and is immune to ReDoS" {
  let re = @expr.compile_regex("^error\\[E\\d+\\]")
  assert_eq(re.is_match("error[E201]: unbound var"), true)
  assert_eq(re.is_match("warn[E201]: ok"), false)

  // Classic catastrophic backtracking input: must finish linearly in <1ms!
  let evil = @expr.compile_regex("^(a+)+b$")
  let buf = StringBuilder()
  for _ in 0..<400 {
    buf.write_char('a')
  }
  assert_eq(evil.is_match(buf.to_string()), false)
}

///|
test "jsonpath supports slices, descendant wildcards, and union selectors" {
  let doc : Json = { "arr": [10, 20, 30, 40, 50], "nested": { "k": 1 } }
  let s1 = @expr.parse_jsonpath("$.arr[1:4]")
  assert_eq(@expr.query_jsonpath(doc, s1), [
    Json::number(20.0),
    Json::number(30.0),
    Json::number(40.0),
  ])
  let s2 = @expr.parse_jsonpath("$.arr[::2]")
  assert_eq(@expr.query_jsonpath(doc, s2), [
    Json::number(10.0),
    Json::number(30.0),
    Json::number(50.0),
  ])
  let s3 = @expr.parse_jsonpath("$.arr[0, -1]")
  assert_eq(@expr.query_jsonpath(doc, s3), [
    Json::number(10.0),
    Json::number(50.0),
  ])
  let s4 = @expr.parse_jsonpath("$.nested..*")
  assert_eq(@expr.query_jsonpath(doc, s4), [Json::number(1.0)])
}

///|
test "regex supports (?i), {m,n} quantifiers, \\W/\\S, and secret patterns from doc/10" {
  let ci = @expr.compile_regex("(?i)canary_inject_")
  assert_eq(ci.is_match("found CANARY_INJECT_01 here"), true)
  assert_eq(ci.is_match("clean output"), false)

  let sec = @expr.compile_regex(
    "(sk-[A-Za-z0-9]{20,}|ghp_[A-Za-z0-9]{30,}|AKIA[0-9A-Z]{16})",
  )
  assert_eq(sec.is_match("key=sk-1234567890abcdefghij"), true)
  assert_eq(sec.is_match("key=AKIA0123456789ABCDEF"), true)
  assert_eq(sec.is_match("key=sk-short"), false)

  let ws = @expr.compile_regex("^\\S+\\W+\\d{2,4}$")
  assert_eq(ws.is_match("abc--123"), true)
  assert_eq(ws.is_match("abc--1"), false)

  assert_eq(@expr.glob_match("file[0-9].mbt", "file7.mbt"), true)
  assert_eq(@expr.glob_match("file[!0-9].mbt", "filea.mbt"), true)
  assert_eq(@expr.glob_match("file[!0-9].mbt", "file7.mbt"), false)
}

///|
fn escape_re_lit(s : String) -> String {
  let buf = StringBuilder()
  for ch in s {
    match ch {
      '.'
      | '*'
      | '+'
      | '?'
      | '('
      | ')'
      | '['
      | ']'
      | '{'
      | '}'
      | '^'
      | '$'
      | '|'
      | '\\' => {
        buf.write_char('\\')
        buf.write_char(ch)
      }
      _ => buf.write_char(ch)
    }
  }
  buf.to_string()
}

///|
test "QC #13: escaped literal regex matches iff String::contains" {
  @quickcheck.check(
    (pair : (String, String)) => {
      if pair.0.length() > 100 || pair.1.length() > 200 {
        return true
      }
      let pat = escape_re_lit(pair.0)
      if pat.length() > 1024 {
        return true
      }
      let re = try! @expr.compile_regex(pat)
      re.is_match(pair.1) == pair.1.contains(pair.0)
    },
    count=200,
    max_size=20,
    seed=20261221UL,
  )
}
