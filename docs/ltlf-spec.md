# FO-LTLf+P Specification Reference

LIWENEVAL verifies finite agent execution traces using First-Order Linear Temporal Logic on Finite Traces with Past operators (**FO-LTLf+P**).

## Structure

- Policy packs: `pack <name> { let ...; @severity("critical") rule <name> { <formula> } }`
- Standalone rules: `@severity("error") rule <name> { <formula> }`
- Inline single formula shorthand: `always (call("edit_file", path: $p) -> before (result("read_file", @call.path == $p, status == "Ok")))`

## Operators (lowest to highest precedence)

1. `<->` (iff)
2. `->` (binding implication, right-associative)
3. `||` (disjunction)
4. `&&` (conjunction)
5. `until`, `weak_until`, `release`, `since`, `triggers`
6. Prefix unary: `!`/`not`, `always`, `never`, `eventually`, `next` (`X!`), `weak_next` (`X`), `prev` (`Y`), `weak_prev` (`Y?`), `once` (`O`), `before` (`O<`), `historically` (`H`)
7. Bounded operators: `eventually_within(k, φ)`, `always_within(k, φ)`, `once_within(k, φ)`, `before_within(k, φ)`, `historically_within(k, φ)`
8. Built-ins & atoms: `call(...)`, `result(...)`, `turn(...)`, `notify(...)`, `finish(...)`, `any_event`, `budget(steps <= ..., total_tokens <= ..., tool_errors <= ..., chaos_faults <= ...)`, `repeat_same_call(k, same_args: true|false)`, `repeat_tool("name", k)`

## Field Constraints

- Binding: `path: $p`, `id: $cid`
- Comparison: `==`, `!=`, `<`, `<=`, `>`, `>=`
- Regex (linear-time Thompson NFA, ReDoS-proof): `~= "(?i)pattern"` or `matches "..."`
- Glob: `glob "src/**/*.mbt"`
- Substring: `contains "text"`
- Set membership: `status in ["Ok", "Timeout"]`
- Cross-step call link (only inside `result(...)`): `@call.path == $p`

## Diagnostic Codes

| Code | Severity | Meaning |
| --- | --- | --- |
| `E101` | Error | Lexical error / unterminated string / unexpected char |
| `E102` | Error | Syntax error (expected delimiter, operator, or operand) |
| `E103` | Error | Unknown token or keyword (with Levenshtein suggestion) |
| `E104` | Error | Invalid numeric bound |
| `E105` | Error | Duplicate `rule` or `let` macro name |
| `E106` | Error | Cyclic `let` macro reference |
| `E201` | Error | Unbound variable in negative context |
| `E202` | Error | Unguarded comparison on unbound variable |
| `E204` | Error | Invalid regex or NFA state limit (`4096`) exceeded |
| `E205` | Error | `@call.` prefix used outside `result(...)` |
| `E206` | Error | Unknown `budget(...)` resource key |
| `W301` | Warning | Non-strict `once(...)` inside `call(...) -> once(...)` |
| `W302` | Warning | Vacuous/trivial implication (`false -> φ` / `true -> φ`) |
| `W303` | Warning | Bound variable never referenced |
| `W304` | Warning | High treewidth (`>= 4` variables in one rule) |
| `W305` | Warning | `repeat_same_call(<= 1)` triggers on every call |
| `R401` | Runtime | `FuelExhausted` |
| `R402` | Runtime | `DomainLimitExceeded` |
