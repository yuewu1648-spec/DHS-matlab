# BLIND-LIT 嵌套自检（B5 详细规则）

本文件是 `blind-literature-modeling` 的按需参考：开始 B5、提交 round 或处理 error/impossible 问题时加载。

## 两层自检

- **小自检 `scope:"small"` 修 error**：检查规格/数值/证据等可修复错误。含 `fail` 检查或仍有 open error 的提交只是 **attempt**，不计入小自检干净轮次——修完错误再交一轮干净检查，错误修复本身不占一轮。
- **大自检 `scope:"large"` 修 impossible/模型级问题**：可大刀阔斧推倒重建（`fix_kind:"rebuild"` + 新 spec hash）。每个大自检内部必须嵌套至少 **5 个干净小自检**；大自检最低 4 轮（因此至少 20 个干净小自检）。
- 遇到 `impossible` 先改模型/换结构并记录 `rebuild_attempts`，且 issue 发现后必须实际提交过 hash 变化的新 `model_specs`（口头声明会被 `BMA_MODEL_UNCHANGED` 拒绝）；只有真的试过模型修改才可在大自检中关闭为 `impossible`/`over_budget`。
- 不要因为时间/空间预算担心而放弃解决问题；工具默认不设预算上限，`over_budget` 仅用于确实极端超预算且已尝试重建的情况。
- 新协议默认要求**每个大自检内嵌 5 个干净小自检**、共 **4 个干净大自检轮次**；旧协议仍按原 `rounds`/`min_rounds` 兼容。

## round 输入

```json
{
  "scope": "small|large",
  "summary": "≥80 字：本轮查了什么、发现什么、怎么修、下轮做什么",
  "checks": [
    {"name": "alignment", "result": "pass|fail|skipped", "evidence": "对应成功判据/工具返回/数值"},
    {"name": "coverage", "result": "pass", "evidence": "read n/n; limited 0"},
    {"name": "spec", "result": "pass", "evidence": "bma_model_validate valid=true"},
    {"name": "structure", "result": "pass", "evidence": "conservation 2 laws; stable SS"},
    {"name": "numerics", "result": "pass", "evidence": "simulate t=0..30 min; r_rel=..."},
    {"name": "evidence", "result": "pass", "evidence": "每个参数有 quote/assumed 标记"}
  ],
  "issues": [
    {"category": "identifiability", "severity": "P1", "title": "…", "detail": "…"},
    {"id": "I1", "status": "fixed", "fix_kind": "model|rebuild|parameter|evidence|report|method",
     "fix": "≥20 字怎么改的", "evidence": "≥10 字修复后的验证结果"}
  ],
  "model_specs": [{"name": "m1", "spec_path": "<run>/models/m1/spec.json", "role": "primary"}],
  "elapsed_seconds": 600
}
```

每轮至少包含 `alignment`、`evidence`、`integrity` 三项检查（工具只强制 ≥3 个 check，不要只挑最容易的三项）；下面 7 个维度按模型能力取舍，`skipped` 必须写 reason：

1. **对齐**：模型状态/输出是否真的回答 B2 的问题与成功判据（不是回答别的问题）。
2. **覆盖**：`coverage` 是否完整；`limited` 是否登记；有没有把题录当全文。
3. **机制**：≥2 候选、取舍理由、可证伪预测。
4. **结构**：`bma_model_validate`、`bma_model_analyze`（守恒/稳态/量纲）。
5. **数值**：仿真/拟合/敏感性/可辨识性；自写求解器 A2/A3；收敛/预算。
6. **证据**：参数值可溯源；quote 来自参考文献；assumed/fitted 标清。
7. **报告/诚信**：未读、未跑、不可辨识、超预算必须写明，不能声称完成。

## 问题台账规则（工具强制）

- 每条问题必须有 `category`（evidence/coverage/units/structure/parameters/identifiability/numerics/reproduction/reporting/other）、`severity` P0–P3、`title`、`detail`。
- `fixed`：`fix` ≥20 字、`fix_kind`（含 `rebuild`）、`evidence` ≥10 字；`fix_kind=model/rebuild` 必须给 hash 变化的 spec 快照。
- `impossible`：只能在**大自检**关闭，且 `level:"impossible"`、`rebuild_attempts≥1`、issue 发现后实际有 hash 变化的 `model_specs`、`reason` ≥80 字 + `why_general` ≥60 字（为什么不是预算问题，而是原理上不可解）+ `evidence` ≥20 字（试过什么、为什么失败）。
- `over_budget`：只能在**大自检**关闭，且 `level:"impossible"`、`rebuild_attempts≥1`、实际模型变更、`reason` ≥80 字 + `evidence` ≥20 字 + `budget:{spent_s,limit_s}`，且 `spent_s ≥ 2*limit_s`。不要因预算而不解决问题。
- 任何 `fix_kind:"model"`/`"rebuild"` 必须提交新的 `model_specs` 且 spec SHA-256 与上一轮不同；只改措辞不算重建模。
- 每轮新增/关闭问题都要在下轮可见；不要用“已修复”关闭一个没有具体修复动作的问题。
