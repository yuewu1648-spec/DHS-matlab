---
name: matlab-modeling-troubleshooting
description: bma_* 工具与 MATLAB 建模的错误码、单位/量纲、求解器刚性、负浓度、拟合失败、超时、沙箱、自建 FEM/PDE 与盲建模门的排查手册；在工具报错或结果异常时加载。
whenToUse: bma_* 返回 BMA_* 错误、仿真/拟合失败或结果不合理、RPC 超时、或需要判断"模型错了还是数据错了"时。
---

# 故障排查手册

先定层级：工具/参数错误 → §1；单位/量纲 → §2；仿真/拟合 → §3/§4；文献 → §5；服务/沙箱 → §6/§7；自建数值 → §8；盲建模 → §9；交付 → §10。

## 1. 错误码速查

### 1.1 核心错误

| 错误码 | 含义 | 处理 |
|---|---|---|
| `BMA_SPEC_INVALID` | 规格字段/引用不合法 | 看 `errors[].path` 与 hint，逐项修 |
| `BMA_SPEC_MISSING_FIELD` | 缺必填字段/单位/初值 | 按 path 补；BVP 有 `domain` 可省 `time`，DAE 可省 `reactions` |
| `BMA_SPEC_INVALID_ID` / `BMA_SPEC_DUPLICATE_ID` | id 不是 `[A-Za-z][A-Za-z0-9_]*` / 重复 | 改 id；变量/参数/隔室/输出 id 全局唯一 |
| `BMA_SPEC_UNKNOWN_ID` / `BMA_UNKNOWN_ID` | stoichiometry/rate/output 引用未定义 id | 先定义 variables/parameters/compartments |
| `BMA_UNIT_UNKNOWN` | 单位不在单位词表 | 用 `kb/units.json` 写法：nM/uM/mM/M、s/min/h/day、1/s、1/(uM*s)、uM/min、person、cell、1、um^2/s、mV、uA/cm^2、mS/cm^2 等 |
| `BMA_UNIT_MISMATCH`（警告） | 速率/参数/边界量纲不一致 | 按反应级数/公式推 k、vmax、km、De 的单位；`matlab` 速率看声明的 `unit` |
| `BMA_RATE_INVALID` | 速率字段/kind/表达式非法 | 检查 kind、参数/物种 id；expression 只用白名单函数；`matlab` 速率检查 `function`、`arguments`、`unit` |
| `BMA_RATE_DECLARED_UNIT` | `matlab` 速率单位是声明值 | 报告写 declared，不要写成“推导” |
| `BMA_STOICH_INVALID` | 缺化学计量/系数为 0 或非数值 | 产物正、反应物负，系数非零 |
| `BMA_BOUNDS_INVALID` | bounds 不是 `[lb,ub]`、lb>=ub、初值越界 | 修 bounds 或初值，拟合起点必须可行 |
| `BMA_EVIDENCE_INVALID` | evidence type/quote 不合法 | type 取 `measured/estimated/assumed/fitted`；quote 逐字 |
| `BMA_OUTPUT_INVALID` | output expression 为空/引用非法 | 只用 variables/parameters/compartments 与白名单函数 |
| `BMA_DATASET_INVALID` | datasets 的 time/columns 不合法 | 列长度与 time 对齐；列名对应 output id |
| `BMA_EXPR_CHAR` / `BMA_EXPR_FORBIDDEN` / `BMA_EXPR_SYNTAX` / `BMA_EXPR_UNKNOWN_ID` | 表达式字符/函数/语法/id 非法 | 只用 `+ - * / ^ exp log sqrt min max` 与已定义 id |
| `BMA_NOT_IMPLEMENTED` | 该 MATLAB 模块/方法未安装 | 联系维护者；先用已有方法完成当前步骤 |

### 1.2 spec warnings（不阻塞 valid，但必须处理）

`valid=true` 仍可能出现：`BMA_SPEC_WARN_NO_EVIDENCE`、`NO_BOUNDS`、`BOUNDS_UNUSED`、`UNIT_CHECK_FAILED`、`COUPLED_UNREGISTERED`、`NO_ASSUMPTIONS`、`NO_OUTPUTS`、`NO_INITIAL`、`ALG_INITIAL`、`NO_PARAMS`、`EMPTY_ASSUMPTION`、`METADATA`、`RATE_WARN_ZERO_ORDER`。

- 逐条修掉，或在报告/局限中说明；不要只看到 `valid=true` 就往下走。
- `NO_EVIDENCE` 用 `bma_evidence_check` 复核；`COUPLED_UNREGISTERED` 见 §9/`model-spec.md`；`BOUNDS_UNUSED` 的 bounds 仍用于敏感性，可保留。

### 1.3 模型类型

| 错误码 | 处理 |
|---|---|
| `BMA_PDE_INVALID` | 1D MOL 用 slab/cylinder/sphere + 两条 `bc`；原生 2D 用 rectangle/circle/polygon，3D 用 box/stl；字段见 `bio-modeling-workflow skill 的 model-spec-kinds.md` |
| `BMA_PDE_TOOLBOX_UNAVAILABLE` | PDE Toolbox 未授权；改 1D MOL 或让用户处理授权 |
| `BMA_DDE_INVALID` | 检查 `delays:[{id,lag,unit}]`、`dde_mode`、`time.unit`；DDE 只支持 expression 速率，中性型用 `delay_deriv` |
| `BMA_BVP_INVALID` | 检查 `domain:{x0,x1,n}`、`bc` 条数=变量数、side 只 left/right；只支持 expression 速率 |
| `BMA_DAE_INVALID` | `dae.residuals` 条数=变量数；导数写 `<id>dot`；初值与约束自洽 |

### 1.4 盲建模门

- 封印/流程：`BMA_SEALED`、`BMA_NOT_STARTED`、`BMA_ALREADY_STARTED`、`BMA_ABSTRACT_NOT_FOUND`、`BMA_REFERENCE_UNKNOWN`、`BMA_NOT_FROZEN`、`BMA_NOT_REVEALED`、`BMA_COMPARE_INVALID`。
- 笔记/停止：`BMA_NOTE_INVALID`、`BMA_QUOTE_NOT_FOUND`、`BMA_STOP_BLOCKED`、`BMA_MODEL_UNCHANGED`、`BMA_MODEL_INVALID`、`BMA_ISSUE_INVALID`。
- BL-1…BL-4：`BMA_AMBIGUITY_MISSING/OPEN`、`BMA_COUPLED_MISSING`、`BMA_EQUIVALENCE_MISSING`、`BMA_IDENTIFIABILITY_MISSING/OPEN`。
- 处理见 §9 与 `blind-literature-modeling skill 的 bl-gates.md`；不要为了过门去 force/换 run/改 `protocol.json`。

### 1.5 服务/运维

`BMA_TIMEOUT`、`BMA_SERVER_UNHEALTHY`、`BMA_CANCELLED`、`BMA_SERVER_ABSENT`、`BMA_SERVER_EXITED`、`BMA_SERVER_START_TIMEOUT`、`BMA_SERVER_START_FAILED`、`BMA_WORKER_START_FAILED`、`BMA_RPC_FAILURE`、`BMA_BAD_REQUEST`、`BMA_AUTH`、`BMA_INTERNAL`、`BMA_WORKSPACE_ESCAPE`。

- 先 `matlab_status` 看 control/worker 的 `busy/queue/last_timeout/last_error/restarts/workspace_writable`；不要并发重试，不要手动 taskkill。
- `BMA_WORKSPACE_ESCAPE`：`run_dir`/产物必须在会话工作目录内；需要外部产物时先写外部目录再 `bma_artifact_import`。

## 2. 单位/量纲

- 质量作用：二级反应 k 的单位必须是 `1/(浓度*时间)`，一级是 `1/时间`。
- Hill/米氏：`vmax` 与反应通量同单位（浓度/时间 或 质量/时间），`k`/`km` 为浓度，`n` 无量纲。
- 表达式中除法最常见错误：`beta*S*I/N` 要求 beta 是 1/时间、N 是同一浓度/计数单位。
- 输出量单位必须与数据列单位一致，否则拟合数值正确但解释错误。
- 数据时间单位与 `spec.time.unit` 不同：`bma_model_fit` 传 `options_json.time_unit`（工具换算）；`bma_model_validate_fit` 没有该参数，先换算/另存 CSV。
- 热力学/功率/压强用 `kJ/mol`、`W/kg`、`mmHg`；质量摩尔浓度用 `mmol/kg`（≠ mM），并在 assumptions 说明 kg≈L 的近似。

## 3. 仿真

- `ode15s` 适合刚性（酶结合、膜电位、快速可逆反应）；`ode45` 适合非刚性平滑系统。
- 负浓度警告：检查速率符号/stoichiometry；允许极小负值时可报告中说明，但不要静默忽略；`signed:true` 的量不触发该告警。
- 求解失败：缩短 `time_end`、增大 `rtol/atol`、换 solver、检查初值是否在物理范围（无 NaN/Inf）。
- 振荡模型看不到振荡：核验 Hill 指数/时滞/降解项是否足够（如 Goodwin 单负反馈需 Hill 指数足够大）；再看时间窗是否包含瞬态。
- 原生 PDE 超预算：先增大 `mesh.hmax`/降维/放宽 `max_seconds`；看返回的 `stats.nodes/elements/elapsed_s` 与 `budget`，不要盲目重跑。

## 4. 拟合

- 报局部极小：增加 multistart、给更好初值（文献值）、缩窄 bounds、先固定部分参数。
- 参数跑到边界：检查 bounds 是否合理；边界解通常意味着不可辨识或模型缺项。
- CI 巨大/NaN：数据不足或参数冗余；报告不可辨识而不是隐藏。
- 拟合完美但残差有结构：模型缺机制；比较竞争模型（`bma_model_selection`）而不是加参数。
- 拟合指标好不等于可辨识：检查相关矩阵/条件数/剖面似然，报告组合量。
- 残差有滞后/异方差：考虑 log 残差/加权最小二乘；不要用指标阈值掩盖模型缺项。

## 5. 文献解析

- 扫描版 PDF 无文本层：`warnings` 会提示；请用户提供文本版或手动录入关键数据，不要编造。
- 纯矢量 PDF 可能 0 图：`figures.json` 只有 bitmap/caption；报告如实写“未能栅格化”，不要编造图内容。
- 数字抽取是候选：必须回原文 quote 核对单位/条件（温度、pH、物种）；跨行下标已合并，仍用 `context` 复核。
- 表格识别失败：用 `read` 看 `text.txt` 表格区域，手动整理成 CSV。
- 双栏 PDF：看 `section_confidence` 与 low-confidence 计数；引用 heading 前回 `text.txt` 核对，句级 `sentence_id` 仍可用。
- 公式层损坏（乱码 `½ATP=½ADP ¼ M1`、LaTeX 上花括号抽成 `z }| {`、上下标/分数线散成多块、公式编号占位符、整页无文本层）：**不要换 extractor、也不要用 OCR 去修文本层**——文本层已经错了。用 `bma_literature_equations`（或 ingest 自动产出的 `<doc_dir>/equations/`）把公式区域按 400–600 dpi 渲染，逐张 `read_image` 转录成 LaTeX 写入 `equations.md`；读不清写 `?`，再过量纲/极限检查。`math_report.json` 的 `verdicts` 决定要不要走这条路。
- 公式渲染失败 `python_unavailable`/`python_failed`：先设 `BMA_PYTHON` 指向能 `import pymupdf` 的解释器；仍失败时降级为“公式不可读”，在报告局限里写明，不要编公式。

## 6. 服务、超时与 control/worker

- 后端两个 MATLAB：control（`.bma/server`，轻调用：validate/spec/kb/status/evidence）与 heavy worker（`.bma/worker/server`，literature/analyze/simulate/fit/validation/report/codegen）。`matlab_status` 同时预热并报告两者；首次约 20–120 s。
- worker 卡在不可中断 builtin 时，control 仍能 status/cancel；`bma_cancel(hard=true)` **只杀 worker**，control 不受影响；不要手动重启整个 MATLAB 或删 `.bma`。
- `BMA_TIMEOUT` 不自动重试：worker 被杀后调用返回；先 status，再 `bma_cancel`，缩小 `multistart`/时间窗/参数集后重试。重复超时说明该任务不适合当前设置，记录降级。
- `bma_model_analyze` 对高维/高非线性模型会跳过符号稳态，返回 `symbolic_skipped=true`、`analysis_mode="numeric_fallback"`；这是防卡死设计，用数值守恒零空间 + 多起点稳态 + 数值 Jacobian。只有小模型才 `options.symbolic="on"`；仍不可行时用 `bma_gate_waive(G6, reason, substitute, evidence)`，不要静默跳过。
- `BMA_SERVER_UNHEALTHY`/`ABSENT`/`EXITED`：先 status/cancel；连续失败报告用户并保留日志路径。
- 陈旧 RPC：server 启动会清理旧 IPC；仍卡住时先 status 确认 agent version，必要时只删 `<work_dir>/.bma/server/state.json`，不要删整个 `.bma`。
- 长任务可在 `<work_dir>/.bma/server/cancel.flag` 写协作取消，让 Sobol 在样本间退出并返回部分结果。
- 两个进程使用各自 `.tmp`（worker 在 `.tmp/worker-server/`），不要手工共享 prefdir；日志在各自 `matlab-stdout.log`/`server.log`。

## 7. 沙箱、工作区与外部产物

- `SetNamedSecurityInfoW failed (Win32 5)` 或 `[sandbox: file access denied under workspace-write mode]` 是 DSH 沙箱 ACL 问题，不是 MATLAB 模型错误。若当前会话能加载 DSH 内置技能 `diagnose-windows-sandbox-acl`，先按它诊断；否则按三步自查：确认目标路径在会话工作目录内、用 `Get-Acl` 对比目标与父目录是否缺少当前用户写权限、不要自行改 ACL 或升级权限，把路径与错误原文报告用户审批。
- PowerShell 执行策略错误：用 `-ExecutionPolicy Bypass` 或 `.cmd` 包装；仍失败时改用 `read/write` + `bma_*` 工具，不要把整个任务卡在 `pwsh` 上。
- `.bma` 对 MATLAB 批处理不可写时：把外部产物写到独立目录，再用 `bma_artifact_import` 导入；报告会自动收集 `artifacts/` 并内嵌图片。
- `BMA_WORKSPACE_ESCAPE`：输入文件可在工作区外只读，但 `run_dir`/产物必须在工作区内；不要用绝对路径把报告图留在外面。

## 8. 自建 FEM/PDE 与 A2/A3

- 写任何自建 FEM/PDE 前，`bma_kb_search("PDE decsg geometry mesh")` 读 `matlab_pde_toolbox_pitfalls`；求解后 `bma_kb_search("convergence residual")` 读 `numerical_convergence_checklist`。
- 最小自检：无源检验（f=0 时 u≈u_amb）、反应体积（V_isl>0 且接近解析值）、算子零空间、方向检验（R_max 翻倍监测点必须下降）、归一化残差、1-D/球解析对照、网格收敛。任一项失败，先修几何/边界/符号/装配，不要继续拟合或调参。
- `decsg` 的 `R-I1` 会把内嵌区域挖成洞；目标是“介质中包含胰岛”时用 `R+I1` 或保留独立 face，并用单元质心计数验证。
- **触发条件**：任何自写 Newton/Picard/定点/`fsolve`/`fmincon` 包装、时间步/参数延拓循环、自建 FEM/PDE 装配。先跑 A2/A3，再写循环；预检失败时禁止写循环、禁止扫描/拟合。
- **A2 雅可比方向导数**：J 与 R 必须同源（同一套单元/权重/符号）。模板：

```matlab
eps = 1e-8 * max(1, norm(u));
rng(0); du = randn(numel(u), 1);
r1 = R(u + eps*du);
err = norm(r1 - R(u) - eps*J*du) / max(norm(r1), realmin);
% 目标 err < 1e-8；>1e-5 判失败；1e-8~1e-5 换解析 J/中心差分/复数步复测
```

- **A3 方程残差验收**：用 `r_rel = norm(R(u)) / max(norm(F), norm(K)*norm(u_ref), realmin)`（或量纲等价尺度）；不要用 `norm(u_new-u)`，也不要用 `|r|/c_amb`。正性钳位/阈值截断后必须重算 `R(u_clamped)`。默认 `r_rel <= 1e-6` 才接受；残差不降/卡住就停止，不得继续拟合或调参。
- **写证据**：`artifacts/solver_preflight.json` 至少含 `jacobian_rel_error`、`residual_rel`、`eps`、`du_seed`、`J_source`（analytic/fd）、`u_test`、`passed`、`equation`。报告引用实际数值，不写“已收敛”。
- **循环内**：每个接受步报告 `r_rel` 与步长；不能只报 `exitflag`/`||Δu||`。若残差卡在 1e-2 或方向导数误差 >1e-5，先修装配/边界/符号/权重，不要换 solver 掩盖。
- **PDE Toolbox 内置 `solvepde`**：没有自定义 J，A2 用制造解/无源解析对照，A3 用残差或制造解误差；一旦自写装配或循环，A2+A3 都必须做。

## 9. 盲建模排查

- **`BMA_SEALED`**：不是 bug，是协议在保护主文献。不要重试 `bma_literature_ingest`、不要换 run 或换 work_dir 绕过。建模期间只读 `blind/primary_abstract.md`；完成 stop 后用 `bma_blind_reveal action:"reveal"` 解封。别的 run 误触发是工作区级封印登记（`.bma/blind/seals.json`）在生效。
- **`BMA_ABSTRACT_NOT_FOUND`**：把只含摘要的 UTF-8 文本写入文件，用 `abstract_path` 传给 `bma_blind_start`；不要从正文截取。
- **`BMA_QUOTE_NOT_FOUND`**：打开 `blind/refs/<id>/text.txt` 逐字复制；不要转述/跨列拼接。扫描件/无文本改 `depth:"citation_only"` + `access_limited_reason`，并登记证据缺口。
- **`BMA_NOTE_INVALID`**：常见原因 quote<6、claim<15、relevance.question_link<30、citation_only 缺 reason、no_modeling_content 缺 ≥80 字理由。
- **`BMA_STOP_BLOCKED`**：按 reasons 全量处理：补 goal、补读/覆盖参考文献、增加轮次、关闭 open 问题、给 impossible 的 why_general、给 over_budget 的 2× 预算、freeze 模型；没有 force。
- **`BMA_MODEL_UNCHANGED`**：`fix_kind:"model"` 但 spec hash 未变；真正改/重建 spec 后提交新 `model_specs`，或改 `fix_kind`。
- **`BMA_MODEL_INVALID`**：freeze/round 的 spec 未通过 validate；先修到 `valid=true`。
- **`BMA_NOT_REVEALED`/`BMA_NOT_FROZEN`/`BMA_NOT_STARTED`/`BMA_ALREADY_STARTED`**：按工具返回的 next 步骤做；`bma_blind_note/check/reveal` 必须显式传 `run_dir`，不会自动新建 run。
- **BL-1…BL-4 门**：`BMA_AMBIGUITY_MISSING/OPEN`、`BMA_COUPLED_MISSING`、`BMA_EQUIVALENCE_MISSING`、`BMA_IDENTIFIABILITY_MISSING/OPEN` 按 `bma_blind_check action:"status"` 的 missing/open 逐项补；`BMA_ISSUE_INVALID` 补 `data_needed`/字段。细节见 `blind-literature-modeling skill 的 bl-gates.md`。

## 10. 交付前自检

- [ ] spec `valid=true`，warnings 已逐条处理；`bma_evidence_check` 的 `missing=0`。
- [ ] 结构分析完成或有 G6 waiver；自写求解器有 `artifacts/solver_preflight.json`。
- [ ] 拟合有指标 + CI + 可辨识性结论；`bma_model_validate_fit` 或 waiver。
- [ ] 文献图复现矩阵每个 panel 有 status（quantitative/qualitative/not_reproduced）；未复现有 reason + unblock。
- [ ] 报告标注验证强度 ①/②/③；没有把同数据拟合称为验证。
- [ ] 报告含假设、局限、复现路径；warnings 已处理；没有未运行却被声称完成的步骤。
