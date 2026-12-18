# 工具参考（bma_* ↔ MATLAB RPC）

DSH agent 通过 26 个工具调用 MATLAB（25 个 `bma_*` + `matlab_status`）。工具参数中的复杂结构用 JSON 字符串（`*_json`）传递；`work_dir` 默认会话工作目录。所有工具都声明了自带超时（30s–40min）。

## 文件式 JSON-RPC 协议（bridge ↔ MATLAB）

- 目录：`<work_dir>/.bma/server/{state.json,inbox,outbox,claims,done,server.lock}`
- 请求：`{schema:"bma.rpc.v1", id, token, method, params, work_dir, run_dir?, timeout_s}`
- 响应：`{schema,id,ok:true,elapsed_ms,result}` 或 `{ok:false,error:{code,message,details,stack}}`
- 无网络端口；MATLAB 服务由 bridge 自动启动（`matlab -batch "…bma.server.start(...)"`），单线程串行处理。
- 错误码：`BMA_SPEC_INVALID`、`BMA_UNIT_UNKNOWN`、`BMA_RATE_INVALID`、`BMA_UNKNOWN_ID`、`BMA_NOT_IMPLEMENTED`、`BMA_TIMEOUT`、`BMA_SERVER_ABSENT`、`BMA_SERVER_EXITED`、`BMA_AUTH`、`BMA_INTERNAL`、`BMA_WORKSPACE_ESCAPE`；盲建模另加 `BMA_SEALED`、`BMA_NOT_STARTED`、`BMA_ALREADY_STARTED`、`BMA_ABSTRACT_NOT_FOUND`、`BMA_REFERENCE_UNKNOWN`、`BMA_NOTE_INVALID`、`BMA_QUOTE_NOT_FOUND`、`BMA_STOP_BLOCKED`、`BMA_MODEL_UNCHANGED`、`BMA_MODEL_INVALID`、`BMA_NOT_FROZEN`、`BMA_NOT_REVEALED`、`BMA_COMPARE_INVALID`；BL-1..BL-4 门另加 `BMA_AMBIGUITY_MISSING/OPEN`、`BMA_COUPLED_MISSING`、`BMA_EQUIVALENCE_MISSING`、`BMA_IDENTIFIABILITY_MISSING/OPEN`、`BMA_ISSUE_INVALID`、`BMA_LARGE_UNFRAMED`、`BMA_SCOPE_INVALID`。

## 工具一览

| # | 工具 | MATLAB 方法 | 作用 | 关键参数 | 返回要点 |
|---|---|---|---|---|---|
| 1 | `matlab_status` | `server.info`（control + worker） | 启停/健康检查 MATLAB 后端 | `work_dir?` | 版本、授权工具箱、control/worker pid、busy/queue/last_timeout、workspace_writable |
| 2 | `bma_kb_search` | `kb.search` | 检索知识库（13 archetype + 14 principle） | `query, tags?, limit?` | hits: id/type/name/summary/score/path |
| 3 | `bma_kb_get` | `kb.get` | 取完整条目（方程/假设/典型范围/spec_template/文献） | `id` | 条目全文（截断） |
| 4 | `bma_literature_ingest` | `literature.ingest` | 解析 PDF/DOCX/TXT/MD/HTML → 章节/数值事实/表格 | `path, run_dir?` | 章节目录、数值候选（值+单位+quote）、产物路径 |
| 5 | `bma_model_validate` | `spec.validate` | 模型规格质量门 | `spec_path` 或 `spec_json`, `run_dir?` | valid、errors(code/path/message/hint)、normalized spec 路径 |
| 6 | `bma_model_analyze` | `model.analyze` | 守恒律/稳态/稳定性/量纲 | `spec_path, options_json?, run_dir?`（options: substitute_guards/symbolic=auto\|on\|off/symbolic_max_states/symbolic_max_score/numeric_budget_seconds/multistart） | conservation_laws、steady_states（稳定性/特征值）、symbolic_skipped/reason、analysis_mode、guard_substitution、analysis_path |
| 7 | `bma_model_simulate` | `model.simulate` | ODE/MOL 仿真；2D 原生 spec 自动路由 PDE Toolbox | `spec_path, options_json?, run_dir?`（options: time_end/n/solver/mass_matrix/plots/phase_x,y,z/initial_overrides/param_overrides/rtol/atol/oscillation） | states+outputs 时间序列 CSV、outputs_final、图 `timeseries_<sim_id>.png`、`figure_layouts`/`figure_layout_warnings`、warnings |
| 8 | `bma_pde_simulate` | `pde.simulate` | 原生 2D/3D PDE（PDE Toolbox 或显式 stencil；不转 ODE） | `spec_path, options_json?, run_dir?`（options: steady/n/time_end/max_dof/max_seconds/mesh/probes/solver/grid；硬预算用 scripts/pde_watchdog.ps1） | mesh nodes/elements、probes、field_stats、PDE CSV/PNG、`budget`/`diagnostics`/`plan`、预算/警告 |
| 9 | `bma_model_simulate_cases` | `model.simulate_cases` | 情景/参数扫描对比 | `spec_path, cases_json, run_dir?` | 每 case 摘要 + `comparison_figure`（cases_<id>.png）|
| 10 | `bma_model_fit` | `fit.estimate` | 参数估计（多起点有界最小二乘） | `spec_path, data_csv, output_map_json, options_json?, run_dir?`（options: params_to_fit/multistart/max_iter/weights/param_bounds/time_unit/parallel） | 参数值±CI、R²/RMSE/AICc/BIC、预测/残差 CSV、fit 路径、`data`（时间单位换算 provenance） |
| 11 | `bma_model_identifiability` | `fit.identifiability` | 结构/实用可辨识性、相关矩阵、剖面似然 | `spec_path, data_csv?, output_map_json?, options_json?` | 秩/相关/条件数/不可辨识组合 |
| 12 | `bma_model_sensitivity` | `fit.sensitivity` | 局部弹性 + Sobol 一阶/总效应 | `spec_path, params_json?, outputs_json?, method?, options_json?`（method 默认 local；options: sobol_n/force/budget_seconds/max_seconds/seed） | 排序表、图、budget/skipped/partial/cancelled |
| 13 | `bma_model_selection` | `validate.model_selection` | 竞争模型 AICc 比较 | `candidates_json, data_csv, output_map_json` | 比较表、AICc 权重、最佳模型 |
| 14 | `bma_model_validate_fit` | `validate.cross_validation` | k 折交叉验证 + 残差诊断 | `spec_path, data_csv, output_map_json, k?` | 每折 train/test 指标、诊断、图 |
| 15 | `bma_report_build` | `report.build` | 生成最终报告 | `spec_path, title, fit_result_path?, analysis_path?, references_json?, extra_sections_json?`（JSON 数组或 .json/.md 文件路径） | report.html/md、model_card（含 gates）、图（内嵌 base64）、warnings |
| 16 | `bma_codegen` | `codegen.model` | 导出独立 MATLAB 代码/SimBiology | `spec_path, simbiology?, run_dir?` | .m 文件、model card、可选 .sbproj |
| 17 | `bma_cancel` | `server.cancel`（桥接实现） | 取消当前重任务/恢复 heavy worker | `work_dir?, hard?, grace_seconds?` | worker/control 的 cancelled/killed/restarts_on_next_call/method、health（busy/queue/timeout） |
| 18 | `bma_artifact_import` | `run.import_artifact` | 把 run_dir 外产物导入 `artifacts/` 并登记 SHA-256 | `source_path, run_dir?, name?, kind?, recursive?` | imported、artifacts、artifacts.json、warnings |
| 19 | `bma_gate_waive` | `run.waive_gate` | 显式记录质量门豁免 | `gate, reason, substitute?, evidence?, run_dir?` | gates.json、count、duplicate |
| 20 | `bma_advanced_solve` | `advanced.solve` | 系统辨识/符号解/SDE/SSA | `method, problem_json/equations...` | 方法结果、路径、warnings |
| 21 | `bma_blind_start` | `blind.start` | 封印主文献：只抽摘要 + 建全部参考文献清单；BL-5 摘要/PDF 回退 | `primary_path, abstract_path?, references_dir?, references_json?, from_primary?, min_rounds?, min_small_rounds?, min_large_rounds?, budget_seconds?, max_references?, min_equivalence_modules?, doi?, abstract_fallback?, network_timeout?, vocabulary_json?, force?, run_dir?` | 摘要全文+source/DOI、BL-1/2 扫描预览、清单/coverage、协议/摘要路径；正文不落盘 |
| 22 | `bma_blind_note` | `blind.note` | 逐篇参考文献笔记 + 逐字 quote 核验 | `run_dir, reference_id, note_json` | verification（quotes found/checked、text path）、coverage、remaining_ids |
| 23 | `bma_blind_check` | `blind.check` | 盲建模台账：goal（含 ambiguities）/ coupled_species / equivalence / identifiability / references / nested round / freeze / stop | `run_dir, action, goal_json?/coupled_species_json?/equivalence_json?/actions_json?/round_json?/models_json?/references_dir?/references_json?/from_primary?/verdict?/note?`（round_json.scope=small\|large） | BL-1..BL-4 门状态、coverage、small/large/attempts 计数、issues、can_stop+reasons、freeze/stop 结果、summary_path |
| 24 | `bma_blind_reveal` | `blind.reveal` | stop 后解封主文献 + 8 维模型对照 | `run_dir, action`（reveal / compare）, `comparison_json?, reason?` | 全文 doc/路径（reveal）；model_comparison.md/json（compare） |
| 25 | `bma_evidence_check` | `evidence.check` | 核验 evidence quote 是否在 run 的 `text.txt` 中逐字出现 | `spec_path, run_dir` | checked/verified/missing/skipped/invalid、逐条 status/doc_id/text_path/suggestion |
| 26 | `bma_literature_equations` | `literature.equations` | 公式层不可信时按页分类并把公式区域渲染成高 DPI 裁图（供 `read_image` 转录）；盲建中拒绝受封印主文献 PDF | `path, doc_id?, run_dir?, pages?, dpi?, max_crops?, max_pages?, scan_crops?` | verdicts（clean/mojibake/structure_loss/two_column/scanned）、broken、裁图清单（id/page/bbox/pixels/text_guess）、`math_report.json`/`math_manifest.json`/`equations.md` 路径；被封时 `BMA_SEALED` |

## 其他 RPC 方法（内部/开发）

| 方法 | 用途 |
|---|---|
| `server.ping` / `server.stop` | 健康检查 / 优雅停止 |
| `test.run {filter}` | 运行 `matlab/tests/run_all_tests.m` 指定测试 |
| `dev.eval {code}` | 在常驻 MATLAB 工作区执行代码并返回 `evalc` 输出（仅开发自测） |
| `run.init {name?}` / `run.list` / `run.info` | 运行目录管理 |
| `fit.profile` | 单参数剖面似然 |
| `model.build {spec}` | 构建 ODE 模型并落盘 |
| `pde.simulate {spec, options}` | 原生 PDE Toolbox 2D/3D 求解（bma_pde_simulate 的底层方法） |
| `validate.residuals {fit_result_path}` | 残差诊断 |

## bma.modelSpec.v1 速查

- 顶层：`schema_version, name, title, kind:"ode"|"pde"|"dde"|"bvp"|"dae", time{unit,start,end,n}, variables[], parameters[], reactions[], outputs[], assumptions[], datasets[], metadata`
- 变量：`{id, name, unit, initial:{value|param|expression}}`；参数：`{id, name, unit, value:{value}, estimate, bounds?, evidence?}`
- 反应：`{id, stoichiometry:{species:系数}, rate:{kind, parameters, species, mode?, expression?}}`
- 速率 kind：`mass_action` / `michaelis_menten`（含 inhibitor）/ `hill`（activation|repression）/ `constant` / `expression` / `matlab`（自定义函数：`{function, file?, arguments, unit}`；unit 为声明值）
- 输出：`{id, name, unit, expression}`；PDE 额外支持 `C[i]` / `max(C)` / `min(C)` / `mean(C)` / `mean_over_domain(C)` / `integral(C)`
- PDE（0.7.0）：`pde:{dim:1, domain:{geometry:slab|cylinder|sphere, extent:{value,unit}, grid:{type:"uniform",n}, approximation,zones?}, diffusion:[{species,coeff}], bc:[x0,x1], discretization?}`；`x0` 左/深层、`x1` 右/体相；`De` 单位 length²/time
- 原生 PDE（0.8.0，`bma_pde_simulate`）：`pde:{dim:2|3, solver:"toolbox", domain:{geometry:rectangle|circle|polygon|box|stl, size|radius|points|file, mesh:{hmax,hgrad}}, diffusion, bc:[{edge|face,type,value|flux}], probes:[{id,species,x,y,z?}]}`；预算 `options_json.max_dof/max_seconds`
- 证据：`evidence:[{type: measured|estimated|assumed|fitted, quote, section_id?, source?, note?}]`

完整契约见 `docs/DESIGN.md` §3；ODE 写法与常见错误见 `bridge/skills/bio-modeling-workflow/references/model-spec.md`，DDE/BVP/DAE/PDE 见同目录的 `model-spec-kinds.md`。


## 0.3.0 补充约定（issue 升级）

- **代数变量**：`variables[]` 可写 `{"id":"Km","kind":"algebraic","unit":"uM","expression":"(kr+kcat)/kf"}`；只允许在 `expression` 速率与 outputs 中使用，编译期展开，不进入状态向量/守恒律。
- **signed 变量**：热力学量（ΔG 等）写 `"signed": true`，可负、不触发负浓度告警。
- **Sobol**：默认只做局部敏感性；需要 Sobol 时显式 `method:"sobol"` 并先看 `sobol_n`/预算；返回 `skipped=true` 时按 `suggestion` 缩小模型或 `options.force=true`。
- **单位**：新增 J/kJ/kJ·mol⁻¹/W/W·kg⁻¹/mmHg/Pa/mmol·kg⁻¹ 等；`mmol/kg` 与 `mM` 分属 molality/concentration，不能直接互换（1 kg≈1 L 仅作近似，需在 assumptions 中声明）。
- **报告**：`extra_sections_json` 支持 `{title, markdown}` 和文件路径，正文会完整渲染。


## 0.4.0 文献引用（ISS-12）

- `bma_literature_ingest` 返回 `sentence_count/sentences_path/figure_count/figures_path`；每个 number 带 `sentence_id`（形如 `s3#s7`），可直接引用。
- 图的 `rel_path` 相对 `work_dir`，`figures.json` 含 width/height/page/caption/bytes/filter；图注为 best-effort。
- 纯矢量/JPX/CCITT/扫描 PDF 无位图可抽：返回 0 图 + warning。需要栅格化时安装外部渲染器（PyMuPDF/PDFBox/Ghostscript）后再处理。


## 0.5.0 稳定性、报告图片与质量门豁免

- **`matlab_status` 健康字段**：`server_alive`、`busy`、`current_call`、`busy_ms`、`queue_depth`、`last_timeout`、`last_error`、`restarts`、`workspace_writable`。忙碌时返回快照而不是排队等 `server.info`。
- **超时策略**：`BMA_TIMEOUT` 会重启 MATLAB 服务且**不自动重试**；返回的 `details` 含 `restarted/retried/timeout_ms`。重复等待同类调用不再是默认行为。
- **`bma_cancel`**：先写 `cancel.flag`，默认 `grace_seconds=3`；仍在跑则杀进程并重启，返回 `cancelled/restarted/method/health`。
- **`bma_model_analyze` 降级**：状态数 > `symbolic_max_states`（默认 6）或静态非线性 score > `symbolic_max_score`（默认 12）时跳过 `solve/vpasolve`，返回 `symbolic_skipped=true`、`symbolic.reason`、`analysis_mode="numeric_fallback"`；数值多起点受 `numeric_budget_seconds`（默认 120 s）限制。
- **`bma_report_build`**：`extra_sections_json` 接受 `.json`/`.md` 文件路径；Markdown `![alt](path)` 渲染为 `<img>` 并内嵌 base64；run_dir 外本地图片复制进 `report/figures`；缺失/远程/不支持图片进入 `warnings`。报告新增“4B. 质量门与豁免（显式记录）”章节。
- **`bma_artifact_import`**：把外部 `.mat/.png/.csv` 等复制到 `<run_dir>/artifacts/`，写 `artifacts.json`（name/kind/rel_path/bytes/sha256）；报告自动扫描 `artifacts/` 图片。
- **`bma_gate_waive`**：写 `<run_dir>/gates.json`，报告与 model card 显示 `gate/reason/substitute/evidence/recorded_at`。
- **双栏 PDF**：`literature_ingest` 新增 `section_confidence`（high/medium/low）、`low_confidence_sections`、`low_confidence_ratio`；分节不可靠时 warnings 明确提示回 `text.txt` 核对，句级 `sentence_id` 仍可用。
- **KB 新条目**：`matlab_pde_toolbox_pitfalls`（8 类 PDE 静默陷阱 + 自检）与 `numerical_convergence_checklist`（收敛≠正确）。

## 0.6.0 control + heavy worker（彻底修复单线程卡死）

- **两进程**：`matlab_status` 并行启动/检查 `<work_dir>/.bma/server`（control）与 `<work_dir>/.bma/worker/server`（heavy worker）。control 负责 `server.*`、`kb.*`、`run.*`、`spec.validate`、`model.build`；worker 负责 `literature.ingest`、`model.analyze/simulate(_cases)`、`fit.*`、`validate.*`、`report.build`、`codegen.model`、`simbiology.export`。
- **隔离**：worker 卡在不可中断 builtin 时，control 仍能回答 `matlab_status`/`bma_cancel`；`bma_cancel(hard=true)` 默认只杀 busy worker，下一次重调用惰性启动，control 不受影响。两个进程使用各自的 pref/temp/home（worker 在 `.tmp/worker-server/`）。
- **状态**：`matlab_status` 返回 `- worker: idle|BUSY pid=...` 与 `- worker server: ...`；`state.json` 增加 `server_subdir/last_method`。worker 首次启动与 control 并行，约 20–120 s。
- **超时**：worker 超时仍返回 `BMA_TIMEOUT` 且不自动重试；只杀当前 worker，下一次重调用惰性启动。连续超时说明任务本身不可行，缩小 multistart/time_end 或记录降级。
- **测试**：`bridge/test/worker-isolation.test.mjs` 证明 control 在 worker 阻塞时 138 ms 响应、`bma_model_analyze` 实际走 worker、cancel 只杀 worker 且 replacement 惰性启动。

## 0.7.0 PDE / MOL

- `kind:"pde"` 通过 `bma_model_validate`；`bma_model_build`/`bma_model_simulate`/`bma_model_fit` 等工具面不变（编译期展开为节点 ODE）。
- 支持 1D `slab`/`cylinder`/`sphere`、uniform 网格、各向同性标量扩散、Dirichlet/零通量 Neumann；`De` 单位按 length²/time 转换到 extent/time 单位。
- `outputs` 用 `C[i]`、`max(C)`、`min(C)`、`mean(C)`、`mean_over_domain(C)`、`integral(C)`；`argmax(C)` 不支持。
- `initial:{param:"p0"}` / `initial:{expression:"p0*2"}`（Gap A）已支持；`validate` 会检查参数存在。
- 报告增加“2B. PDE 离散与边界条件”；model card 增加 `pde` 元数据（geometry/n/dx/faces/expander_version/sha256）；codegen 生成 `_ode.m` + `<name>_pde.m` 元数据。
- 限制：2D、非结构网格、自由边界、对流/变张量扩散、DAE+PDE 不在 v1。

## 0.8.0 原生 PDE Toolbox

- `bma_pde_simulate`：`kind:"pde"` + `pde.dim=2|3` + `pde.solver="toolbox"`，直接 PDE Toolbox，不转 ODE。2D 几何 `rectangle`/`circle`/`polygon`；3D `box`/`stl`。
- **0.14.0 硬化**：① 源项保护——非线性求解器给出的负试探状态在求速率前钳位到 0（计数 `res.diagnostics.clamped_states`）；初始化 all-NaN 探针调用原样透传；有限状态下出现非有限源项则报 `bma:pdeToolbox:nonfiniteSource`（不静默置 0）。Monod 类模型此前会因 `u=-K_M` 极点返回 NaN 而**永久挂起**；② `max_seconds` 仍是**事后告警**：`solvepde` 没有回调、`setInitialConditions` 也不能注入节点场（只接受标量/长度 N 的向量），进程内无法中断——`res.budget` 显式标注 `advisory=true, interruptible=false`；硬预算请用 `scripts/pde_watchdog.ps1`（子进程 + `taskkill /T /F`，返回 `{status, elapsed_s, result_mat, log}`）；③ `steady:true` 改为椭圆（`d=0`）直接求解，不再抛物推进。
- 校验：`bma_model_validate` 对 `pde.dim>=2` 自动路由到原生校验（不再要求 MOL 1D）。
- 网格：`pde.mesh.hmax/hgrad`；预算：`options_json.max_dof`/`max_seconds`（0.14.0 起 `res.budget` 如实标注 advisory，硬预算见 `scripts/pde_watchdog.ps1`）；超 `max_dof` 明确拒绝。
- 边界：2D `edge`、3D `face`，编号或 `"all"`；支持 `dirichlet{value}`、`neumann{flux}`（含非零通量）、`robin{q,g}`；flux/q/g 可是有限标量、参数 id 或按物种的 N 维向量。1D MOL 展开仍只支持零通量 Neumann。
- 输出：`pde.probes`（最近节点时间序列）、`field_stats`（max/min/mean/integral）、CSV/PNG；返回 `stats.nodes/elements/elapsed_s`。
- 决策：1D / 需要 fit/identifiability/analyze → MOL；真正 2D/3D / 不规则几何 / 场输出且预算允许 → 原生 PDE。原生结果不能直接拟合。

## 0.8.3 后端空闲自动回收

- 每个 work_dir 的 control/worker 对在最后一次 `bma_*` 调用后默认空闲 **300 s** 自动 `stop()`；可用环境变量 `BMA_IDLE_SHUTDOWN_SECONDS` 调整（上限 3600，0 关闭）。
- 自动关闭后下一次 `bma_*` 调用会惰性重启（约 20–120 s）；这是正常资源回收，不要手动 `taskkill` MATLAB。
- DSH 插件 dispose/退出时也会停止所有已知后端。
- `matlab_status` 的 `server/worker not running` 在空闲回收后出现属正常，下一次调用会重启。

## 0.8.4 文献图复现

- `bma_literature_ingest` 的 `figures/figures.json` 是图清单；G1 读图注并登记 panel；G2.5 定必复现 panel 与判据。
- G7 仿真对齐文献条件，图放 `<run_dir>/figures/reproduction/`；G9 用 `bma_report_build` 的 `extra_sections_json` Markdown 图片并排嵌入原图/复现图。
- 报告矩阵逐 panel 给状态 `quantitative|qualitative|not_reproduced`；没有 digitized 数据只能标 qualitative；失败 panel 也列。

## 0.8.5 report 图片去重与宽度

- `bma_report_build` 不再回扫 `report/figures` 的输出副本；extra section 已引用的图片按源路径 + 内容 SHA-256 从 §11“图表”排除，同一图片即使换名/换目录也只出现一次。
- CSS 全局 `img{max-width:100%;height:auto;}`；Markdown 表格 `table-layout:fixed`，并排原图/复现图不会撑破页面。
- 旧报告需重新调用 `bma_report_build` 才会应用；回归测试 `matlab/tests/test_report_images.m`。

## 0.8.6 经典形式图

- `bma_model_simulate`：2 状态/2 输出模型自动生成 timeseries + phase；`options_json.plots:["phase"]` 只出相图，`phase_x`/`phase_y` 指定轴；3 状态以上可显式投影。
- `bma.plot.phase`：默认丢弃前 40% 瞬态，尾部最后一个平均穿越周期用粗蓝线标为极限环；检测不到周期时标“后段轨迹”，不硬说极限环。
- 经典形式：极限环→相图；剂量响应→剂量-响应曲线；双稳→相图/稳态；酶→v-S/抑制曲线；时空 PDE→场快照；不要只用时间序列替代。
- 0.8.5 report 去重仍生效：同一张图只出现一次。

## 0.9.0 扩展求解

- **DDE**：`kind:"dde"`，顶层 `delays:[{id,lag,unit}]`；速率表达式 `delay(S,tau)`；`bma_model_simulate` 使用 `dde23`。延迟单位必须等于 `time.unit`（v1 不做换算），只支持 expression 速率；DDE 不支持 analyze/fit/codegen。
- **BVP**：`kind:"bvp"`，`domain:{x0,x1,n}`，`bc:[{side:"left"|"right",expression}]`；`bma_model_simulate` 使用 `bvp4c`，BC 数必须等于变量数。
- **DAE**：ODE 规格 + `bma_model_simulate` 的 `options.mass_matrix`（N×N），使用 `ode15s` 的 `Mass/MassSingular`；奇异矩阵需一致初值。
- **bma_advanced_solve**（第 20 个工具，heavy worker）：
  - `system_id`：`problem_json` 提供 `data_csv/time_column/output_column/input_columns/model(tfest|ssest|arx)/order`；
  - `symbolic`：`equations/variables/conditions` 交给 `dsolve`；
  - `sde`：`variables/parameters/drift/diffusion/time_end/n/paths`，Euler-Maruyama。
- 高级 PDE（任意 CAD、各向异性/非线性、PDE 特征值）仍不支持；DAE 是常质量矩阵线性隐式形式。

## 0.10.0 DDE/BVP/DAE 增强

- **DDE**：`dde_mode:"constant"|"state_dependent"|"neutral"`；常量 `dde23`，状态依赖 `ddesd`（`delays[].expression`），中性型 `ddensd`（`delay_deriv(S,tau)`；`time.start` > 最大延迟）。DDE 可 fit/identifiability（仿真目标、有限差分）并 codegen（dde23/ddesd/ddensd）。
- **BVP**：一维 `kind:"bvp"` 可 fit/identifiability；观测为空间剖面（`res.outputs` 优先）。
- **DAE**：`kind:"dae"`，`dae.residuals`（导数写 `xdot`）+ `dae.initial_derivative`；`decic` + `ode15i`。质量矩阵 DAE 的 fit 用 `options.mass_matrix`。
- **bma_advanced_solve**：新增 `method:"ssa"`（精确 Gillespie direct method，表达式 propensity）；`sde` 仍是 Euler-Maruyama。
- 限制：`ode15i` 实际以 index-1 为主，任意高阶 DAE 需人工 index reduction；高级 PDE 不做。

## 0.11.0 NatRevMolCellBiol issues

- `bma_model_simulate`：`phase_x/phase_y` 可写 species id；`plots:["phase3d"]` + `phase_z`；返回值含 `oscillation`（period/amplitude/min/max/mean/oscillation_exists）。
- `bma_model_selection`：`options.candidate_seconds`，每候选状态写 `candidate_status`，部分结果 `model_selection.partial.json`。
- `bma_model_fit`：`timeGuard` 已实现；wall-clock 停止转 fmincon；`early_stop_r2`（默认 0.999，至少 4 起点）与 `early_stop_min_starts`；`multistart_diagnostics`；拟合图在各自 `fits/<id>/figures/`。
- `bma_model_simulate_cases`：`cases_summary.csv` 全量 summary；`n_cases`。
- `bma_model_identifiability`：接受 `options.param`（profile）与 `params_to_fit`。
- DDE：表达式延迟用过去时刻约定；常量表达式自动 dde23；DDE `units_check` 标 not applicable；DDE codegen 同步。
- PDF ingest：`figure_class`/`vector_only`/`rasterized`/`reason`；`text_chars/text_chars_total/truncated`；公式编号占位符告警。
- 无量纲模型：`time.unit="1"`；长 output name 放标题换行，轴用短 id/unit。

## 0.12.0 PyMuPDF PDF 插图

- `bma.io.extractPdfFigures`（以及 `bma_literature_ingest` 内部）默认使用 PyMuPDF：
  - 嵌入位图：`page.get_images` + `extract_image`；
  - 矢量图：`page.get_drawings` 聚类为 figure-sized bbox，按 `dpi` 渲染为 `kind=vector_render` PNG；
  - 返回 `figure_class=bitmap|vector|vector_or_mask|mixed`、`vector_only`、`rasterized`、`reason`、`renderer=pymupdf`；
  - `figure_class=vector` 且无 figure cluster 时 `rasterized=false, reason=no_figure_region`；`render_pages=true` 可整页渲染；
  - PyMuPDF 不可用 → 纯 MATLAB 位图解析器回退并 warning。
- 环境：DSH 自带 Python 运行时含 PyMuPDF；MATLAB 通过 `pyenv`/`DSH_PYTHON`/`BMA_PYTHON`/DSH runtime 路径查找解释器。
- 测试：`test_io_figures` 的 `vector_figure.pdf` 产出 890×723 `vector_render`。

## 0.15.0 BLIND-LIT 盲建模

四个新工具 + `blind.*` RPC 方法；完整数据模型/停止判据见 `docs/BLIND_PROTOCOL.md`。

- `bma_blind_start {primary_path, abstract_path?, references_dir?, references_json?, from_primary?, min_rounds=3, budget_seconds=0, max_references=300, force?, run_dir?}`
  - 只抽取并返回主文献**摘要**；写 `blind/primary_abstract.md`（唯一可读的主文献内容）。
  - 参考文献可来自目录（递归）、JSON 清单、或主文献 References 题录；目录/清单按规范路径 + SHA-256 排除主文献。
  - 写 run 级协议与**工作区级** `<work_dir>/.bma/blind/seals.json`；`bma_literature_ingest` 对封印主文献返回 `BMA_SEALED`（新建 run 也拦截）。
- `bma_blind_note {run_dir, reference_id, note_json}`
  - `note_json` 核心：`depth`、`claims[{kind,claim,quote,location}]`、`relevance{question_link,modeling_use}`；可选 parameters/title/year/venue/sections_read。
  - 抽取参考文献全文到 `blind/refs/<id>/text.txt`（SHA-256 缓存），逐条 quote 归一化比对；失败 `BMA_QUOTE_NOT_FOUND`。题录-only → `depth:"citation_only"` + `access_limited_reason`，status=`limited`。
  - 返回 verification（quotes_found/checked、text_path）、coverage（read/limited/pending/no_modeling）、remaining_ids。
- `bma_blind_check {run_dir, action}`
  - `status`：只读；返回 coverage、rounds、issues、can_stop + 未满足原因、下一步。
  - `goal`：`{question≥40, objective?, success_criteria[≥2], out_of_scope?}`。
  - `references`：追加 `references_dir` / `references` / `from_primary`，保留已有笔记与 id。
  - `round`：`{summary≥80, checks[≥3,{name,result,evidence}], issues[...], model_specs[...], elapsed_seconds?}`；新问题自动 `I<n>`；`fixed` 需 fix/fix_kind/evidence；`impossible` 需 reason/why_general/evidence；`over_budget` 需 budget 且 spent≥2×limit；`fix_kind=model` 必须有 hash 变化的 spec（且 spec 必须 validate 通过）。
  - `freeze`：`models[{name,spec_path,role}]`，逐 spec `bma.spec.validate`，记录版本与 SHA-256。
  - `stop`：强制判据（goal/coverage/rounds/no-open/closed 论证/frozen），写 `blind/blind_summary.md`；不满足返回 `BMA_STOP_BLOCKED` + 原因列表。
- `bma_blind_reveal {run_dir, action}`
  - `reveal`：仅 stop 通过 + 已冻结时解封；先写未封印状态（含工作区登记）再 ingest 全文；失败回滚。返回全文 doc/路径/图数。
  - `compare`：8 维（question/model_class/state_variables/mechanisms/parameters/assumptions/behavior/evidence_use）齐全，每维 `agent/paper/agreement/evidence/gap/follow_up`，顶层 `verdict/summary≥100/limitations?`；写 `blind/model_comparison.json|md`。
- 内部：`bma.util.sha256File`（JVM SHA-256；artifact import 复用）；`bma.io.ingest` 在读取前调用 `bma.blind.enforceSeal`。
- 诚实性边界：通用 `read`/`pwsh` 无法被工具层监控；协议要求 agent 声明未读取全文，报告局限中写明。

## 0.16.0 BLIND-LIT 回归硬化（BL-1…BL-6）

- **BL-1 `bma_blind_check action:"goal"` 增加 `ambiguities`**：扫描摘要的 function_of/delay/threshold/compartment/feedback；每条 = 逐字 quote + ≥2 候选解释（含判别实验）+ chosen/choice_reason + impact/status；`missing` 或高影响 `open` 阻塞 freeze/stop（`BMA_AMBIGUITY_MISSING/OPEN`）。
- **BL-2 耦合物种**：`action:"coupled_species"` 登记 AMP/PCr/Pi/ΔG_ATP/ΦΔG/Cr 的 definition/unit/basis/`combination_only`；`bma.spec.validate` 对 `variables[].kind="algebraic"` 的池物种未登记报 `BMA_COUPLED_MISSING`（新可选第三参数 `blind_coupled_species`）；blind freeze 把协议清单传给校验器。
- **BL-3 等价类**：`action:"equivalence"` 提交 `{module, variants[≥2], equivalence{max_rel_error≤1e-8,n_states,range}, selected, delta_aicc, choice_reason}`；ΔAICc≥8 必须选参数最少的写法；freeze 前至少 `min_equivalence_modules`（默认 1）个模块。
- **BL-4 可辨识性→动作**：`bma_model_identifiability` 在 `run_dir` 下自动写 `artifacts/identifiability_actions.json`（collinear pairs / null-space / status=open）；`action:"identifiability"` 用 `actions_json` 更新为 folded/reported_combination/accepted_limitation/not_applicable；`open>0` 或文件缺失阻塞 freeze/stop。
- **BL-5 抽取回退**：`bma_blind_start` 摘要链 `abstract_path → 本地 → DOI 元数据（Europe PMC → Crossref，重试一次）`；`readSourceText` 在 PDF 文本抽取失败/过短时自动 PyMuPDF 回退（`info.reader=pymupdf_text`）。真实 Mader 2003 双栏 PDF 实测：本地抽取失败，DOI 回退得到 1686 字符摘要（`abstract_source=doi_europepmc`）。
- **BL-6 impossible 模板**：新协议（`rules_version=0.16.0`）的 `impossible` 必填 `data_needed`（≥20 字）；`blind_summary.md` 问题台账写入“所需数据”。旧 0.15.x 协议缺省 `rules_version=0.15.0`，不追溯。
- 兼容性：`bma.modelSpec.v1` 不变；新增可选 `metadata.coupled_species`；旧工具名/必填参数/返回 `summary` 不变；`bma_blind_check` 仅新增 action 与可选参数。

## 0.17.0 BLIND-LIT 词表泛化

- `bma_blind_start` 新增 `vocabulary_json`：`{ambiguity_terms:[{id,label,phrases|pattern,impact,strict}], coupled_species:[{id,label,phrases|pattern,unit,impact,strict}], disable:[ids]}`。解析后的词表存入 `blind/protocol.json.vocabulary`；默认词表不再只覆盖 Mader 措辞。
- 默认触发词增加 `depends on`、`sigmoid\w*`、`saturat*`/`Michaelis`/`plateau`、`two-pool`、`hysteresis/history-dependent/memory`、`biphasic/non-monotonic/U-shaped`、`adaptation/adaptive`；默认耦合物种增加 NADH/NADPH/GSH/Ca/Mg（advisory）。
- `strict` 分级：只有 strict 检测项未登记才阻塞；`missing_strict` 与 `missing_advisory` 分列显示。默认 strict：function_of/delay/feedback、核心磷酸池 AMP/PCr/Pi/ΔG_ATP/ΦΔG；其余默认 advisory，可由 `vocabulary_json` 改为 strict。
- `bma.spec.validate` 去掉固定 `poolIds`：普通校验对浓度量纲 algebraic 物种只 warning `BMA_SPEC_WARN_COUPLED_UNREGISTERED`；blind freeze 传 `strict_coupled_pool=true` + `coupled_pool_ids` 才 error `BMA_COUPLED_MISSING`；通量型 algebraic（mM/s）不误判。
- 兼容：MINOR；旧 0.16 协议无 `missing_strict` 时按 `missing` 处理，保持原阻塞行为；`bma.modelSpec.v1` 不变。

## 0.18.0 证据核验

- 新增 `bma_evidence_check`（RPC `evidence.check`）：读 `<run_dir>/literature/<doc>/text.txt` 与 `<run_dir>/blind/refs/<id>/text.txt`，对 `parameters[].evidence[]` 与顶层 `evidence[]` 中 `type=measured|estimated` 的 quote 做逐字核验（空白/引号/连字符归一化）。
- 返回 `checked/verified/missing/skipped/invalid` 与逐条 `status`（`verified|not_found|too_short|invalid|skipped`）、`doc_id`、`text_path`、`suggestion`；`assumed`/`fitted` 跳过，不伪造核验结论。
- 不新增错误码；spec 无效时仍由 `bma_model_validate` 报 `BMA_SPEC_INVALID`/`BMA_EVIDENCE_INVALID`。兼容：MINOR，新增工具，旧工具名/参数/返回不变。

## 1.4.2 相图轴范围守卫（极限环不被裁剪）

- `bma.plot.phase` / `bma.plot.phase3d` 的轴范围改由数值轨迹包围盒决定（默认 4% 边距）；完整的极限环不会再因为手写 `axis([...])`/文献示意图刻度被切成两条开口弧。
- 新增 `bma.plot.phaseLimits(x, y, opts)`：返回 `xlim/ylim/axis/data_bbox/requested/expanded/note`。`opts.xlim/ylim` 是期望范围（如与文献同轴），若会切到轨迹则自动扩到数据包围盒并置 `expanded=true`；确实要局部放大时传 `opts.allow_clip=true`。
- `bma.plot.phase` 触发扩展时发 `bma:plot:axisExpanded` 警告；`phase3d` 同理（`zlim`）。
- 工作流/G9 硬规则：相图轴取数据包围盒，不照搬文献示意图刻度；同轴对照面板必须注明可能截断；交付前 `read_image` 自检闭环并把 bbox/闭合间隙写入 `artifacts/phase_bbox.json`。
- 回归：`matlab/tests/test_plot_outputs.m`（裁剪请求扩展、`allow_clip`、默认留边、精确覆盖保留）。

## 1.4.3 冒烟测试：先打印包围盒

- `bma.plot.checkFigure(fig, opts)`：对任意 figure 打印 axes/tight 包围盒、数据 bbox、legend 位置，并检测 axes 越界、子图重叠、数据超出 xlim/ylim（等价于 PNAS 相图被截断）三类问题。
- `bma.plot.internal.exportFig` 在导出前自动检查并写 `<png>.layout.json`；issues 会打印到 MATLAB 日志。
- `bma_model_simulate` / `bma_advanced_solve` 返回 `figure_layouts`（若存在）与 `figure_layout_warnings`；`bma_literature_ingest` 不存在绘图不影响。
- G7/G9：自写图在 exportgraphics 前调用 `bma.plot.checkFigure(fig)`；内置图检查 `figure_layout_warnings` 为空后才进入报告。
- 回归：`matlab/tests/test_plot_layout.m`（越界 axes、裁剪数据、6 子图长中文标签 sidecar、phase bbox）。

## 1.5.0 子代理委派

- preset 新增 `delegation` 组：`subagent`（spawn 后端）、`subagent_fork`（fork 后端）、`subagent-control`（`list_agents` / `send_message` / `wait_agent`）。
- 子代理默认继承父会话的 preset revision 与 `bma_*` 工具，可在独立 `work_dir` 中各自建模；适合“一篇文献一个工作区”的并行复现。
- 每个子代理会独立启动 MATLAB control/worker，进程数和内存随并行度线性增长，需要控制并行度。子代理默认 `maxDepth=1`（不能继续派子代理）。
- 只影响新会话：已有会话保持启动时的 preset revision。

## 1.6.0 场计算后端策略（compute.plan + stencil）

- `bma_pde_simulate` 的 `pde.solver` 增加可选值 `stencil`；`auto` 按规模、CFL、显存选择 `pde_toolbox` / `stencil_gpu` / `stencil_cpu`，结果新增 `res.plan`（backend/dt/est_steps/est_seconds/est_mem_gb/gpu_used/warnings）。
- 新增 `pde.grid.n` 显式指定 stencil 网格；stencil 只支持规则 box 网格、Dirichlet/零通量边界，不依赖 PDE Toolbox。`toolbox` 仍走原有原生 PDE 路径。
- 内部新增 `bma.compute.gpuProbe`/`cfl`/`plan` 与 `bma.pde.stencil`/`stencilRun`（CPU/GPU 双精度结果一致）。
- `bma_model_simulate` 的默认 `rtol` 在 1.6.0 曾收紧到 1e-7，已在 1.6.3 撤销回 1e-6；原生 PDE 默认输出时间点 51→201、`bma_model_fit` 多起点并行每 worker 限 1 个 BLAS 线程，均保留。
- 工具名/必填参数/`bma.modelSpec.v1` 不变。

## 1.6.1 PDE 时间预算

- `bma_pde_simulate` 的 `max_seconds` 默认 300→1800 s，RPC `timeoutMs` 30→90 分钟。
- `res.budget` 新增 `enforced`：`solver="toolbox"` 恒为 `false`（solvepde 无回调，`max_seconds` 是事后告警）；stencil 后端为 `true`（到预算真停）。
- 超时告警明确“结果可能是未收敛的中间态”；需要硬停用 `scripts/pde_watchdog.ps1`。

## 1.6.2 禁止擅自降维（硬规则）

- `bma.compute.plan` 的 `need_fit` 分支不再返回 `mol`；`dim>=2` 且需要拟合时保持 `pde_toolbox` 并给出 warning。
- 需要参数估计时，应显式建立观测模型/降阶模型，或向用户说明并取得同意；**禁止擅自把多维场转成 1D MOL/节点 ODE 后再交付**。
- `docs/MODELING_METHODOLOGY.md` 有同名硬规则；工具名/必填参数/spec 不变。

## 1.6.3 撤销 dt 收紧

- `bma_model_simulate` 默认 `rtol` 恢复 1e-6（`atol` 仍 1e-9）。
- 原生 PDE 不再默认覆盖 `SolverOptions`，仅在显式传 `options.rtol`/`options.atol` 时设置。
- `bma.compute.cfl` 默认 safety 0.45→0.9；PDE 输出点数 51→201 保持不变。

## 1.7.0 公式层恢复（PDF 公式裁图 + 多模态转录）

- 新增第 26 个工具 `bma_literature_equations`（RPC `literature.equations`，heavy worker）：`path` 必填；可选 `doc_id`、`run_dir`、`pages`（1 基，如 `4-9`/`2,5,7`）、`dpi`（默认 400）、`max_crops`（默认 24）、`max_pages`、`scan_crops`。产物写到 `<run_dir>/literature/<doc_id>/equations/`：`crops/*.png`、`math_report.json`、`math_manifest.json`、`equations.md`。
- `bma_literature_ingest` 对 PDF 默认自动跑一次公式层诊断（`Equations="auto"`；`never` 关闭，`EquationPages/EquationDpi/MaxEquationCrops` 可调），返回 `math_ok/math_broken/math_verdicts/math_crop_count/math_crops/math_report_path/math_manifest_path/math_equations_path/math_dir/math_warnings`；`math_broken=true` 时 warnings 明确要求逐张 `read_image` 转录、禁止用 `text.txt` 的公式文本。
- 页级 verdict：`clean_text` / `math_text_layer` / `two_column_math` / `formula_structure_loss`（LaTeX \overbrace 碎片 `}\|`、或被拆成 ≥5 行的碎片块）/ `text_layer_mojibake`（Latin-1 乱码 ≥8 或控制码 ≥6）/ `scanned_no_text`（每页 <80 字符）；`math_report.json.broken` 为前三类任一命中。
- 裁图：先按 gutter 切栏（有文本层用块几何，扫描件用 72 dpi 像素投影 + 上中下三段投票），公式块按 400 dpi 渲染；高度 > `max_band_points`（420 pt）的 ODE 方程组自动分段并带重叠；无文本层页面可用 `scan_crops` 按栏切块。
- 兼容：MINOR；新增工具 + ingest 新增可选参数与返回字段，旧工具名/必填参数/返回结构不变，`bma.modelSpec.v1` 不变。

## 1.8.0 嵌套小/大自检（BLIND-LIT 0.18.0）

- `bma_blind_start` 新增 `min_small_rounds`（默认 5，最小 5）与 `min_large_rounds`（默认 4，最小 4）；`min_rounds` 保留为小自检的旧别名（新协议至少夹到 5）。旧协议仍按原 `min_rounds` 判定。
- `bma_blind_check action:"round"` 的 `round_json.scope` 取值 `small`（默认；修 error）或 `large`（修 impossible/模型级问题，可推倒重建）。
- 小自检含 `fail` 或仍有 open error 时只记作 `attempts`，不计入 `small_completed`；修完 error 再交干净轮次，错误修复不消耗轮次。
- 大自检必须跟在至少 1 轮新的干净小自检之后；大自检最低 4 个干净轮次。`impossible/over_budget` 只能在大自检关闭，且 issue 需 `level:"impossible"`、`rebuild_attempts>=1`、且 issue 发现后实际提交过 hash 变化的 `model_specs`（否则 `BMA_MODEL_UNCHANGED`）；`fix_kind` 新增 `rebuild`（必须提交 hash 变化的新 spec）。
- 返回/状态新增 `small_rounds_completed`、`large_rounds_completed`、`min_small_rounds`、`min_large_rounds`、`attempts`、`model_rebuilds`；`round` 结果新增 `scope`、`counted`、`attempt`、`number`。
- 兼容：MINOR，旧协议按 `rules_version` 保持原行为；`bma.modelSpec.v1` 不变。

## 1.9.0 每个大自检内嵌多轮小自检（BLIND-LIT 0.19.0）

- 盲建协议 `rules_version="0.19.0"`：每个 `scope:"large"` 自检内部必须嵌套至少 `min_small_rounds`（默认 5）轮**干净**小自检；大自检总数仍至少 `min_large_rounds`（默认 4）。因此完整盲建至少需要 4 个大自检 × 每个 5 轮小自检。
- 当前组内小自检数量不足时，大自检提交会被 `BMA_LARGE_UNFRAMED` 拒绝；失败/带 open error 的 small 提交仍只是 attempt，不计入内嵌小自检。
- 大自检记录新增 `nested_small_rounds`；状态新增 `small_since_large`/`per_large_small`，便于 agent 判断当前大自检内还差几轮小自检。
- 0.18.0 旧协议保持“全局 5 小 + 大自检前至少 1 小”的兼容语义；工具名/必填参数/`bma.modelSpec.v1` 不变。
