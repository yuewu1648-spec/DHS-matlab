---
name: bio-modeling-workflow
description: 从生物文献证据到 bma.modelSpec.v1 模型、MATLAB 仿真/拟合/验证/报告的完整建模工作流与规格编写规范；在开始任何建模任务或需要写/改模型规格 JSON 时加载。
whenToUse: 开始一个新的文献建模任务、需要撰写或修改 bma.modelSpec.v1、或不确定下一步该调用哪个 bma_* 工具时。
---

# 生物系统建模工作流

> **BLIND-LIT 模式**：若用户要求只用主文献摘要 + 全部参考文献建模、且建模期间不得查看主文献全文/图/表，**不要**按本文步骤 2/2.5（G1/G2.5）执行。加载 `blind-literature-modeling`，按 B0–B8 与 `bma_blind_*` 工具推进；本文的 spec、仿真、拟合、验证、证据规范仍然适用（只是证据只能来自摘要与参考文献）。

## 产物布局

所有产物在 `<work_dir>/.bma/runs/<run_id>/`：

```
literature/<doc_id>/text.txt|sections.json|numbers.json|tables.json
models/<name>/spec.json|analysis.json|code/<name>_ode.m
data/*.csv
fits/<fit_id>/fit.json|params.csv|predictions.csv|figures/*.png
figures/*.png
report/report.html|report.md|model_card.json
```

一次任务固定用一个 `run_dir`，后续工具都传它。

## 步骤与质量门

0. **任务列表**：开始前用 `todo_write` 建立覆盖 G0–G9 的完整列表（一个 `in_progress`，其余 `pending`）。每完成一步立即重发**整表**更新状态；失败/跳过的项改成 `completed` 并注明“（未执行：原因）”或删除。最终回答前再发一次，确认返回 `0 pending, 0 in progress`；否则不要结束。
1. **环境**：`matlab_status`；同时看 control/worker 的 `busy/queue/last_timeout` 与 `workspace_writable`。后端是 control（轻调用：validate/spec/kb/status）+ heavy worker（literature/analyze/simulate/fit/report 等）：worker BUSY 不等于整个后端死掉，control 仍可 status/cancel；重任务一次只发一个。`BMA_TIMEOUT` 只重启 worker、不自动重试：先 status，再 `bma_cancel(hard=true)`，缩小任务后重试；不要手动 taskkill 或删 `.bma`。若 `pwsh` 因 ACL/执行策略不可用，改用 `read/write` 与 `bma_*` 工具，不要反复重试。
2. **文献解析**：`bma_literature_ingest`（pdf/docx/txt/md/html）。读 `text.txt` 与 `sections.json`，建立证据表：

   | claim_id | section_id | quote（逐字） | 类型 |
   |---|---|---|---|
   | C1 | results | "kcat = 4.8 s−1" | 参数 |
   | C2 | results | "the repressor binds the promoter cooperatively" | 机制 |

   `numbers.json` 里的数字只是候选，必须回原文核对上下文。同时读 `figures/figures.json`（或 ingest 返回的 figures），登记每张图/panel 的 caption、page、图片路径、x/y 轴/单位与实验条件；矢量图未栅格化时标“原图不可得”。ingest 后优先看 `sentence_count` 与 `numbers[].sentence_id`；证据引用写 `section_id/sentence_id`（不只写页码），跨行下标已合并（ks⏎2→ks2），仍用 `context` 复核每个数值。双栏 PDF 看 `section_confidence`，引用 heading 前回 `text.txt` 核对。

   **公式层不可信时（硬规则）**：若 ingest 返回 `math_broken=true`（`math_verdicts` 含 `text_layer_mojibake`/`formula_structure_loss`/`scanned_no_text`），或公式文本出现 `½ ¼ ð Þ`、`z }| {`、跨行断成多块、上下标错位，则**禁止**把 `text.txt` 里的公式文本当作公式内容。逐张 `read_image` 打开 `<doc_dir>/equations/crops/*.png`（也可调 `bma_literature_equations` 重渲染指定页），把 `equations.md` 的 `$$ ? $$` 换成 LaTeX，保留 `id/page/bbox`；读不清的符号写 `?` 并在报告登记缺口，再用量纲/极限/数量级校验后才写进 spec。公式证据引用写 `equation_id`（如 `eq2.3`）。

   **引文核验（普通流程也强制）**：写进 spec 的每条 `evidence.quote` 必须能在 `literature/<doc_id>/text.txt` 中逐字找到（用 `grep`/`Select-String` 检索同一句），并记录 `section_id` 与 `sentence_id`。找不到就改成 `assumed` 并写依据，不能改写引文；`bma_model_validate` 只检查 quote 非空，不检查真伪，写完 spec 后再用 `bma_evidence_check` 复核（步骤 6）。
2.5 **文献图目标**：从图清单挑出与模型可观测量对应的必复现 panel（时间过程/剂量响应/空间剖面/相图），写清图号、条件、模型输出、判据（digitized 点的 RMSE/相对误差/R²，或定性方向/排序/峰值时间）。示意图/方法图可标“不复现”并说明。
3. **知识匹配**：`bma_kb_search`（中英文均可）→ `bma_kb_get`。把 archetype 的 spec_template 当作结构起点，但参数值必须替换成文献值/assumed，并补 evidence。
4. **机制假设**：≥2 个候选（如"直接抑制"vs"间接抑制"），写出可证伪预测；选最简单者先建模。
5. **写规格**：`<run_dir>/models/<name>/spec.json`；先读 `references/model-spec.md`（ODE/速率/证据/常见错误）与 `references/model-spec-kinds.md`（DDE/BVP/DAE/PDE），再按其中的骨架写。
6. **校验**：`bma_model_validate` 直到 `valid=true`；`spec_path` 用上一步的路径。`valid=true` 后必须读 warnings：`BMA_SPEC_WARN_NO_EVIDENCE`、`BMA_SPEC_WARN_NO_BOUNDS`、`BMA_SPEC_WARN_UNIT_CHECK_FAILED`、`BMA_SPEC_WARN_COUPLED_UNREGISTERED`、`BMA_SPEC_WARN_NO_ASSUMPTIONS` 等要么修掉，要么在报告/局限中逐条说明；不能只看 valid。然后调 `bma_evidence_check(spec_path, run_dir)`：measured/estimated 的 quote 必须 verified；`not_found`/`too_short` 回 `text.txt` 逐字改正，或改成 `assumed` 并写依据。
6.5 **求解器前置门（A2/A3）**：在写任何自写 Newton/Picard/时间步/参数延拓/自建 FEM 循环之前，先跑两个一次性校验：A2 用 `eps=1e-8*max(1,norm(u))`、`du=randn` 检查 `||R(u+eps*du)-R(u)-eps*J*du||/||R(u+eps*du)|| < 1e-8`（>1e-5 判失败；1e-8~1e-5 换解析 J/中心差分复测）；A3 用 `||R(u)||/scale`（`||F||` 或 `||K||*||u_ref||`）验收，钳位后重算残差，`<=1e-6` 才接受。两项写入 `artifacts/solver_preflight.json`。预检失败时不要写循环、不要扫描/拟合，先修装配/边界/符号/权重。
   **自建 FEM/PDE 的额外自检**：动手前先 `bma_kb_search` 读 `matlab_pde_toolbox_pitfalls` 与 `numerical_convergence_checklist`；至少做无源检验、反应体积、方向检验、归一化残差、解析极限/网格收敛。任一项失败先修装配/边界，不要继续拟合。
7. **结构分析**：`bma_model_analyze`（仅 ODE/MOL：守恒律、稳态/稳定性、量纲）。默认会对高维/高非线性模型跳过符号稳态，返回 `symbolic_skipped=true`、`analysis_mode="numeric_fallback"`；这是正常降级，用数值守恒零空间 + 多起点数值稳态 + 数值 Jacobian。若仍不可行，用 `bma_gate_waive` 记录 G6 reason/substitute/evidence，不要卡死。2D/3D 原生 PDE 不做状态向量符号分析，改用 `bma_pde_simulate` 的 probes/field_stats 与稳态。
8. **仿真**：先判断空间维度。1D/需要 fit/identifiability → `bma_model_simulate`；真正的 2D/3D/非规则几何、需要场分布且 PDE Toolbox 已授权 → `bma_pde_simulate`（直接 `createpde`→`generateMesh`→`solvepde`，不转 ODE）。**DDE/BVP/DAE**：常量延迟 `kind:"dde"`（`dde23`），状态依赖延迟 `ddesd`（`delays[].expression`），中性型 `ddensd`（`dde_mode:"neutral"` + `delay_deriv`，`time.start` 大于最大延迟）；边值问题 `kind:"bvp"`（`bvp4c`，`domain`+`bc`）；全隐式 DAE `kind:"dae"`（`dae.residuals`+`decic/ode15i`），线性隐式 DAE 也可用 `options_json:{"mass_matrix":[[...]]}`（`ode15s` Mass）。DDE/BVP 可做仿真目标 fit/identifiability，但无解析灵敏度；DDE 可 codegen。**系统辨识/符号解/随机**用 `bma_advanced_solve`（`method=system_id|symbolic|sde|ssa`；`ssa` 是精确 Gillespie，`sde` 是 Euler-Maruyama）。**`max_dof`/`max_seconds`/`mesh.hmax` 只属于原生 `bma_pde_simulate`**；超预算先增大 `mesh.hmax` 或降维，不要盲目重跑。原生 PDE 的几何/边界（2D `edge`、3D `face`；`dirichlet`/`neumann`/`robin`）、probes/field_stats 细节见 `references/model-spec-kinds.md`；1D MOL 的 `neumann` 只支持零通量。参数扫描/敲除/条件对比用 `bma_model_simulate_cases`（`cases_json`），不要为每组参数新建 run。**仿真条件要对齐步骤 2.5 的文献图 panel**（时间窗/剂量/空间范围/单位），在 `<run_dir>/figures/reproduction/` 生成相同坐标/图例的对照图；不能只用通用模拟图。**相图/极限环的轴范围必须来自数值轨迹包围盒**（`bma.plot.phaseLimits`、绘图末尾 `axis padded`，或 min/max×1.04；不要手写 `axis([...])`），不得照搬文献示意图的刻度——示意图常 not to scale，照搬会把闭合环切成两条开口弧；完整闭合环必须在框内，需要同轴对照时另画一张并注明“轴与文献一致，可能截断轨迹”。**经典形式优先**：2D 振荡/极限环给相平面并画出后段闭合环（2 状态模型自动附带 phase，或 `options_json:{"plots":["phase"]}`）；剂量响应给响应曲线；双稳/开关给相图与稳态；酶动力学给 v-S/抑制曲线；时空 PDE 给场快照。对照文献的定性/定量行为；不符则回到步骤 4/5。

   **多场景一律走 `bma_model_simulate_cases`**（参数扫描、剂量-响应、敲除对照）：场景在**同一个 MATLAB 进程内并行**（`options.parallel` 默认 `auto`，上限 8 worker；显式给数字则按核数放行），一次调用吃满多核，省掉 N 个进程的冷启动与 1.5–3 GB/进程内存。实测 8 个 1.2 s 场景：10.1 s → 2.9 s（3.5×）。不要用循环调用 `bma_model_simulate` 做扫描；单场景 <1 s 时并行收益会降到 ~2×。
8.5 **数据门（拟合前，强制）**：核对 CSV 的 `time` 与 spec `time.unit`；不同就在 `bma_model_fit` 的 `options_json.time_unit` 里声明 CSV 单位（工具会换算到 `spec.time.unit`），不给则视为同一单位；核对每个观测列与 `outputs[].unit` 一致；检查时间单调、NaN/重复点/权重；把数据来源（measured/digitized/synthetic）登记到 `<run_dir>/artifacts/data_manifest.json`。digitized 数据不得在报告里称为独立验证。
9. **参数**：文献值优先 → `bma_model_fit`（`data_csv` + `output_map_json`）；记录 CI。拟合用于状态向量模型（ODE/MOL 及 DDE/BVP/DAE）；2D/3D 原生 PDE 不能直接拟合，需降维或明确不估计。
10. **可辨识性/敏感性**：`bma_model_identifiability`、`bma_model_sensitivity`；不可辨识组合写入局限。
11. **验证**：`bma_model_validate_fit`（交叉验证+残差）；竞争结构用 `bma_model_selection`。报告必须标注验证强度：① 校准/复现（同一数据）② 留出条件预测 ③ 独立数据验证；只有①时不得写“已验证”。
12. **交付**：`bma_report_build`、可选 `bma_codegen`（含 SimBiology 导出）、`present` 报告与图。报告必须有“文献图复现”矩阵（panel → 条件/输出 → 原图/复现图 → 判据/状态/局限）；原图与复现图用 `extra_sections_json` 的 Markdown 图片并排嵌入。若图/数据在 run_dir 外（例如 MATLAB 批处理只能写外部目录），先 `bma_artifact_import` 导入 `artifacts/`；报告会内嵌图片并列出 warnings。质量门豁免会渲染到报告“质量门与豁免”一节。**相图交付自检（硬规则）**：每张相图/极限环图先用 `read_image`（或 `present`）打开，确认闭合环首尾相接、不贴边/不出框；把数据包围盒与闭合间隙写入 `artifacts/phase_bbox.json`；被切就回步骤 8 重算轴，不能只在报告里解释。
13. **收尾任务列表**：在给出最终答复前，最后一次 `todo_write` 把所有项设为 `completed`（未执行/阻塞项注明原因或删除），确认工具返回 `0 pending, 0 in progress`；任务列表还显示未完成时不得结束。

## 完成定义与求助

- 交付前按本 skill 目录的 `references/definition-of-done.md` 的 DoD 逐条打勾；跳过的门必须 `bma_gate_waive` 留痕。
- 需要用户决策时用 `ask_user_question`，一次给选项/默认/影响；能用证据解决的事不要问。
- 工具报错或结果异常先查该文件的失败决策表，再查 `matlab-modeling-troubleshooting`。

## 模型规格写法

完整 schema、ODE 骨架、速率定律、代数变量/单位/证据、常见错误与提交前自检见本 skill 目录的 `references/model-spec.md`；DDE/BVP/DAE/PDE 的字段与示例见 `references/model-spec-kinds.md`。写/改 spec 前先读；validate 报错时按 model-spec.md §7 修。

## 证据表模板（写入报告）

| 参数 | 值 | 单位 | 证据类型 | 来源 | 备注 |
|---|---|---|---|---|---|
| Km | 12.5 | µM | measured | Results, "Km = 12.5 µM" | Fig.2 拟合 |
| kcat | 4.8 | 1/s | measured | Results | 25 °C |
| kdeg | 0.02 | 1/min | assumed | — | 未报道，按典型值取 |
