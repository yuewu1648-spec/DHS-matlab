# 完成定义 / 何时问人 / 失败决策（普通流程）

本文件是 `bio-modeling-workflow` 的按需参考：交付前、卡住时、或不确定要不要问用户时加载。盲建模时叠加 B6 stop 与 `blind/blind_summary.md`；普通门的 G1/G2.5 由 B1/B3 替代，其余 DoD 仍适用。

## 1. 完成定义（DoD，逐条打勾）

### 1.1 过程

- [ ] `todo_write` 返回 0 pending / 0 in progress；失败/跳过项已注明原因或删除。
- [ ] 每个未跑的质量门都有 `bma_gate_waive(gate, reason, substitute, evidence)`，并渲染到报告。
- [ ] 一个 run 用一个 `run_dir`；产物都在 `<run_dir>`；run_dir 外的图/数据已用 `bma_artifact_import` 导入。

### 1.2 结构

- [ ] spec `valid=true`；warnings 逐条修掉或在报告/局限中说明。
- [ ] `bma_model_analyze` 完成（守恒/稳态/量纲），或有 G6 waiver；自写求解器有 `artifacts/solver_preflight.json`（A2/A3）。
- [ ] 2D/3D 原生 PDE 用 `bma_pde_simulate` 的 probes/field_stats，不伪装成状态向量 analyze。

### 1.3 证据

- [ ] 每个参数：`measured`/`estimated` 有逐字 quote（已通过 `bma_evidence_check`，`missing=0`）；`assumed` 有依据；`fitted` 有 CI。
- [ ] 报告每个定量声明都能追到证据表/工具产物；没有编造 DOI、数值或引文。
- [ ] 结论不超出证据；assumed 参数对结论的影响写在局限里。

### 1.4 数值与验证

- [ ] 数据门已记录：时间/输出单位、单调/NaN、来源（measured/digitized/synthetic）→ `artifacts/data_manifest.json`。
- [ ] 拟合报告指标 + 95% CI + 多起点收敛情况；参数跑到边界/CI 跨数量级已解释。
- [ ] 可辨识性结论（结构/实用）与不可辨识组合；竞争结构用 `bma_model_selection`。
- [ ] `bma_model_validate_fit` 交叉验证/残差，或有 waiver；报告标注验证强度 ①/②/③。
- [ ] 文献图复现矩阵：每个 panel `status=quantitative|qualitative|not_reproduced`；`not_reproduced` 有 `reason` + `unblock_precondition`。

### 1.5 交付

- [ ] 报告 warnings 逐条处理；图/数据在 `report/figures` 或 `artifacts/`，不依赖 run_dir 外绝对路径。
- [ ] 报告含：机制/方程/假设/参数证据/拟合/可辨识性/验证/局限/复现命令。
- [ ] 复现块：agent 版本、run_id、fit seed（默认 42）、MATLAB 版本、工具调用顺序。
- [ ] 相图/极限环：轴范围由轨迹包围盒决定（不照搬文献示意图），完整闭环不贴边/不出框；`read_image`/`present` 自检并以 `artifacts/phase_bbox.json` 记录 bbox 与闭合间隙。
- [ ] 最终答复结构：结论 → 模型 → 证据与参数 → 验证 → 局限 → 下一步；给报告与关键图路径。

## 2. 何时问人（`ask_user_question`）

### 2.1 必须问

1. 主文献/材料不明确（多篇候选、路径歧义、主文献与参考文献分不清）。
2. 文献互相矛盾，且取舍会改变模型类或结论。
3. 关键机制/参数缺失，且没有可辩护的 `assumed` 值（不能凭空造）。
4. 数据不可读、单位无法确认、需要付费全文或额外数据。
5. 需要放宽质量门、修改验收判据、扩大/缩小任务范围。
6. 不可辨识导致必须删/固定参数，且会改变结论。
7. 需要写工作区外、安装依赖、改 profile/配置。
8. 同一错误 ≥3 次或预算耗尽，且已尝试降级/缩小任务。

### 2.2 不应该问

- 能通过读文献、查工具、合理 `assumed` 解决的事：先做证据判断，再问。
- 风格/排版/语言偏好；除非用户明确要求。

### 2.3 怎么问

一次问清：背景一句 + 选项 A/B（含推荐默认）+ 每个选项对模型/结论的影响 + 需要用户给的最小信息。不要只问“我该怎么办”。

## 3. 失败决策表

| 现象 | 先做 | 不要 |
|---|---|---|
| `BMA_TIMEOUT` | `matlab_status` → `bma_cancel(hard=true)` → 缩小 multistart/time_end/参数集 | 原样重试同一调用 |
| `BMA_SERVER_UNHEALTHY` / `ABSENT` / `EXITED` | `matlab_status`、必要时 `bma_cancel`；连续失败报告用户 | 手动 taskkill、删 `.bma` |
| `BMA_SPEC_INVALID` / `MISSING_FIELD` / `UNIT_*` | 按 `errors[].path` 与 hint 修；查 `matlab-modeling-troubleshooting` | 跳过 validate 继续 |
| `valid=true` + warnings | 逐条修或写进报告/局限；重点看 `NO_EVIDENCE`/`UNIT_CHECK_FAILED`/`COUPLED_UNREGISTERED` | 只看 valid 不看 warnings |
| `analyze` 返回 `symbolic_skipped` | 用数值守恒零空间 + 多起点稳态 + 数值 Jacobian；仍不行用 G6 waiver | 对大模型强开 symbolics、无限等待 |
| 拟合局部极小 / CI 跨数量级 | 增 multistart、给文献初值、缩 bounds、先固定部分参数；做可辨识性 | 加无根据参数硬拟合 |
| 拟合指标好但残差有结构 | 认为模型缺机制；`bma_model_selection` 比较竞争结构 | 继续调参掩盖 |
| 文献图/现象复现失败 | 回 G3/G4 改假设或结构；说明缺哪条机制/参数 | 直接硬拟合成“通过” |
| DDE/BVP/DAE 编译失败 | 查 `model-spec.md` §3 的字段/单位/表达式限制 | 偷偷改成 ODE 或忽略延迟/边值 |
| PDE 超预算 / 网格失败 | 增大 `mesh.hmax`、降维、放宽 `max_seconds`；看 `stats`/`budget` | 盲目重跑同一设置 |
| 数据单位/时间轴与 spec 不一致 | 回到数据门，传 `time_unit` 或先换算/修 spec；记录 provenance | 直接拟合（会静默错位） |
| 盲建模门报错 | 查 `blind-literature-modeling/references/bl-gates.md`，按字段补 | 绕过封印、换 run、改 `protocol.json` |
| 沙箱 ACL / 越界 | 外部产物写到独立目录，再 `bma_artifact_import`；报告用户审批 | 自行改 ACL、升级权限、绕过沙箱 |
| 同一错误 ≥3 次 | 换策略（简化模型/固定参数/缩时间窗/降维）并在报告记录 | 继续循环 |

## 4. 反模式（出现即停）

- 只报成功 panel，隐藏 `not_reproduced`。
- 把 `assumed` 写成 `measured`；把拟合值写成文献值。
- 放宽容差、删 panel、换判据让复现矩阵“通过”。
- 用 `bma_gate_waive` 掩盖“根本没跑”；waiver 必须有 reason/substitute/evidence。
- 把同一批数据的拟合优度称为“验证/定量一致”。
- 用“模型合理”“趋势一致”代替可判定判据。
- 未实际运行的步骤声称完成；工具报错不处理也不写进局限。
