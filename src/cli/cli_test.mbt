///|
test "CLI pure parse_outcome handles --version, check-spec ok, and E201 failure" {
  let v = @cli.run_cli(["--version"], Map([]))
  assert_eq(v.exit_code, 0)
  inspect(v.stdout, content="liweneval 0.1.0\n")

  let ok = @cli.run_cli(
    ["check-spec", "--inline", "rule r { always (call(\"read_file\")) }"],
    Map([]),
  )
  assert_eq(ok.exit_code, 0)
  inspect(ok.stdout, content="OK pack=default rules=1\n")

  let bad = @cli.run_cli(
    ["check-spec", "--inline", "rule bad { never (call(\"rm\", path: $p)) }"],
    Map([]),
  )
  assert_eq(bad.exit_code, 3)
  assert_eq(bad.stderr.contains("E201"), true)
}

///|
test "CLI honors --seed, rejects unknown chaos profile, supports --json and new subcommands" {
  let cs1 = @cli.run_cli(["chaos", "--seed", "7"], Map([]))
  let cs2 = @cli.run_cli(["chaos", "--seed", "99"], Map([]))
  assert_eq(cs1.exit_code, 0)
  assert_eq(cs2.exit_code, 0)
  assert_eq(cs1.stdout != cs2.stdout, true)

  let bad_prof = @cli.run_cli(["chaos", "--profile", "bogus"], Map([]))
  assert_eq(bad_prof.exit_code, 3)

  let bad_seed = @cli.run_cli(
    ["compare", "--deltas", "[1,0,1]", "--seed", "abc"],
    Map([]),
  )
  assert_eq(bad_seed.exit_code, 3)

  let chk_json = @cli.run_cli(
    [
      "check-spec", "--json", "--dump-ir", "--inline", "rule r { always (call(\"read_file\")) }",
    ],
    Map([]),
  )
  assert_eq(chk_json.exit_code, 0)
  assert_eq(chk_json.stdout.contains("\"node_count\""), true)

  let cmp_md = @cli.run_cli(
    ["compare", "--deltas", "[1,1,1,1,1,0,1,1,1,1]", "--output", "md"],
    Map([]),
  )
  assert_eq(cmp_md.exit_code, 0)
  assert_eq(cmp_md.stdout.contains("Regression Gate"), true)
}
