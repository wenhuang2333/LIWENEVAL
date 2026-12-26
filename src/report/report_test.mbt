///|
test "report renders ANSI, Markdown, JUnit, SARIF, and safely escaped HTML" {
  let tr : @trace.Trace = {
    schema_version: 1,
    trace_id: "tr_r1",
    task_id: "task_</script>_xss",
    trial_index: 0,
    model: "mock",
    agent_version: "0.1.0",
    metadata: Map([]),
    events: [],
    summary: @trace.compute_summary([]),
  }
  let pack = @ltlf.compile_spec("rule ok_rule { true }")
  let idx = @trace.TraceIndex::build(tr)
  let verdicts = @ltlf.evaluate_pack(pack, idx)
  assert_eq(
    @report.render_verdicts(tr, verdicts, Ansi).contains("[PASS]"),
    true,
  )
  assert_eq(
    @report.render_verdicts(tr, verdicts, Markdown).contains("| `ok_rule` |"),
    true,
  )
  assert_eq(
    @report.render_verdicts(tr, verdicts, JUnit).contains("<testsuite"),
    true,
  )
  assert_eq(
    @report.render_verdicts(tr, verdicts, Sarif).contains("\"2.1.0\""),
    true,
  )
  let html = @report.render_verdicts(tr, verdicts, Html)
  assert_eq(html.contains("</script>_xss"), false)
}

///|
test "render_diff_report and render_compare_report produce ANSI, Markdown, JSON, and escaped HTML" {
  let tr1 : @trace.Trace = {
    schema_version: 1,
    trace_id: "base_</script>",
    task_id: "t1",
    trial_index: 0,
    model: "m1",
    agent_version: "0.1",
    metadata: Map([]),
    events: [],
    summary: @trace.compute_summary([]),
  }
  let diff = @trace.diff_traces(tr1, tr1)
  assert_eq(
    @report.render_diff_report(diff, Ansi).contains("Patience Trace Diff"),
    true,
  )
  assert_eq(
    @report.render_diff_report(diff, Markdown).contains("```diff"),
    true,
  )
  let diff_html = @report.render_diff_report(diff, Html)
  assert_eq(diff_html.contains("base_</script>"), false)

  let ci : @stats.ConfidenceInterval = {
    estimate: 0.12,
    lower: -0.02,
    upper: 0.25,
    method_used: ClusterBCa,
  }
  let cmp_md = @report.render_compare_report(
    WarnInconclusive,
    ci,
    0.18,
    0.15,
    Markdown,
    sample_count=60,
    icc=Some(0.55),
    deff=Some(3.2),
  )
  assert_eq(cmp_md.contains("ICC = `0.55`"), true)
  assert_eq(
    @report.render_compare_report(WarnInconclusive, ci, 0.18, 0.15, Html).contains(
      "<svg",
    ),
    true,
  )
}
