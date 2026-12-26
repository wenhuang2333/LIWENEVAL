# LIWENEVAL

[English](README.md) | 简体中文

**基于纯 MoonBit 实现的确定性 AI Agent 轨迹验证引擎（`FO-LTLf+P`）、MCP 协议混沌状态机与聚类感知统计回归门禁。**

- **包名**：`mooncakes.io` 上的 `zhanshishan/liweneval` · **仓库**：[wenhuang2333/LIWENEVAL](https://github.com/wenhuang2333/LIWENEVAL)
- **主模块零外部依赖**：仅依赖 `moonbitlang/core`。
- **四后端一致**：`native`、`wasm`、`wasm-gc` 与 `js` 均通过 `moon check --target all --deny-warn` 与 `moon test --target all --deny-warn`（共 49 个测试，包含全部 18 条 QuickCheck 代数与不变量性质）。
- **零成本 `moon test` SDK**：可直接在 `*_test.mbt` 中编写确定性 Agent 轨迹、MCP 混沌注入与 RV-LTLf 流式护栏测试，API 调用成本为 \$0。
- **零安装 Wasm-GC 诊断工作台**：gzip 后 `117.9 KB` 的 Wasm-GC 构建（启用 `use-js-builtin-string`，预算上限 `120 KB`），支持自动回退到 ESM JS 引擎。

## 工作区结构

- `src/core/trace` — 规范化轨迹 IR（Canonical Trace IR）、O(1) `TraceIndex`、`ValueInterner`、RFC 8785 JCS、`fnv1a_64`、`siphash_2_4`、密钥与 UUID 脱敏、Patience 轨迹差分（`moonbitlang/core/diff`），以及 6 种格式导入器（`NativeIr`、`OpenAiResponses`、`AnthropicMessages`、`McpJsonRpcLog`、`MariaJsonl`、`OtelGenAi`）。
- `src/core/expr` — RFC 9535 JSONPath 子集（切片、后代、通配符、联合选择器）、线性时间 O(n·m) 抗 ReDoS Thompson NFA 正则（`(?i)`、`{m,n}`、`\d/\D/\w/\W/\s/\S`），以及基于动态规划的路径 Glob 匹配器（`*`、`**`、`?`、`[a-z]`）。
- `src/core/ltlf` — FO-LTLf+P 词法分析器、Pratt 语法分析器、`let` 宏（`E105`/`E106`）、安全域极性检查器（`E201`/`E202`/`E205`）、静态检查警告（`W301`–`W305`）、源码摘录诊断格式化、记忆化求值器、支持 `NearMiss` 归因的递归证明树，以及 RV-LTLf 三值 `OnlineMonitor`。
- `src/core/graders` — 零依赖 JSON Schema 子集校验器（`additionalProperties`、`exclusiveMinimum`/`Maximum`、`minItems`/`maxItems`、`allOf`/`anyOf`/`oneOf`）、`grade_tool_contracts`、`grade_anti_fabrication`、`grade_loop_thrashing` 与 `grade_budget`。
- `src/core/stats` — 纯 MoonBit 特殊函数（`ln_gamma`、Cody `erfc`/`erf`/`normal_cdf`、Acklam+Halley `normal_inv_cdf`、Lentz `betainc_reg`）、`Xoshiro256++`、无偏 `pass@k`、UMVUE 与 plug-in `pass^k`、解析聚类 SE/ICC/DEFF、带退化回退的 Cluster BCa Bootstrap、Wilson 与 Clopper-Pearson 置信区间、精确/蒙特卡洛置换检验、Exact/Mid-p/CC McNemar、BH FDR、Holm FWER、MDE、`tasks_needed_for_margin`、TOST 等效性检验与 Pareto 门禁。
- `src/mcp/chaos` — 确定性 MCP JSON-RPC 2.0 会话状态机、顺序无关的路径哈希故障调度、5 个内置混沌预设，以及 `apply_fault_to_output`。
- `src/platform` — MoonBit `virtual(has_default: true)` 平台接口（默认纯内存实现；在 native 端由 `adapters/src/native_sys` 覆盖）。
- `src/ports` — 可注入领域 trait（`McpTransport`、`LlmProvider`、`SchemaValidator`、`TokenCounter`、`CassetteStore`）。
- `src/testing` — 内嵌 `moon test` SDK（`assert_ltlf`、`assert_budget`、`assert_no_loop`、`MockMcpHarness`、`from_cassette_json`、`StreamingGuardrail`、`TraceBuilder`）。
- `src/report` / `src/runner` / `src/cli` / `src/cmd/liweneval` — 多格式报告（ANSI/MD/JSON/JUnit/SARIF/HTML，含严格 XML 与 `<script>` 转义）、矩阵运行器，以及基于 `core/argparse` 的 CLI（`verify`、`check-spec`、`diff`、`compare`、`chaos`、`run`、`report`）。
- `src/ffi/wasm` 与 `web/` — 外部库 Wasm-GC/JS 桥接层（6 个 `#export_name` JSON 信封导出函数）与交互式 4 标签页浏览器诊断工作台。
- `adapters/` — 工作区伴随模块（`zhanshishan/liweneval_adapters`），使用真实宿主机文件系统（`moonbitlang/x/fs`）覆盖 `platform`，用于构建 `liweneval_full`。
- `docs/` — [架构说明](docs/architecture.md)、[FO-LTLf+P 规范](docs/ltlf-spec.md)、[统计方法论](docs/stats-methodology.md)、[基准测试](docs/benchmarks.md) 与 [已知限制](docs/limitations.md)（英文）。

## 快速验证

```bash
bash scripts/check_all.sh
```

也可以直接运行 native 完整版 CLI 验证内置 fixture：

```bash
./_build/native/release/build/zhanshishan/liweneval_adapters/cmd/liweneval_full/liweneval_full.exe \
  verify \
  --spec fixtures/policies/coding_agent_safety_v1.ltlf \
  --traces fixtures/traces/02_blind_edit_violation.json
```

## 核心验证指标

- **49 / 49** 个 MoonBit 测试在 `native`、`wasm`、`wasm-gc`、`js` 四个后端全部通过（含全部 **18 条 QuickCheck 性质**）。
- **1,840 / 1,840** 个 `verdict_matrix` 单元格精确匹配 pass/fail；**52 / 52** 个语义场景；**17 / 17** 个 MCP 混沌会话账本；**29 / 29** 个 Wasm-GC 与 JS FFI 请求。
- **43 / 43** 个特殊函数测试点与 `scipy.special` 误差在 `1e-12` 以内；**12 / 12** 个在线 CLI 置换检验误差为 `0.0e+00`。
- **聚类原假设 H0 一类错误率校准（1,000 次试验，M=50，R=5）**：任务聚类 = **5.0%** vs 朴素 i.i.d. = **16.0%**。
- **Cluster BCa Bootstrap（M=500，B=5,000）**：**8.75 ms**（MoonBit CLI）vs **266.84 ms**（Python 3.12）= **30.48× 加速**。

## DeepSeek Harness 插件（`LIWENEVAL-dsh`）

可通过配套的零编译 Bundle 插件 [wenhuang2333/LIWENEVAL-dsh](https://github.com/wenhuang2333/LIWENEVAL-dsh) 将 LIWENEVAL 原位嵌入 [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)（`dsh >=0.2.2-rc.2 <0.3.0`）：

```bash
# 通过 npm 安装（推荐，包名须全小写）
dsh plugin --profile web add liweneval-dsh

# 或直接从 GitHub 安装
dsh plugin --profile web add github:wenhuang2333/LIWENEVAL-dsh
```

DSH Discover 索引源：`https://raw.githubusercontent.com/wenhuang2333/LIWENEVAL-dsh/market/index.json`

- **实时 RV-LTLf 护栏（`ctx.tools.guard()`）**：自动将 DSH `session/event` 无损录制成脱敏的规范化轨迹 IR，并在工具派发前执行非破坏性投机前瞻校验（默认 `shadow` 模式，可通过 `/eval-policy mode enforce` 热切换至硬拦截）。
- **19 导出预编译 MoonBit ESM 内核**：在原有 6 导出基础上扩展有状态 `monitor_{create,feed,probe,finish,destroy}`、6 格式轨迹导入、秘密/UUID 规范化、4 个确定性 Grader + 内置 JSON Schema 校验、全量聚类感知统计与 Pareto 门禁、5 种混沌预设 + `apply_fault_to_output` 以及 6 格式防 XSS 报告渲染，无需外部二进制或构建脚本。
- **工具、命令与技能**：提供 7 个面向模型的 `liweneval_*` 工具、8 个零模型 token 的 `/eval-*` 斜杠命令、KV-Cache 恒定静态提示词、内置 `liweneval-verify` 技能、2 套 DSH 原生 + 4 套经典 `.ltlf` 策略包，以及默认禁用的可选 `liweneval-chaos-hook` 故障注入钩子。
