# LIWENEVAL CLI End-to-End Tests (`mooncram`)

## Version check

```mooncram zhanshishan/liweneval
$ moonx zhanshishan/liweneval/cmd/liweneval --version
liweneval 0.1.0
```

## Valid inline FO-LTLf+P rule check

```mooncram zhanshishan/liweneval
$ moonx zhanshishan/liweneval/cmd/liweneval check-spec --inline "rule r { always (call(\"read_file\")) }"
OK pack=default rules=1
```

## Polarity violation (`E201`) exits with code 3

```mooncram zhanshishan/liweneval
$ moonx zhanshishan/liweneval/cmd/liweneval check-spec --inline "rule bad { never (call(\"rm\", path: $p)) }"
{
  "ok": false,
  "diagnostics": [
    {
*E201* (glob)
      "severity": "Error",
      "message": "variable `$p` is not bound before negative use",
      "span": {
        "start": 35,
        "end": 37,
        "line": 1,
        "col": 36
      },
      "hint": "replace with anonymous wildcard `$_` or bind in an enclosing antecedent"
    }
  ]
}
[3]
```

## Deterministic MCP chaos preset simulation

```mooncram zhanshishan/liweneval
$ moonx zhanshishan/liweneval/cmd/liweneval chaos --profile flaky-io
{
  "policy": "flaky-io",
  "ledger": [
    {
      "step": 1,
      "task_id": "demo",
      "tool_name": "read_file",
      "occurrence": 1,
*flaky_read_timeout* (glob)
      "hash_hex": "76ebae40be55bc8b",
      "u_value": 0.46453370171214814,
      "applied_fault": [
        "DelayMs",
        {
          "ms": "3000",
          "abort_as_timeout": true
        }
      ]
    }
  ]
}
```
