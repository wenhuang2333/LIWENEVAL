///|
/// Supported output formats for `report` renderers.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum ReportFormat {
  Ansi
  Markdown
  JsonFormat
  JUnit
  Sarif
  Html
}

///|
pub extend ReportFormat with Eq::{equal}

///|
/// Escape XML/HTML special characters safely.
pub fn escape_xml(s : String) -> String {
  s
  .replace_all(old="&", new="&amp;")
  .replace_all(old="<", new="&lt;")
  .replace_all(old=">", new="&gt;")
  .replace_all(old="\"", new="&quot;")
}

///|
/// Render a single proof tree recursively into indented plain/ANSI lines.
pub fn render_proof_tree(node : @ltlf.ProofNode, indent~ : Int32 = 0) -> String {
  let buf = StringBuilder()
  write_proof_node(node, indent, buf)
  buf.to_string()
}

///|
fn write_proof_node(
  node : @ltlf.ProofNode,
  indent : Int32,
  buf : StringBuilder,
) -> Unit {
  for _ in 0..<indent {
    buf.write_string("  ")
  }
  let icon = if node.result { "[PASS]" } else { "[FAIL]" }
  buf.write_string("\{icon} \{node.op} (step=\{node.step}): \{node.summary}\n")
  for child in node.children {
    write_proof_node(child, indent + 1, buf)
  }
}

///|
/// Render a batch of FO-LTLf+P verdicts in the requested output format.
pub fn render_verdicts(
  trace : @trace.Trace,
  verdicts : Array[@ltlf.EvalVerdict],
  format : ReportFormat,
) -> String {
  match format {
    JsonFormat => {
      let doc : Json = {
        "schema_version": 1,
        "trace_id": trace.trace_id,
        "task_id": trace.task_id,
        "verdicts": verdicts,
      }
      doc.stringify(indent=2)
    }
    Ansi => {
      let buf = StringBuilder()
      buf.write_string(
        "LIWENEVAL Verify Report | trace=\{trace.trace_id} task=\{trace.task_id} steps=\{trace.summary.total_steps}\n",
      )
      for v in verdicts {
        let status = if v.passed { "PASS" } else { "FAIL" }
        buf.write_string(
          "  [\{status}] rule=\{v.rule_name} fuel=\{v.fuel_used}\n",
        )
        if !v.passed {
          buf.write_string(render_proof_tree(v.proof, indent=2))
        }
      }
      buf.to_string()
    }
    Markdown => {
      let buf = StringBuilder()
      buf.write_string(
        "## LIWENEVAL Verification Summary (`\{trace.task_id}`)\n\n",
      )
      buf.write_string("| Rule | Status | Witness Steps | Fuel |\n")
      buf.write_string("| --- | --- | --- | --- |\n")
      for v in verdicts {
        let st = if v.passed { "PASS" } else { "FAIL" }
        buf.write_string(
          "| `\{v.rule_name}` | **\{st}** | `\{@debug.to_string(v.witness_steps)}` | \{v.fuel_used} |\n",
        )
      }
      buf.to_string()
    }
    JUnit => {
      let mut failures = 0
      for v in verdicts {
        if !v.passed {
          failures += 1
        }
      }
      let buf = StringBuilder()
      buf.write_string("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n")
      buf.write_string(
        "<testsuite name=\"liweneval\" tests=\"\{verdicts.length()}\" failures=\"\{failures}\">\n",
      )
      for v in verdicts {
        buf.write_string(
          "  <testcase classname=\"\{escape_xml(trace.task_id)}\" name=\"\{escape_xml(v.rule_name)}\">",
        )
        if !v.passed {
          buf.write_string(
            "<failure message=\"\{escape_xml(v.proof.summary)}\">\{escape_xml(render_proof_tree(v.proof))}</failure>",
          )
        }
        buf.write_string("</testcase>\n")
      }
      buf.write_string("</testsuite>\n")
      buf.to_string()
    }
    Sarif => {
      let results : Array[Json] = []
      for v in verdicts {
        if !v.passed {
          let entry : Json = {
            "ruleId": v.rule_name,
            "level": "error",
            "message": { "text": v.proof.summary },
          }
          results.push(entry)
        }
      }
      let sarif_doc : Json = {
        "version": "2.1.0",
        "$schema": "https://json.schemastore.org/sarif-2.1.0.json",
        "runs": [
          {
            "tool": { "driver": { "name": "liweneval", "version": "0.1.0" } },
            "results": results,
          },
        ],
      }
      sarif_doc.stringify(indent=2)
    }
    Html => {
      let data_doc : Json = {
        "schema_version": 1,
        "trace_id": trace.trace_id,
        "task_id": trace.task_id,
        "verdicts": verdicts,
      }
      let payload = data_doc
        .stringify()
        .replace_all(old="<", new="\\u003c")
        .replace_all(old=">", new="\\u003e")
      let mut rows = ""
      for v in verdicts {
        let cls = if v.passed { "pass" } else { "fail" }
        let label = if v.passed { "PASS" } else { "FAIL" }
        rows = rows +
          "<tr class=\"\{cls}\"><td>\{escape_xml(v.rule_name)}</td><td>\{label}</td><td>\{escape_xml(v.proof.summary)}</td></tr>"
      }
      "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>LIWENEVAL Report</title><style>body{font-family:system-ui,sans-serif;margin:2rem}table{border-collapse:collapse;width:100%}td,th{border:1px solid #ddd;padding:8px}.pass{background:#eafaf1}.fail{background:#fdedec}</style></head><body><h1>LIWENEVAL Offline Report: \{escape_xml(trace.task_id)}</h1><table><thead><tr><th>Rule</th><th>Status</th><th>Summary</th></tr></thead><tbody>\{rows}</tbody></table><script id=\"liweneval-data\" type=\"application/json\">\{payload}</script></body></html>"
    }
  }
}

///|
/// Render a structured Patience `TraceDiff` report in ANSI, Markdown, JSON, or offline HTML.
pub fn render_diff_report(
  diff : @trace.TraceDiff,
  format : ReportFormat,
) -> String {
  match format {
    JsonFormat | Sarif | JUnit => Json(diff).stringify(indent=2) + "\n"
    Ansi => {
      let buf = StringBuilder()
      buf.write_string(
        "LIWENEVAL Patience Trace Diff: \{diff.baseline_trace_id} -> \{diff.candidate_trace_id}\n",
      )
      buf.write_string(
        "  delta_steps=\{diff.delta_steps} delta_tokens=\{diff.delta_tokens} delta_errors=\{diff.delta_errors} first_div=\{@debug.to_string(diff.first_divergence_seq)}\n",
      )
      for entry in diff.entries {
        match entry {
          EqualStep(old_seq~, new_seq~, label~, deltas~) =>
            if deltas.is_empty() {
              buf.write_string("  = [\{old_seq}->\{new_seq}] \{label}\n")
            } else {
              buf.write_string(
                "  ~ [\{old_seq}->\{new_seq}] \{label} (\{deltas.length()} deltas)\n",
              )
            }
          DeletedStep(old_seq~, label~) =>
            buf.write_string("  - [\{old_seq}] \{label}\n")
          InsertedStep(new_seq~, label~) =>
            buf.write_string("  + [\{new_seq}] \{label}\n")
        }
      }
      buf.to_string()
    }
    Markdown => {
      let buf = StringBuilder()
      buf.write_string(
        "## Trace Diff: `\{diff.baseline_trace_id}` -> `\{diff.candidate_trace_id}`\n\n",
      )
      buf.write_string(
        "- Δ steps: `\{diff.delta_steps}` | Δ tokens: `\{diff.delta_tokens}` | Δ errors: `\{diff.delta_errors}` | first divergence: `\{@debug.to_string(diff.first_divergence_seq)}`\n\n",
      )
      buf.write_string("```diff\n")
      for entry in diff.entries {
        match entry {
          EqualStep(old_seq~, new_seq~, label~, deltas~) =>
            if deltas.is_empty() {
              buf.write_string("  [\{old_seq}->\{new_seq}] \{label}\n")
            } else {
              buf.write_string(
                "! [\{old_seq}->\{new_seq}] \{label} (\{deltas.length()} json deltas)\n",
              )
            }
          DeletedStep(old_seq~, label~) =>
            buf.write_string("- [\{old_seq}] \{label}\n")
          InsertedStep(new_seq~, label~) =>
            buf.write_string("+ [\{new_seq}] \{label}\n")
        }
      }
      buf.write_string("```\n")
      buf.to_string()
    }
    Html => {
      let payload = Json(diff)
        .stringify()
        .replace_all(old="<", new="\\u003c")
        .replace_all(old=">", new="\\u003e")
      let rows = StringBuilder()
      for entry in diff.entries {
        match entry {
          EqualStep(old_seq~, new_seq~, label~, deltas~) => {
            let cls = if deltas.is_empty() { "eq" } else { "mod" }
            rows.write_string(
              "<tr class=\"\{cls}\"><td>\{old_seq} -> \{new_seq}</td><td>\{escape_xml(label)}</td><td>\{deltas.length()} deltas</td></tr>",
            )
          }
          DeletedStep(old_seq~, label~) =>
            rows.write_string(
              "<tr class=\"del\"><td>-\{old_seq}</td><td>\{escape_xml(label)}</td><td>deleted</td></tr>",
            )
          InsertedStep(new_seq~, label~) =>
            rows.write_string(
              "<tr class=\"ins\"><td>+\{new_seq}</td><td>\{escape_xml(label)}</td><td>inserted</td></tr>",
            )
        }
      }
      "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>LIWENEVAL Trace Diff</title><style>body{font-family:system-ui,sans-serif;margin:2rem}table{border-collapse:collapse;width:100%}td,th{border:1px solid #ddd;padding:6px 10px}.eq{background:#fff}.mod{background:#fff8e1}.del{background:#fdedec}.ins{background:#eafaf1}</style></head><body><h1>Trace Diff: \{escape_xml(diff.baseline_trace_id)} &rarr; \{escape_xml(diff.candidate_trace_id)}</h1><table><thead><tr><th>Seq</th><th>Event</th><th>Change</th></tr></thead><tbody>\{rows.to_string()}</tbody></table><script id=\"liweneval-diff\" type=\"application/json\">\{payload}</script></body></html>"
    }
  }
}

///|
/// Render an A/B statistical regression gate comparison report with ASCII/SVG CI bar.
pub fn render_compare_report(
  decision : @stats.GateDecision,
  ci : @stats.ConfidenceInterval,
  p_value : Double,
  mde_80 : Double,
  format : ReportFormat,
  sample_count~ : Int32 = 0,
  icc~ : Double? = None,
  deff~ : Double? = None,
) -> String {
  let dec_str = @debug.to_string(decision)
  let data : Json = {
    "decision": decision,
    "ci": ci,
    "p_value": p_value,
    "mde_80": mde_80,
    "sample_count": sample_count,
    "icc": icc,
    "deff": deff,
  }
  match format {
    JsonFormat | Sarif | JUnit => data.stringify(indent=2) + "\n"
    Ansi => {
      let buf = StringBuilder()
      buf.write_string("LIWENEVAL Statistical Regression Gate: \{dec_str}\n")
      buf.write_string(
        "  estimate=\{ci.estimate}  95% CI=[\{ci.lower}, \{ci.upper}] (\{@debug.to_string(ci.method_used)})\n",
      )
      buf.write_string("  p_value=\{p_value}  MDE_80=\{mde_80}\n")
      if icc is Some(rho) && deff is Some(df) {
        buf.write_string("  ICC=\{rho}  DEFF=\{df}\n")
      }
      buf.to_string()
    }
    Markdown => {
      let buf = StringBuilder()
      buf.write_string("## LIWENEVAL Regression Gate: `\{dec_str}`\n\n")
      buf.write_string(
        "| Metric | Estimate | 95% CI | Method | p-value | MDE (80%) |\n",
      )
      buf.write_string("| --- | ---: | --- | --- | ---: | ---: |\n")
      buf.write_string(
        "| Δ task mean | `\{ci.estimate}` | `[\{ci.lower}, \{ci.upper}]` | `\{@debug.to_string(ci.method_used)}` | `\{p_value}` | `\{mde_80}` |\n",
      )
      if icc is Some(rho) && deff is Some(df) {
        buf.write_string(
          "\n> Cluster effect: ICC = `\{rho}`, DEFF = `\{df}`, M = `\{sample_count}` tasks.\n",
        )
      }
      buf.to_string()
    }
    Html => {
      let payload = data
        .stringify()
        .replace_all(old="<", new="\\u003c")
        .replace_all(old=">", new="\\u003e")
      let clamp = fn(x : Double) -> Double {
        if x < -1.0 {
          -1.0
        } else if x > 1.0 {
          1.0
        } else {
          x
        }
      }
      let to_px = fn(x : Double) -> Int32 {
        (160.0 + clamp(x) * 140.0).to_int()
      }
      let x1 = to_px(ci.lower)
      let x2 = to_px(ci.upper)
      let xm = to_px(ci.estimate)
      let width = if x2 - x1 > 2 { x2 - x1 } else { 2 }
      "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>LIWENEVAL Gate Report</title><style>body{font-family:system-ui,sans-serif;margin:2rem}.card{border:1px solid #ddd;border-radius:8px;padding:1rem;max-width:680px}</style></head><body><div class=\"card\"><h1>Regression Gate: \{escape_xml(dec_str)}</h1><p>Estimate: <strong>\{ci.estimate}</strong> | 95% CI: [\{ci.lower}, \{ci.upper}] (\{escape_xml(@debug.to_string(ci.method_used))})</p><p>Permutation p-value: \{p_value} | MDE (80%): \{mde_80}</p><svg width=\"320\" height=\"60\" viewBox=\"0 0 320 60\"><line x1=\"20\" y1=\"30\" x2=\"300\" y2=\"30\" stroke=\"#cbd5e1\" stroke-width=\"2\"/><line x1=\"160\" y1=\"10\" x2=\"160\" y2=\"50\" stroke=\"#64748b\" stroke-dasharray=\"3,3\"/><rect x=\"\{x1}\" y=\"22\" width=\"\{width}\" height=\"16\" rx=\"4\" fill=\"#0ea5e9\" opacity=\"0.55\"/><circle cx=\"\{xm}\" cy=\"30\" r=\"5\" fill=\"#0369a1\"/></svg></div><script id=\"liweneval-gate\" type=\"application/json\">\{payload}</script></body></html>"
    }
  }
}
