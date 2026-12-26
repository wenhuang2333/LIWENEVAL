///|
test "default in-memory platform read/write and tty" {
  assert_eq(@platform.now_ms(), 0L)
  assert_eq(@platform.is_tty(), false)
  assert_eq(@platform.write_text("policy.ltlf", "rule r { true }"), Ok(()))
  assert_eq(@platform.read_text("policy.ltlf"), Ok("rule r { true }"))
  assert_eq(
    @platform.read_text("missing.ltlf"),
    Err("file not found: missing.ltlf"),
  )
  assert_eq(@platform.get_env("LIWENEVAL_UNSET_VAR"), None)
}
