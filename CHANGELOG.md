# Changelog

本文件记录 BioModel-MATLAB agent 的**对外可见变更**（工具面、模型规格 schema、preset 组成、MATLAB 后端行为）。
格式遵循 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循 [SemVer 2.0](https://semver.org/lang/zh-CN/)。
更新纪律见 `docs/VERSIONING.md`。

## [1.9.0] - 2026-12-15

**BLIND-LIT 0.19.0：每个大自检内部嵌套至少 5 轮干净小自检，而不是全局共用 5 轮。**

### Changed
- 新协议 `rules_version="0.19.0"`：每个 `scope:"large"` 自检必须内嵌至少 `min_small_rounds`（默认 5）轮新的干净小自检；大自检总数至少 `min_large_rounds`（默认 4），因此完整盲建至少需要 4×5=20 轮干净小自检。
- 当前大自检组内干净小自检不足时，大自检提交返回 `BMA_LARGE_UNFRAMED`（提示当前组内还差几轮），不再允许只做全局 5 轮小自检后反复提交大自检。
- `large_rounds[]` 记录新增 `nested_small_rounds`；状态新增 `small_since_large`、`per_large_small`；`blind_summary.md` 按大自检显示内嵌小自检数。
- 0.18.0 旧协议保持兼容（全局 5 小 + 大自检前至少 1 小）；1.8.0 的失败提交不占轮次、issue 分层、`rebuild`、实际模型 hash 变化要求全部保留。

### Tests
- `test_blind_protocol.m`：4 个大自检，每个前有 5 轮新的干净小自检（共 20 轮）。
- `test_blind_nested_rounds.m`：增加“当前组只有 1 轮小自检时大自检被拒”的 `BMA_LARGE_UNFRAMED` 断言；其余大自检流程补足每大自检 5 轮小自检。
- `plugin-smoke.mjs`：5 小 + 大自检，循环 4 个大自检，每个大自检前补 5 轮小自检。

### Compatibility
- MINOR：新规则只对 `rules_version>=0.19.0` 的 blind run 生效；0.15–0.18 旧协议保持原行为；工具名/必填参数/`bma.modelSpec.v1` 不变。

## [1.8.0] - 2026-12-15

**BLIND-LIT 0.18.0：嵌套小/大自检，允许推倒重建，error 修复不占轮次。**

### Added
- **嵌套自检**：`bma_blind_check action:"round"` 的 `round.scope` 支持 `small`（默认，修 error）与 `large`（修 impossible/模型级问题）。新协议 `rules_version="0.18.0"` 默认 `min_small_rounds=5`、`min_large_rounds=4`；`bma_blind_start` 新增可选 `min_small_rounds`/`min_large_rounds`（`min_rounds` 保留为小自检旧别名，新协议至少夹到 5）。
- **失败尝试不占轮次**：含 `fail` 检查或仍有 open error 的 small 提交只写入 `attempts`，不增加 `small_rounds_completed`；修复后再交干净轮次才算一轮。`large` 回合要求至少有一轮新的干净 small 在前（嵌套），且只有干净提交才计入 `large_rounds_completed`。
- **大自检可推倒重建**：新增 `fix_kind:"rebuild"`（需提交 hash 变化的新 `model_specs`）；issue 新增 `level:"error"|"impossible"`、`rebuild_attempts`、`found_scope`/`closed_scope`、`found_model_hashes`。`impossible`/`over_budget` 只能在大自检关闭，且要求 `level:"impossible"`、`rebuild_attempts>=1`、**issue 发现后实际有 hash 变化的 model_specs** 与 BL-6 论证字段齐全；口头重建会被 `BMA_MODEL_UNCHANGED` 拒绝。
- **预算立场**：新协议不设默认时间上限（`budget_seconds=0`），`min_rounds` 可调高到 50、大自检可调高到 20；`over_budget` 只在确实极端超预算且已尝试重建时使用。`bma_blind_start` 的 `min_rounds` 默认不再限制为 3。
- **状态/摘要**：`bma_blind_check` 返回新增 `small_rounds_completed`、`large_rounds_completed`、`min_small_rounds`、`min_large_rounds`、`attempts`、`model_rebuilds`；`round` 结果含 `scope`/`counted`/`attempt`/`number`；`blind_summary.md` 按小/大自检与 issue 层级展示。

### Tests
- 新增 `matlab/tests/test_blind_nested_rounds.m`：大自检前无小自检被拒、失败 small 不计数、small 不能处理 impossible、缺 `rebuild_attempts` 被拒、impossible 大自检计数、`fix_kind="rebuild"` 更换 spec hash 后计数。
- `test_blind_protocol.m` 改为先跑 5 个干净小自检 + 4 个大自检（每个大自检前有新的干净小自检）；`plugin-smoke.mjs` 同步。
- 旧 0.15–0.17 协议仍按单一 `rounds`/`min_rounds` 兼容，不被新最小轮数追溯阻塞。

### Compatibility
- MINOR：新协议才启用嵌套规则；`bma_blind_start`/`bma_blind_check` 只增可选参数/返回字段，旧工具名与必填参数不变，`bma.modelSpec.v1` 不变。

## [1.7.2] - 2026-12-15

**BLIND-LIT 封印补漏：公式裁图工具不得渲染受封印的主文献。**

### Fixed
- 1.7.0 的 `bma_literature_equations` / `bma.io.extractPdfMath` 直接读取并渲染 PDF，未经过 `bma.blind.enforceSeal`，盲建期间可绕过摘要封印查看主文献公式/图表。1.7.2 起 `bma.io.extractPdfMath` 新增可选 `RunDir` 参数并在渲染前调用 `bma.blind.enforceSeal`；`literature.equations` 工具自动传入当前 `run_dir`，因此受封印的主文献 PDF 在创建任何裁图/`equations.md` 之前被 `BMA_SEALED` 拒绝。
- 参考文献 PDF 不受影响（只拒绝主文献的规范路径或 SHA-256）；`bma.io.ingest` 内部调用不传 `RunDir`，行为不变。
- `docs/BLIND_PROTOCOL.md`、`blind-literature-modeling` 与 `bma_literature_equations` 工具描述同步封印说明。
- `blind-literature-modeling` B3 补充参考文献公式层处理：参考 PDF 出现 `math_broken=true` 时，用该参考自己的 `equations/` 裁图或对参考文献调用 `bma_literature_equations` + `read_image` 转录；不得用乱码 text 公式，主文献 PDF 仍被封印拒绝。
- 新增 `matlab/tests/test_blind_equations_seal.m`：验证直接 `extractPdfMath(...,'RunDir',runDir)` 与服务层 `literature.equations` 两条路径都被拒绝，且不生成 crops/产物目录。

### Compatibility
- PATCH：新增可选参数 `RunDir`（仅内部/MATLAB 层），工具名/必填参数/返回字段不变，`bma.modelSpec.v1` 不变；旧的非盲建调用不传 `RunDir` 时行为完全不变。

## [1.7.1] - 2026-12-15

**一致性收口：让 persona 与文档追上 0.18–1.7 的平台层，不改工具面与科学计算。**

### Changed
- **persona**：G1 接入 1.7.0 公式层硬规则（`math_broken` 时用 `equations/` 裁图 + `read_image`，禁止把 `text.txt` 公式当公式）；G5 要求 `bma_model_validate` 后读 warnings 并用 `bma_evidence_check` 核验 quote；G7/G8 去除“超预算改用 MOL/降维”“原生 PDE 需先降维”的旧指令，改为**经用户明确同意后显式建立观测/降阶模型**，与 1.6.2 硬规则一致；补充 `bma_literature_equations`、`bma_evidence_check`、compute.plan/stencil 与子代理委派说明；盲建模式标题去掉 `0.15.0` 版本标签。
- **README**：测试数 45→48；原生 PDE 拟合限制改为“经用户同意后显式观测/降阶模型（不得擅自转 1D）”；能力表补充子代理委派。
- **docs/VERSIONING.md**：修复 0.19–1.1 的缺字/乱码条目，按版本顺序重排并补齐 1.1.1/1.2–1.6.3/1.7.0 兼容性记录；自检说明 25→26 工具。
- **docs/TOOL_REFERENCE.md**：补 1.5.0（委派）、1.6.0（compute.plan/stencil）、1.6.1（PDE 预算）、1.6.2（禁止擅自降维）、1.6.3（撤销 dt 收紧）；同步 `bma_model_simulate`/`bma_pde_simulate`/`bma_model_fit`/`bma_blind_start` 的当前选项。
- **docs/DESIGN.md**：新增 §1.1“当前平台层（0.18–1.7 更新）”，说明 26 工具、control/worker、pybma、子代理、公式层与硬约束；修正 0.8.0 原生 PDE 拟合段落中的降维表述。
- **docs/USAGE.md / MODELING_METHODOLOGY.md**：BLIND-LIT 标题去掉 `0.15.0` 旧标签。
- **docs/ACCEPTANCE.md**：新增 §7.28 一致性收口记录，并说明 0.18–1.6 的测试记录需回看 CHANGELOG 与当前测试。

### Notes
- PATCH：无工具名/必填参数/返回字段变化，`bma.modelSpec.v1` 不变，MATLAB 科学代码不变；仅 persona 与文档同步。
- 需要重装 bundle 后新会话生效；`check_agent`/`check_skills`/`check_isolation` 结果见 ACCEPTANCE §7.28。

## [1.7.0] - 2026-12-06

**公式层恢复：文本层只做导航，公式内容以渲染图为准。**

### Added
- 第 26 个工具 `bma_literature_equations`（RPC `literature.equations`）：对公式层不可信的 PDF 逐页分类（`clean_text` / `math_text_layer` / `two_column_math` / `formula_structure_loss` / `text_layer_mojibake` / `scanned_no_text`），按栏 gutter 定位公式区域，400 dpi 渲染成 `crops/*.png`，写出 `math_report.json` / `math_manifest.json` / `equations.md`（转录桩）。参数：`path`（必填）、`doc_id`、`run_dir`、`pages`、`dpi`、`max_crops`、`max_pages`、`scan_crops`。
- 新增 MATLAB 函数 `bma.io.extractPdfMath(pdfPath, outDir, ...)` 与 `matlab/+bma/+io/private/pdf_math_pymupdf.py`；找不到 Python/PyMuPDF 时软失败（`ok=false` + warning），不影响文本/插图产物。
- `bma.io.ingest` 对 PDF 默认自动诊断公式层（`Equations="auto"`；`EquationPages/EquationDpi/MaxEquationCrops` 可调），返回新增 `math_ok/math_broken/math_verdicts/math_crop_count/math_crops/math_pages_scanned/math_pages_total/math_report_path/math_manifest_path/math_equations_path/math_dir/math_warnings`；产物落在 `<run_dir>/literature/<doc_id>/equations/`。
- 新增两类结构性损坏的检测：LaTeX `\overbrace` 抽取碎片（`z }| {`）与被映射成 C0 控制码的数学运算符（0x01–0x08）；过去它们会被误判为“文本层正常”。
- 技能：`bio-modeling-workflow` G1 增加“公式层不可信时”硬规则；`matlab-modeling-troubleshooting` §5 增加乱码/结构丢失/扫描件的处置与 `python_unavailable` 降级说明。
- 测试：`matlab/tests/test_pdf_math.m`（坏 PDF 诊断 + 裁图 + 页过滤 + ingest 集成 + 干净 PDF 不误报）。

### Changed
- 工具总数 25 → 26（25 个 `bma_*` + `matlab_status`）；`bma_literature_ingest` 的 summary 增加 formula layer 行，并在 `math_broken=true` 时警告“不要用 text.txt 里的公式文本”。

### Notes
- 无破坏性变更：旧工具名/必填参数/旧返回字段不变，`bma.modelSpec.v1` 不变；`bma_literature_equations` 是新增工具，`literature.ingest` 只增可选参数与返回字段。
- 起因：复现文献时 PDF 公式层损坏（公式被位图化/两栏切碎/`\overbrace` 碎片/OCR 列错位），参数不可读。实测 63 页 MMBE 论文：46 页干净、4 页结构丢失、2 页乱码、3 页双栏，24 张裁图；文本层 `dI/dt =λS ! ! z }| {` 对应的 Eq. (2.3) 在裁图里完整可读。
- 已知局限：裁图不 OCR，需要多模态转录；扫描件在未安装 OCR 时只能按栏分块交给视觉模型；超大公式块会分段并带重叠。

## [1.6.3] - 2026-12-06

**撤销 1.6.0 的 dt 收紧，积分器回到 1.5.0 的时间步风格。**

### Changed
- ODE：`bma_model_simulate` 默认 `rtol` **1e-7 → 1e-6**（`atol` 仍 1e-9），与 1.5.0 一致。
- 原生 PDE：不再默认覆盖 `SolverOptions`，沿用 PDE Toolbox 自身容差（相对 1e-6）。只有显式传 `options.rtol` / `options.atol` 时才设置。
- 显式场引擎：`bma.compute.cfl` 默认 safety **0.45 → 0.9**（撤销"只取 CFL 上限 45%"的保守策略）。
- `test_compute_plan` 对应断言同步（dt = 0.9 × 上限）。

### Notes
- **未撤销**：PDE 输出时间点默认 51 → 201。那是输出采样密度，不改变积分步长；若也要回到 51，说一声即可（改一行）。
- 无工具名/必填参数变化；`bma.modelSpec.v1` 不变。
- 起因：2026-12-06 的二维生物膜案例在 1e-7 / 0.45 下长时间不收敛。撤销收紧后不保证那个案例就能算完（实测放到 1e-4 也没解决，瓶颈是边界层分辨率），但至少不再由 agent 单方面加严。


## [1.6.2] - 2026-12-06

**硬规则入代码：多维场不得擅自降为一维。**

### Changed
- `bma.compute.plan` 的 `need_fit` 分支不再返回 `mol`。`dim>=2` 且调用方需要拟合时，保持 `pde_toolbox`（按原维数求解）并给出 warning：需要参数估计请显式建立观测模型/降阶模型，禁止擅自转 1D。
- `docs/MODELING_METHODOLOGY.md` 新增「硬规则：禁止擅自降维」一节：允许向用户提议并说明代价，禁止未经同意直接改写并交付；一维化仅在规格本身 `dim==1` 时成立。
- `test_compute_plan` 对应用例改为断言 `pde_toolbox` + 非空 warning。

### Notes
- 无工具名/必填参数变化；`bma.modelSpec.v1` 不变。`dim==1` 的行为不变（仍走 MOL）。
- 起因：1.6.1 之后在处理一个二维生物膜不收敛案例时提出了"改成 1D MOL 跑"的建议，被用户明确否决。降维会改变问题的物理与边界条件，属于必须由用户决策的建模选择，不能由 agent 自行执行。


## [1.6.1] - 2026-12-06

**PDE 时间预算放大三倍，并把"超时"的语义写清楚。**

### Changed
- `bma_pde_simulate` 的 `max_seconds` 默认 **300 → 1800 s**（三个取值点统一）。
- `bma_pde_simulate` 的 RPC 上限 `timeoutMs` **1_800_000 → 5_400_000（30 → 90 分钟）**。此前一次真实二维生物膜求解跑了 13 分钟仍在推进，但调用方已按"太久"处理；现在留足余量。
- `res.budget` 新增 `enforced` 字段：`pde.solver="toolbox"` 恒为 `false`（solvepde 无回调，无法进程内中断），stencil 后端为 `true`（按 `budget_steps` 真停）。
- 超时告警文案改写：明确"结果仍返回**且可能是未收敛的中间态**"，并给出两条出路（加大 `max_seconds` 或 `scripts/pde_watchdog.ps1` 子进程强杀）。
- 工具描述同步写清 90 分钟上限与 advisory/enforced 的区别。

### Notes
- 无工具名/必填参数变化；`bma.modelSpec.v1` 不变。
- 这是对"跑十几分钟就停"的直接回应：真正的停不是 MATLAB 停的（`max_seconds` 在 Toolbox 路径只是事后告警），而是 RPC 层 30 分钟上限 + 调用方主动放弃。两处都放宽了。
- 长跑仍建议先用 `mesh.hmax` 粗网格试解，确认收敛趋势后再加密；`solvepde` 一旦进入病态边界层（例如 Dirichlet 25 mg/L 配 kmax≈2e4 mg/(L·h)），加密网格不会更快收敛。


## [1.6.0] - 2026-12-06

**场计算按规模自动选后端；所有积分路径的时间步统一变小一档。**

### Added
- `bma.compute.gpuProbe`：带缓存的 GPU 能力探测（PCT 授权 / 设备 / 显存 / CC / SM）。
- `bma.compute.cfl`：显式格式的 von Neumann 步长上限 `dt <= dx^2/(2*dim*D)`，默认取 45% 安全系数。
- `bma.compute.plan`：后端决策器。输入维数、DOF、几何、CFL 代价、显存与 GPU 可用性，输出 `mol` / `pde_toolbox` / `stencil_gpu` / `stencil_cpu` + `rules`/`dt`/`est_steps`/`est_seconds`。全部经验常数（每点每步耗时、显存占用、GPU 交叉点）写在函数头并注明实测来源。
- `bma.pde.stencil` + `bma.pde.stencilRun`：结构化 box 网格的显式 2D/3D 场引擎。CPU/GPU 双精度逐点一致（实测差 2.2e-16），Dirichlet/零通量边界，probe 时间序列 + 场统计 + CSV/PNG，不依赖 PDE Toolbox。
- `pde.solver` 新增 `"stencil"`；`"auto"` 由"等同 toolbox"改为真正按 `bma.compute.plan` 选择（`"toolbox"` 仍是 1.5.0 原路径）。
- 可选 `pde.grid.n`：显式指定 stencil 网格（不写则按 `mesh.hmax` 推导）。
- 结果新增 `res.plan`（backend/rules/dt/est_steps/est_seconds/est_mem_gb/gpu_used/warnings）。
- `matlab/tests/test_compute_plan.m`：cfl 解析解、9 条选择规则、CPU/GPU 一致性、2D/3D 引擎、Dirichlet 衰减。

### Changed
- **dt 变小一档（三处）**：
  - ODE：`bma_model_simulate` 默认 `rtol` 1e-6 → **1e-7**（`atol` 保持 1e-9；实测 atol 收紧到 1e-10 会让接近 0 的状态触发 ode15s 最小步长告警）。
  - 原生 PDE：`solvepde` 显式设 `SolverOptions.RelTol=1e-7`、`AbsTol=1e-9`（原沿用 Toolbox 默认 1e-6），可用 `options.rtol/atol` 覆盖；输出时间点默认 51 → **201**。
  - 显式场：步长取 CFL 上限的 **45%**（`bma.compute.cfl` safety=0.45），给反应项留 2× 余量。
- `bma_model_fit` 多起点并行改为**每 worker 限 1 个 BLAS 线程**（`pctRunOnAll maxNumCompThreads(1)`）。

### Notes
- 无工具名/必填参数变化；`bma.modelSpec.v1` 不变（`pde.solver` 取值与 `pde.grid` 均为可选扩展）。
- **多线程实测**（本机 24 逻辑核 / 8 worker / 12 状态刚性级联，每档 5 次取中位）：串行 8 线程 2.53 s → parfor 默认线程 0.81 s（3.1×）→ parfor + 每 worker 1 线程 **0.52 s（4.9×）**。8 worker 各自再开 8 个 BLAS 线程 = 64 线程抢 24 核，属自伤。
- **后端实测**（RTX 4060 Laptop 8.59 GB，双精度）：2D 网格 256² GPU 0.48×（更慢）、512² 6.9×、1024² 10×；3D 64³ 8×、192³ 9.4×、单精度 16×；≥384³ 显存池抖动，384³ 每步 1150 ms（320³ 为 105 ms），故 planner 在 3.3e7 点处强制回退。
- **真实语料没有被动到**：`E:\matlab建模` 下 27 个 pde 规格（15×dim=1、12×dim=2，dof 1600–3200）在 `auto` 下全部仍选 `pde_toolbox`——GPU 只在 ≥2.5e5 点(2D)/6.5e4 点(3D) 且 CFL 步数在预算内时才接管。
- 显式路径的 `max_seconds` 语义与 Toolbox 不同：可按 `maxSteps` 提前终止（`res.budget.interruptible=true`），Toolbox 路径仍是事后告警。


## [1.5.0] - 2026-12-06

**Bio-MATLAB 会话可以派子代理：一篇文献一个 work_dir，一个子代理并行复现。**

### Added
- agent preset 新增 `delegation` 组：`subagent`（spawn 后端）、`subagent_fork`（fork 后端）、`subagent-control`（`list_agents` / `send_message` / `wait_agent`）。
- 子代理默认继承父会话当前的 preset revision（Bio-MATLAB persona + `bma_*` 工具），可在独立 `work_dir` 中各自建模；父会话可用 `send_message` 追加任务、`wait_agent` 等待。
- `subagent_fork` 用于需要继承父会话已完成上下文的委派。

### Changed
- preset 插件列表在 `tool-ask-user` 与 `present` 之间插入 `delegation` 组；persona、G0–G9 工作流、原有工具与技能均不变。

### Notes
- 无 `bma_*` 工具名/必填参数变化；`bma.modelSpec.v1` 不变；MATLAB 后端不变。
- 现有会话保持启动时的 preset revision；委派工具只对**新会话**生效（升级后请新开 Bio-MATLAB 会话）。
- 子代理默认 `maxDepth=1`（宿主默认），子代理不能再派子代理。
- 并发子代理会在各自 `work_dir` 启动独立的 MATLAB control/worker，进程数与内存占用随并行度线性增长，请自行限制并行度。

## [1.4.3] - 2026-12-04

**先打印包围盒：把“图被截断/标签出框”变成冒烟测试，而不是交付后返工。**

### Added
- `bma.plot.checkFigure(fig, opts)`：打印并返回 figure 的 axes tight bbox、data bbox、legend bbox；检测 axes 越界、子图重叠、数据超出 xlim/ylim 三类问题。
- `bma.plot.internal.checkLayout`：布局检查核心，内置 bbox 打印；`exportFig` 导出前自动调用并写 `<png>.layout.json`。
- `bma_model_simulate` / `bma_advanced_solve` 结果新增 `figure_layouts` / `figure_layout_warnings`（仅发现问题时警告），bridge 摘要同步展示。
- `matlab/tests/test_plot_layout.m`：越界 axes、数据裁剪、6 子图长中文标签、相图 bbox + `phaseLimits` 回归。

### Changed
- G7/G9 与 preset：自写图必须在 `exportgraphics` 前调用 `bma.plot.checkFigure(fig)`；内置图必须检查 `figure_layout_warnings` 为空后才进入报告，禁止凭肉眼判断或手工补图。

### Notes
- 无 `bma_*` 工具名/必填参数变化；`.layout.json` 是附加 sidecar，不参与报告图片清单。
- 直接针对 PNAS Fig.4/Fig.6 返工：相图轴必须覆盖数值轨迹包围盒；现在即使图内 axes 位置正常，数据被 xlim/ylim 截断也会被检查出来。

## [1.4.2] - 2026-12-03

**相图轴范围守卫：极限环不再被坐标轴剪成两条开口弧。**

### Added
- `bma.plot.phaseLimits(x, y, opts)`：按数值轨迹包围盒计算相图轴范围（默认 4% 边距），返回 `xlim/ylim/axis/data_bbox/requested/expanded/clipped/note`。`opts.xlim/ylim` 若会切掉轨迹则自动扩展到数据包围盒；`opts.allow_clip=true` 保留请求范围（仅用于显式局部放大）。
- `bma.plot.internal.paddedRange`：有限值 min/max + 比例留边，退化区间（常数序列）回退到 5% 量级。

### Changed
- `bma.plot.phase` / `bma.plot.phase3d` 接入轴守卫：轴范围不再依赖 MATLAB 默认自动缩放或手写 `axis([...])`；被文献示意图刻度裁剪的请求范围会被扩展并发 `bma:plot:axisExpanded` 警告。`phase3d` 新增 `zlim`。
- G7/G9 工作流、`bio-model-report`、`definition-of-done` 与 preset：相图/极限环轴一律取数值轨迹包围盒（`bma.plot.phaseLimits`、`axis padded` 或 min/max×1.04），不照搬文献示意图刻度；同轴对照面板必须注明可能截断；交付前逐张 `read_image` 自检闭环，把 bbox 与闭合间隙写入 `artifacts/phase_bbox.json`。
- `docs/TOOL_REFERENCE.md`（新增 1.4.2 节）、`docs/MODELING_METHODOLOGY.md`（G7/G9 行）同步。

### Tests
- `matlab/tests/test_plot_outputs.m`：裁剪请求自动扩展、`allow_clip` 原样保留、默认留边、覆盖数据的精确范围不被改写；`bma.plot.phase` 在请求裁剪时发 `bma:plot:axisExpanded` 并正常出图。

### Notes
- 无 `bma_*` 工具名/必填参数变化；`bma.modelSpec.v1` 不变。
- 典型根因：文献相图注明 not to scale，agent 按图目测把轴截在 R≤130，而数值轨迹到 R≈883；闭合环被切成开口曲线。轴改由数据包围盒决定后不再复现。

## [1.4.1] - 2026-12-03

### Changed
- README 重新整理：概览/架构/快速开始/工具一览/能力/工作流/编排层/目录/质量/限制/文档；版本历史统一指向 CHANGELOG。
- `MANIFEST.sha256` 纳入 `pybma/`（此前编排层源码未计入完整性清单）；清单从 395 → 411 个文件。

## [1.4.0] - 2026-12-03

**批量仿真回传体积优化：worker 内打包，只回传摘要。**

### Changed
- `bma_model_simulate_cases` 的并行分支不再把整条轨迹搬回主进程：
  worker 内完成 `summarizeSimulation` + 每物种 `v0/vf/vmin/vmax` + **降采样（≤200 点）**轨迹，
  只回传打包结构（约 32 KB/例，原为 ~800 KB/例，体积 **降低 25×**）。
- 汇总 CSV 改用 worker 回传的统计量（min/max 仍在**全量** Y 上计算，不是降采样后的近似）。
- 对比图仍用降采样轨迹绘制（形状不变，体积更小）。

### Measured（24 × foxlu 20 状态，8 worker，池热）
| 版本 | 耗时 | 加速 |
|---|---|---|
| 1.3.0（回传整条轨迹） | 9,679 ms | 1.90× |
| **1.4.0（回传打包摘要）** | **7,074 ms** | **2.34×** |

串行基线 16,587 ms。剩余差距来自 parfor 调度与每例的 `simulate` 固定开销，
不再是数据传输。

### Notes
- 对比图基于 ≤200 点降采样；要看细节请用单场景 `bma_model_simulate` 的完整轨迹。
- 无 `bma_*` 工具名/必填参数变化，`bma.modelSpec.v1` 不变。

## [1.3.0] - 2026-12-03

**多核能力收口：批量仿真默认并行 + 编排层感知，避免多层超订。**

### Changed
- `bma_model_simulate_cases` 的 `options.parallel`：
  - `auto`（默认）：`min(场景数, 8, 核数)`，保守，避免默认吃满内存；
  - **显式数字**：按用户意图放行，只受场景数与核数约束（不再被 8 截断）；
  - `off`：串行。
- 返回的 `n_workers` 改为**实际池大小**（已有池不重建，之前会把 16 报成 16 但实际用 8）。

### Added
- `pybma plan --tasks` 输出新增 `inner_workers_max` / `suggested_processes` / `oversubscription_warning`：
  任务内部已经并行时，自动给出"进程数上限"（核数 ÷ 内层 worker），避免 pybma 池 × parfor 叠加超订。
- 工具描述与 `bio-modeling-workflow` 技能明确：**多场景一律用 `bma_model_simulate_cases`**，
  不要循环调用 `bma_model_simulate` 做扫描。

### Measured
| 负载 | 串行 | 并行 | 加速 |
|---|---|---|---|
| 8 × goodwin（1.26 s/例） | 10,093 ms | 2,905 ms（8 worker，池热） | **3.5×** |
| 24 × foxlu 20 状态（0.77 s/例） | 18,411 ms | 9,679 ms（8 worker，池热） | **1.9×** |

小场景（<1 s）并行收益明显下降：调度与结果回传的开销占比上升；
需要更高吞吐时用显式 `parallel=N` 或减少返回体积。

### Notes
- 冷池首次调用会多付 ~40 s（建 8 个 worker）；同会话后续调用复用。
- 无 `bma_*` 工具名/必填参数变化。

## [1.2.0] - 2026-12-03

**批量仿真并行：一次调用即可吃满多核。**

### Added
- `bma_model_simulate_cases` 内部并行：场景彼此独立，用 `parfor` + `parallel.pool.Constant`
  在**同一个 MATLAB 进程**里并行仿真（每 worker 只 build 一次模型），
  不再需要 N 个完整 MATLAB 进程（省 1.5–3 GB/进程 与 12–22 s 冷启动）。
- 新增 `options.parallel = auto|off|N`（默认 auto，上限 8 个 worker，受 PCT 授权约束）。
- 汇总（写 CSV/图）仍在主进程串行执行，避免并发写同一 `run_dir`。
- 返回结构新增 `n_workers` 与（回退时的）`parallel_note` 字段。

### Measured（8 个场景，goodwin 模型）
| 模式 | 耗时 | 说明 |
|---|---|---|
| `parallel=off` | 10,093 ms | 1 worker |
| `parallel=auto` 首次 | 45,657 ms | 含 parpool 冷启动 ~40 s |
| `parallel=auto` 第二次 | **2,905 ms（3.5×）** | 池已热，8 workers |

### Notes
- 池随服务器进程驻留：一批冷启动之后，同会话后续批量调用不再付 40 s。
- 上限 8：每个 worker 是独立进程（约 0.4–0.6 GB），开满 24 个会挤爆内存。
- 无 `bma_*` 工具名/必填参数变化；`options.parallel` 为新增可选字段。

## [1.1.1] - 2026-12-03

### Fixed
- `bma.fit.estimate` 的并行池按**批大小**创建（`parpool('Processes', nWorkers)`），不再沿用
  MATLAB 默认的 8 worker：实测 4 起点拟合时曾开出 8 个 worker，多占约 2–3 GB 内存。
  已有池时不重建（沿用现有规模）。

## [1.1.0] - 2026-12-03

**内核并行（MATLAB）：多起点批量化，结果逐位不变。**

### Added
- `bma.fit.estimate` 支持 `options.parallel`：`auto`（默认，能并行就并行）/ `off` / 数字。
  实现为**分批**：批大小 = `min(可用 worker, nStarts, early_stop_min_starts, 核数)`，
  因此**早停粒度与串行完全一致**，不会多跑起点。
- 并行不可用时自动回落并写 warning（未授权 PCT、`parfor` 序列化失败两种情况）。

### Changed
- `bma.model.simulate` 新增 `oscillation` 选项（默认 `true`，行为不变）；
  `bma.fit.simulatePredictions` 在拟合路径显式关闭振荡指标——参数搜索用不到，实测约占单次仿真 6%。

### Measured（goodwin，3 起点，放开时间预算以测纯算法时间）
| 模式 | 墙钟 | R² | RMSE |
|---|---|---|---|
| `parallel=off` | **399.4 s** | 0.9999199002699205 | 0.007662594042105121 |
| `parallel=auto`（三次） | 213.0 / 109.9 / 162.5 s | 同上（**逐位相同**） | 同上（**逐位相同**） |

中位 162.5 s → **2.46×**；最差 213.0 s（含 parpool 冷启动 ~35 s）→ 1.88×。
结果一致性：三次并行运行的 R²、RMSE 与串行**完全相同**（起点预生成、`optLocal` 无随机数）。

### Notes
- 墙钟守卫（`fit_seconds`/`start_seconds`）在并行下触发时刻会变，极端情况下可能截断在不同迭代；
  需要**逐位复现**时用 `parallel:"off"`。
- 3 起点只发 3 个 worker：`parfor` 的加速上限由起点数决定，不是核数。
- 无 `bma_*` 工具名/参数变化（`options.parallel` 为新增可选字段），`bma.modelSpec.v1` 不变。

## [1.0.0] - 2026-12-03

**pybma 编排层达到总目标（`docs/ORCHESTRATION_GOAL.md` 七条验收全部达成）。**

### Added
- **内容寻址复用（L4）**：`pybma/cache.py`。
  - 指纹 `pybma.fp.v1` = `sha256(method, 物化 params, agent_version, 上游指纹)`；
  - `params` 中的文件路径**按内容哈希**；上游指纹进哈希 → 脏传播自动级联；
  - 命中**验证产物**（记录并复核每个输出文件的 SHA-256），产物被删/改则视为未命中；
  - `pybma run --reuse`（显式开启）、`--no-cache`、`pybma cache stats|clear`；
  - 全部命中时**不启动 MATLAB**（连服务器都不 spawn）。
- `pybma.dag.precheck` / `fingerprints`：纯计算的命中判定与指纹计算。

### Fixed
- `run_dag`：全部命中缓存后 `inflight` 为空被误判为"依赖无法满足"，导致后续任务被标 `SKIPPED`。
  现在区分"本轮有进展"与"真的走不动"。

### Verified（真机，`随机HH` 工作区）
- 输入不变二次运行：**2/2 CACHED，0.12 s，0 个 MATLAB 进程**（省 7.19 s）；
- 只改叶子参数 `I_app` 8→12：`spec` 命中、`sim` 重算；再跑一次全命中。

### Notes
- 默认**不**开启 `--reuse`（避免静默复用造成"结果没更新"的误解）；缓存默认写入，便于下次复用。
- 无 `bma_*` 工具面变化，`bma.modelSpec.v1` 不变，MATLAB 代码零改动。
- 单测 41 个（新增 fingerprint / 缓存验证 / 级联 / 全命中 4 组）。

## [0.23.0] - 2026-12-03

### Added
- **依赖调度（DAG）**：`Task.depends_on` + `pybma/dag.py`（`validate` / `topo_order` / `run_dag`）。
  - 就绪即派发，优先级与 LPT 一致（按预测耗时降序）；
  - 上游 `FAILED`/`SKIPPED` → 下游标记 `SKIPPED` + `PYBMA_UPSTREAM_FAILED`，**不执行**；
  - 环 / 未知依赖 / 重名在派发前报 `DagError`；
  - 无 `depends_on` 的任务不被牵连。
- `pybma run --dag`（清单里出现 `depends_on` 时自动启用）。

### Verified
真机（`随机HH`，2 工作区，故意让第二步失败）：
`bad → FAILED(BMA_READJSON)`、`after_bad → SKIPPED(PYBMA_UPSTREAM_FAILED)`、
`ping`/`independent → OK`——下游没有被执行，也没有牵连无关任务。

### Notes
- 失败传播是保守的：只有显式 `depends_on` 才传播（不猜隐式依赖）。
- 无 `bma_*` 工具面变化，`bma.modelSpec.v1` 不变，MATLAB 代码零改动。
- 单测 34 个（新增 DAG 校验/拓扑/失败传播/并发上限 7 组）。

## [0.22.0] - 2026-12-03

### Added
- **运行摘要（digest）**：`pybma/report.py` 产出 `pybma.digest.v1` JSON + 同名 Markdown；
  后者可直接作为 `bma_report_build` 的 `extra_sections_json`，报告附录不必再起 MATLAB 扫目录。
- `pybma run --digest out/digest.json`：批次结束自动写摘要（任务表 / p50 / 最慢三个 / 失败清单 / 工作区 run 表）。
- `pybma report --journal ... [--work-dir ...]`：事后从台账重建摘要，不启动 MATLAB。

### Notes
- 失败任务单列一节并保留错误码，不隐藏、不美化；缺失字段写"未记录"而不是填默认值。
- 无 `bma_*` 工具面变化，`bma.modelSpec.v1` 不变，MATLAB 代码零改动。
- 单测 27 个（新增 digest 构建与台账重建 2 组）。

## [0.21.0] - 2026-12-03

### Added
- **`pybma calibrate`**：冷启动校准。分层抽样（每个方法 1 个）跑一小批，把真实耗时写进台账，
  供后续 `plan` / `run --auto-n` 使用。
- **`pybma run --auto-n`**：有历史时用预测的 plateau 点自动选并发度；无历史时按可用内存给默认值，
  并在 stderr 明确标注依据（不静默猜）。

### Research note（为什么不给静态先验）
用 4 个真实拟合样本检验"静态特征 → 耗时"：sir（3 变量/1601 点/2 参数/3 起点）4.2 s 与
goodwin（3 变量/1201 点/4 参数/3 起点）163.1 s 差 **39×**；enzyme-ms8 的起点数是 enzyme 的 2 倍却更快
（22.3 vs 29.1 s）。耗时由优化器行为（刚性/振荡、多起点收敛）决定，不由模型规模决定。
因此**不发布假精度先验**，改为"先测再排"。分析表见 `docs/PY_ORCHESTRATION.md`。

### Changed
- `pybma calibrate` / `run` 共用 `_load_tasks` / `_stratified_sample` / `_execute`，行为不变。

### Notes
- 无 `bma_*` 工具面变化，`bma.modelSpec.v1` 不变，MATLAB 代码零改动。
- 单测 25 个（新增 auto-n 暖/冷路径、分层抽样、任务加载 4 组）。

## [0.20.0] - 2026-12-03

### Added
- **pybma 自适应派发**（`pybma/schedule.py`）：从历史台账学每个任务的耗时，按 LPT（最长优先）派发，
  并预测不同 worker 数下的完工时间。
  - `CostModel` 三级回退：精确参数签名 → 同方法中位数 → 全局中位数 → 默认 5 s；
  - `lpt_order` / `makespan`（堆模拟"空闲 worker 取下一个任务"）/ `plan_batch`（n=1..N 的 FIFO vs LPT 表 + plateau 判定）；
  - CLI：`pybma plan --tasks tasks.json [--history ...]`、`pybma run --adaptive`；
  - 台账 `journal` 增加 `method` / `params_key` 字段，使历史可复用于预测。

### Measured（用 0.19.0 拟合基准的真实耗时做预测）
- 长任务排在最后时（n=2）：FIFO **185.44 s** → LPT **163.15 s**（省 22.3 s，12%）；
- **2 个 worker + LPT 达到 4 个 worker + FIFO 的完工时间**（163.15 s），即少占 2 个 MATLAB 进程（3–6 GB）；
- 该批次 `plateau_n=2`：再多开 worker 对完工时间零收益，只多占内存。

### Notes
- 预测基于历史台账；首次运行只有默认值。输出里对每条预测标注 `basis`
  （`exact` / `method-median` / `global-median` / `default`），不把预测当实测。
- 无 `bma_*` 工具面变化，`bma.modelSpec.v1` 不变，MATLAB 代码零改动。

## [0.19.0] - 2026-12-03

### Added
- **pybma 编排层（Python）**：`pybma/` 在 MATLAB 内核之上提供调度、并发、索引与遥测；**MATLAB 代码零改动**。
  - `client.py`：直接实现 `.bma/server` 文件协议（token / inbox / outbox / state.json），已存在服务器时 attach 复用其 token；
  - `pool.py`：N 个隔离工作区 × N 个服务器——`addpath`/`prefdir`/`clear functions` 是进程级全局状态，共享进程会让任务互相污染；
  - `tasks.py`：任务状态机与重试分类（`BMA_TIMEOUT` 不重试；`BMA_SERVER_EXITED`/`START_TIMEOUT`/`AUTH` 重试一次）；
  - `artifacts.py`：run 目录索引（模型 / fit 指标 / 敏感性 / 产物 SHA-256）+ SQLite，**不启动 MATLAB**；
  - `telemetry.py`（JSONL 事件）、`journal.py`（断点续跑台账）、`sysinfo.py`（按内存给并发度建议）。
- CLI：`doctor / call / health / stop / bench / run / plan / runs / digest / index / stats / reap`。
- `docs/PY_ORCHESTRATION.md`：协议、并发模型、实测数据与已知限制。
- 基准脚本：`scripts/pybma_regress.py`（真实负载回归）、`scripts/pybma_parallel_hh.py`（参数扫描并行）、`scripts/pybma_bench_fit.py`（拟合并行 + 崩溃恢复）。

### Changed
- `pybma run --n>1` 真并发提交（`pool.submit_task`）；此前的 `--n` 分支实际是串行轮转（PATCH 级修复随本版交付）。

### Fixed
- `run_dir` 必须写入 `params`（`server/dispatch.m:ensureRun` 只读 `params.run_dir`）；此前只放在请求信封会生成意料之外的 run。
- Windows 下参数文件统一按 UTF-8（`utf-8-sig`）读取；ASCII 写入会把中文路径截成 `??` 并触发 `BMA_READJSON`。

### Measured（R2024a，真实工作区）
- 随机 HH `I_app` 扫描 8 点（20 状态 / 29 反应）：17.73 s → **6.47 s（4 工作区，2.74×）**，串/并行 `final/min/max` 逐位一致；
- 4 个不同模型拟合：219.0 s → 169.9 s（**1.29×**；goodwin 单次 163 s 构成长尾，Amdahl 上界 1.34×）；
- 崩溃恢复：拟合中杀进程树 → `BMA_SERVER_EXITED` → **18.3 s** 惰性重启并成功；
- `pybma runs` 0.25 s、`pybma digest` 0.4 s（85 个产物，不启动 MATLAB）。

### Notes
- **绘图与报告仍由 MATLAB 产出**（`exportFig`）；Python 只做调度、索引与排版，不重实现 `spec.validate` 与报告生成，避免双实现漂移。
- `bma_*` 工具名 / 参数 / 返回结构不变，`bma.modelSpec.v1` 不变。
- `pybma` 自带独立版本号（0.1.0），与 agent 版本解耦；单测 17 个（无 MATLAB 依赖）。

## [0.18.3] - 2026-12-01

### Changed（skill 去版本化收尾）
- **`matlab-modeling-troubleshooting`**：把 `0.3.0/0.5.0/0.6.0/0.8.2/0.15.0` 五个版本节合并为 10 节（错误码速查、单位、仿真、拟合、文献、服务/超时、沙箱/工作区、自建 FEM/A2-A3、盲建模、交付自检）。
  - 错误码表补齐：核心 spec/unit/rate/evidence/output、spec warnings、PDE/DDE/BVP/DAE、盲建模封门与 BL-1..BL-4 门、服务/工作区/启动错误。
  - 保留 A2/A3 模板、`decsg` 挖洞、双栏 PDF、`analyze` 数值降级与 G6 waiver、陈旧 RPC 清理、control/worker 细节。
- **`bio-model-report`**：把 `0.3.0/0.5.0/0.8.5` 合并到“章节与 extra_sections、图片去重与宽度、质量门与 warnings、验证强度、反模式”；保留 7 问题、复现矩阵、证据表、盲建模报告、交付结构。
- **`model-fit-identifiability`**：Sobol 成本预算并入“敏感性”；超时/降级并入“超时与降级恢复”；新增“交叉验证与残差”小节；数据门、`time_unit`、`validate_fit` 说明对齐。

### Compatibility
- PATCH：无工具/spec schema 变化；三个 skill 仅重组与补齐，行为规范不变。

## [0.18.2] - 2026-12-01

### Changed（workflow skill 重组）
- `bio-modeling-workflow` 移除 `0.3.0/0.4.0/0.5.0/0.8.0/0.6.0` 版本节（其中 0.8.0 曾排在 0.6.0 之前），按当前行为合并到步骤 1/2/6.5/8 与 references：
  - 步骤 1：control + heavy worker、`BMA_TIMEOUT` 只重启 worker、`bma_cancel(hard=true)`、不手动 taskkill；
  - 步骤 2：`sentence_count`/`sentence_id`、跨行下标、双栏 `section_confidence`；
  - 步骤 6.5：自建 FEM/PDE 的 KB 自检（无源/反应体积/方向/归一化残差/网格收敛）；
  - 步骤 8：原生 PDE 的 geometry/bc/probes 指针与 1D MOL 零通量限制；单位建议移入 `model-spec.md`。
- `SKILL.md` 从 9.9k 字符降到 7.0k，结构与当前行为一致，无版本考古段落。

### Fixed
- `bma.fit.resolveModel` 用 `exist('bma.model.build','file')` 判断 package 函数，在 R2024a 返回 0，导致直接传 spec 给 `bma.fit.estimate` 误报 `coreMissing`；改用 `which('bma.model.build')`。`test_fit_time_unit` 改为直接传 spec 覆盖该路径。

### Tests
- `test_fit_time_unit.m` 仍 **PASS**（4.0 s，direct spec + `time_unit`）。

### Compatibility
- PATCH：无工具/spec schema 变化；workflow 仅重组与去重，行为不变。

## [0.18.1] - 2026-12-01

### Fixed
- `bma_model_fit` 的 `time_unit` 选项现在真正生效：新增 `bma.fit.timeFactor`（ms/s/min/h/day/week/year 及常见别名），`bma.fit.normalizeData` 在拟合前把 CSV/struct 时间换算到 `spec.time.unit`；未给 `time_unit` 时按同一单位处理并在 provenance 里标 `assumed`。
- 拟合结果 `fr.data` 新增 `source/time_unit_source/time_unit_target/time_factor/time_unit_assumed`；`bma_model_fit` 摘要显示换算（如 `min -> s (x60)`）。
- 修复 `normalizeData` 的 `textscan` `TreatAsEmpty` 含空字符串导致 CSV 拟合报 `MATLAB:textscan:NonStringsInTreatAsEmpty` 的问题（移除 `''`）。

### Tests
- 新增 `matlab/tests/test_fit_time_unit.m`：`timeFactor` 常见换算与未知单位、`normalizeData` min→s、缺省假设、同单位、`spec.time.unit` 为空报错，以及端到端 fit 在 CSV 用 min 时恢复 `k≈0.1`。

### Changed
- workflow 8.5、`model-fit-identifiability`、`model-spec.md`、`definition-of-done.md`、`TOOL_REFERENCE.md` 同步；明确 `bma_model_validate_fit` 没有 `time_unit` 参数，交叉验证前先换算。

### Compatibility
- PATCH：`bma.modelSpec.v1` 不变；fitResult 只增 `data` 字段；不传 `time_unit` 的旧调用行为不变（仍按 spec 单位解释时间列）。

## [0.18.0] - 2026-12-01

### Added（证据核验工具）
- 新增 `bma_evidence_check`（RPC `evidence.check`）与 `matlab/+bma/+evidence/check.m`：读取 `<run_dir>/literature/<doc>/text.txt` 与 `<run_dir>/blind/refs/<id>/text.txt`，对 `parameters[].evidence[]` 与顶层 `evidence[]` 中 `type=measured|estimated` 的 quote 做逐字核验（复用 BLIND-LIT 的空白/引号/连字符归一化）。
- 返回 `checked/verified/missing/skipped/invalid` 与逐条 `status`（`verified|not_found|too_short|invalid|skipped`）、`doc_id`、`text_path`、`suggestion`；`assumed`/`fitted` 跳过，不伪造核验结论。
- 新增 `matlab/tests/test_evidence_check.m`：found/not_found/assumed/skip/短 quote/空 run/无 evidence 七种路径；`bridge/test/plugin-smoke.mjs` 增加 evidence 端到端与 25/25 注册断言。

### Changed
- `bio-modeling-workflow` 步骤 2/6、`model-spec.md`、`definition-of-done.md`、`blind-literature-modeling` B4 接入 `bma_evidence_check`：`missing>0` 必须回 `text.txt` 逐字改正或改为 assumed/fitted。
- 工具数 24→25：README、TOOL_REFERENCE、VERSIONING、plugin-smoke 同步；`check_skills.ps1` 自动覆盖新工具。

### Compatibility
- MINOR：新增工具与 RPC 方法；旧工具名/必填参数/返回不变；`bma.modelSpec.v1` 不变；无新错误码（spec 无效仍报 `BMA_SPEC_INVALID`/`BMA_EVIDENCE_INVALID`）。

## [0.17.2] - 2026-12-01

### Added（普通流程方法论补齐）
- **`references/definition-of-done.md`**：完成定义（过程/结构/证据/数值验证/交付五组打勾项）、何时必须问人/何时不该问/怎么问、MATLAB 失败决策表（timeout/worker/validate/fit/复现/DDE-BVP-DAE/PDE/数据门/ACL）、反模式清单。
- **`references/model-spec.md`**：`bma.modelSpec.v1` 写作顺序、顶层字段、最小 ODE、速率定律（含 `uncompetitive` 抑制与 `matlab` 速率字段）、代数变量/signed/隔室/耦合池、证据/数据集/metadata、常见错误码与提交前自检。
- **`references/model-spec-kinds.md`**：DDE/BVP/DAE/PDE（1D MOL 与原生 2D/3D）的字段、限制与最小示例；6 个完整示例均通过本机 `bma.spec.validate`（valid=1, errors=0）。

### Changed
- `bio-modeling-workflow/SKILL.md`：内联 spec 骨架/速率/常见坑移到 references，正文改为“完成定义与求助”“模型规格写法”两个指针；步骤 5 指向 `model-spec.md`。
- `scripts/check_skills.ps1`：新增 `references/xxx.md` 指针存在性检查；references 文件也纳入体积阈值检查（SKILL.md 与 reference 均 ≤ prompt-pruner 阈值）。
- `docs/TOOL_REFERENCE.md` / `docs/MODELING_METHODOLOGY.md`：补 spec references 的交叉链接与 §6.1 完成定义说明。

## [0.17.1] - 2026-12-01

### Changed（skill 方法论 P0 一致性）
- **证据核验**：普通流程的 `evidence.quote` 必须在 `literature/<doc>/text.txt` 逐字可检索；`bma_model_validate` 的 warnings 逐条处理（`NO_EVIDENCE`/`NO_BOUNDS`/`UNIT_CHECK_FAILED`/`COUPLED_UNREGISTERED`/`NO_ASSUMPTIONS`）。
- **数据门**：拟合前核对 CSV 时间列与 `spec.time.unit`、观测列与 `outputs[].unit`，记录 measured/digitized/synthetic 来源到 `artifacts/data_manifest.json`；明确 `bma_model_fit` 不换算单位（`time_unit` 未实现）。
- **验证强度**：报告必须标注 ① 校准/复现、② 留出预测、③ 独立验证，并新增反模式清单（同图拟合不能称验证）。
- **过时/失效指令**：超时措辞统一为“只重启 heavy worker”；`ask_user` → `ask_user_question`；沙箱 ACL 不再依赖 preset 未挂载的 `diagnose-windows-sandbox-acl`；拟合范围改为状态向量模型（ODE/MOL/DDE/BVP/DAE）；`max_dof`/`mesh.hmax` 归回 `bma_pde_simulate`；workflow 补 `bma_model_simulate_cases`；blind skill 补 `action:"references"` 与 `max_references`/`abstract_fallback`/`network_timeout`/`doi`/`min_equivalence_modules` 选项。
- **blind skill 拆分**：`SKILL.md` 从 ~16.5k 字符降到 ~11.1k（低于 12k prompt-pruner 阈值），BL-1..BL-6、失败模式、命令序列移到 `references/bl-*.md`；BL-3 的糖酵解例子标为“示例，非协议要求”。

### Added
- `scripts/check_skills.ps1`：frontmatter/工具引用/错误码/工具覆盖/体积检查，扫描 skills 与 `references/`；接入 `check_agent.ps1` 的 “skill consistency” 检查。

### Docs
- `docs/TOOL_REFERENCE.md`：kind 枚举补 `dde/bvp/dae`、错误码补 BL-1..BL-4 门、`bma_model_simulate` options 对齐。
- `docs/VERSIONING.md`：自检说明改为 24 工具 + skill 一致性。
- `docs/MODELING_METHODOLOGY.md`：G1/G4/G5 证据与 warning 规则、新增 G7.5 数据门、G9 验证强度。

## [0.17.0] - 2026-11-24

### Changed（BLIND-LIT 词表去 Mader 特化）
- **BL-1/BL-2 词表可配置**：新增 `matlab/+bma/+blind/+internal/blindVocabulary.m`，默认词表与解析后的 override 都写入 `blind/protocol.json`；`bma_blind_start` 新增 `vocabulary_json`：
  - `ambiguity_terms:[{id,label,phrases|pattern,impact,strict}]`
  - `coupled_species:[{id,label,phrases|pattern,unit,impact,strict}]`
  - `disable:[ids]`
- **默认触发词去单篇措辞化**：在原有 `as a function of`/`time delay`/`threshold`/`compartment`/`feedback` 外，增加 `depends on/dependent on`、`sigmoid*`、`saturat*`/`Michaelis`/`plateau`、`two-pool`、`hysteresis/history-dependent/memory`、`biphasic/non-monotonic/U-shaped`、`adaptation/adaptive`。`sigmoid\>` 的漏匹配（`sigmoidal`）修正为 `sigmoid\w*`。
- **strict / advisory 分级**：检测项新增 `strict`。只有 strict（默认高影响：function_of/delay/feedback，核心磷酸池 AMP/PCr/Pi/ΔG_ATP/ΦΔG）未登记才阻塞 freeze/stop；medium/low（threshold/saturation/compartment/hysteresis/biphasic、Cr/NADH/NADPH/GSH/Ca/Mg）进入 `missing_advisory`，在 status/summary 中显示但不阻塞。0.16 旧协议没有 `missing_strict` 时按 `missing` 兼容处理。
- **耦合物种词表扩展**：新增 NADH/NAD+、NADPH/NADP+、GSH/GSSG、Ca2+、Mg2+（默认 advisory）；不再把 Mader 的 AMP/PCr/Pi 固定名单当成唯一判定。
- **spec 校验去硬编码**：`bma.spec.validate` 不再使用固定 `poolIds={'AMP','PCr',...}` 直接报 error。普通校验对“浓度量纲（unit 不含 `/`）的 algebraic 变量被使用但未登记”只给 `BMA_SPEC_WARN_COUPLED_UNREGISTERED`；blind freeze 传 `strict_coupled_pool=true` + `coupled_pool_ids`（协议 detected strict ids）时才报 `BMA_COUPLED_MISSING`。通量类 algebraic（如 Jox，单位 mM/s）不被误判为池物种。
- **`hashModels`**：strict 模式把协议词表的 strict 池 id 传给 spec 校验；非池 algebraic 通量不再被误要求登记。
- 文档/skill 中 Mader 的乘积式、Hill、VmaxGly/KgADP 明确标为**示例**，不是协议要求；新增“generic vocabulary / non-Mader spec”回归。

### Added
- `matlab/tests/test_blind_generic_vocabulary.m`：默认词表识别 “depends on/sigmoidal/NADH/Ca2+”；自定义 `ultraslow` 与 `disable` 生效；algebraic NADH 普通 warning、strict error、登记后 valid。
- `test_blind_spec_coupled.m` 调整为普通 warning / strict error 两条路径；`test_blind_protocol` 覆盖 strict/advisory 与默认词表。

### Compatibility
- MINOR：`bma.modelSpec.v1` 不变；新增 `blind/protocol.json.vocabulary`、`question.ambiguity_scan.missing_strict`、`coupled_species.missing_strict`（只增）；`bma.spec.validate` 第三参数只增；旧 0.15/0.16 协议按 `rules_version` 兼容（0.16 无 missing_strict 时等同 missing，保持原阻塞行为）。

## [0.16.0] - 2026-11-23

### Added（BLIND-LIT 回归硬化：BL-1…BL-6）
- **BL-1 摘要含糊表述登记**：`bma_blind_check action:"goal"` 新增 `ambiguities`；工具扫描摘要中的 `function_of`（as a function of）/`delay`（time delay/lag）/`threshold`/`compartment`/`feedback` 五类触发词。每条需逐字 `abstract_quote`、≥2 个候选解释（每个含 `interpretation` 与 `discriminating_experiment`）、`chosen`/`choice_reason`、`impact`、`status`。`missing` 或高影响 `open` 阻塞 freeze/stop（`BMA_AMBIGUITY_MISSING/OPEN`）。
- **BL-2 代数耦合物种清单**：`bma_blind_check action:"coupled_species"` 登记 AMP/PCr/Pi/ΔG_ATP/ΦΔG/Cr 的 `definition/unit/basis/identifiability_scope`；`bma_blind_start`/`goal` 扫描摘要与问题中的池物种并给出 `missing`。`bma.spec.validate` 新增可选第三参数与 `metadata.coupled_species` 校验：`variables[].kind="algebraic"` 的池物种未登记 → `BMA_COUPLED_MISSING`（error 而非 warning）；`identifiability_scope=identifiable` 必须给 `identifiable_basis`；blind freeze 把协议清单作为 `blind_coupled_species` 传入，任何实际使用的清单 id 未在 spec 声明即报错。
- **BL-3 速率等价类 + 简约性**：`bma_blind_check action:"equivalence"` 提交 `{module, variants[≥2 {id,expression,parameters}], equivalence{max_rel_error≤1e-8,n_states,range}, selected, delta_aicc, choice_reason}`；`delta_aicc≥8` 必须选参数最少的写法；freeze 前至少 `min_equivalence_modules`（默认 1，`bma_blind_start` 可调）个模块，缺 `BMA_EQUIVALENCE_MISSING`。
- **BL-4 可辨识性→动作**：`bma.fit.identifiability` 在 `run_dir` 下自动写 `artifacts/identifiability_actions.json`（rank/n_params/deficient、structural collinear pairs、practical Fisher 相关对 |r|≥0.99、null-space 方向、open actions）；`bma_blind_check action:"identifiability"` 读取/更新为 `folded|reported_combination|accepted_limitation|not_applicable`；`open>0` 或文件缺失阻塞 freeze/stop（`BMA_IDENTIFIABILITY_OPEN/MISSING`）。返回值新增 `identifiability_actions_path/open`（只增）。
- **BL-5 抽取鲁棒化**：`bma_blind_start` 摘要回退链 `abstract_path → 本地 section/heading/inline → DOI 元数据（Europe PMC → Crossref，失败重试一次）`，新增可选 `doi`/`abstract_fallback`/`network_timeout`，返回 `abstract_source=doi_europepmc|doi_crossref` 与 DOI；本地抽取失败的错误信息带 DOI 与 `abstract_path` 提示。`bma.io.internal.readSourceText` 在 PDF `extractFileText` 抛错或文本 <50 字符时调用 PyMuPDF 文本回退（新增 `matlab/+bma/+io/+internal/pdfTextFallback.m` + `private/pdf_text_pymupdf.py`），成功时 `info.reader=pymupdf_text`。真实 Mader 2003 双栏 PDF 实测：本地抽取失败，DOI 回退得到 1686 字符（`doi_europepmc`）。
- **BL-6 impossible 模板**：新协议 `rules_version="0.16.0"` 的 `impossible` issue 必填 `data_needed≥20`（一般不可解理由 + 所需数据 + 已尝试证据）；`blind_summary.md` 问题台账写入“所需数据”。旧 0.15.x 协议缺省 `rules_version="0.15.0"`，不追溯，保持可加载。
- **summary 扩展**：`blind_summary.md` 新增“摘要含糊表述（BL-1）”“代数耦合物种（BL-2）”“速率等价类与简约性（BL-3）”“可辨识性 → 动作（BL-4）”四节；`bma_blind_check status` 摘要显示四类门的状态。

### Changed
- `bma_blind_start` 选项新增 `doi`/`abstract_fallback`/`network_timeout`/`min_equivalence_modules`；`bma_blind_check` 新增 action 与 `coupled_species_json`/`equivalence_json`/`actions_json`；`bma_model_validate` 描述与错误码补充 `metadata.coupled_species`；`bma_model_identifiability` 描述与摘要补充 BL-4 artifact。
- persona / `blind-literature-modeling` / `bio-modeling-workflow` / `bio-model-report` / troubleshooting 技能同步 0.16 门。

### Tests
- `matlab/tests/test_blind_protocol.m` 扩展：BL-1 摘要触发词与 missing/stop 阻塞、BL-2 耦合物种 missing→登记、BL-3 等价类缺失 freeze 拒绝、BL-4 open action freeze 拒绝与处置、BL-6 缺 `data_needed` 拒绝、PyMuPDF 文本回退、DOI 摘要回退（网络不可用时跳过并 warning）。
- 新增 `matlab/tests/test_blind_spec_coupled.m`：algebraic 池物种未登记 `BMA_COUPLED_MISSING`、普通 spec 不受影响、登记后 valid、缺 definition `BMA_COUPLED_INVALID`。
- `bridge/test/plugin-smoke.mjs`：24/24 注册；blind 全生命周期新增 goal ambiguities、coupled_species、equivalence、identifiability open→resolved；freeze/stop/reveal/compare 全部通过。
- 全量套件、`check_agent.ps1`、`check_isolation.ps1` 结果见 `docs/ACCEPTANCE.md` §7.25。

### Compatibility
- MINOR：`bma.modelSpec.v1` 不变；新增可选 `metadata.coupled_species`；旧工具名/必填参数/`summary` 字段不变；`rules_version<0.16.0` 的旧 blind 协议不被新门追溯阻塞。

## [0.15.0] - 2026-11-23

### Added（BLIND-LIT：只用摘要 + 全部参考文献的盲建模）
- **4 个新工具 + `blind.*` RPC**：`bma_blind_start`（`blind.start`）、`bma_blind_note`（`blind.note`）、`bma_blind_check`（`blind.check`）、`bma_blind_reveal`（`blind.reveal`）。工具面 20 → 24，属 MINOR 向后兼容扩展；旧工具名/必填参数/返回不变。
- **主文献封印（两层）**：`bma_blind_start` 只抽取并返回摘要，写 `blind/primary_abstract.md`；`bma.io.ingest` 在读取前调用 `bma.blind.enforceSeal`，按规范路径 + SHA-256 拒绝主文献（`BMA_SEALED`）。除 run 级 `blind/protocol.json` 外，新增工作区级 `<work_dir>/.bma/blind/seals.json`，新建 run 也不能绕过。`reveal` 前全文永不落盘。
- **摘要提取兜底**：`abstract_path` 外部摘要优先；否则 sectionized Abstract/Summary → 行锚点 → 行内标记（带 confidence/warning）；都不可靠时 `BMA_ABSTRACT_NOT_FOUND`，不猜、不返回正文。
- **参考文献清单**：`references_dir` 递归扫描 PDF/DOCX/TXT/MD/HTML；`references_json` 清单；`from_primary=true` 只从主文献 References 抽题录字符串（正文/参考文献章节原文不暴露）。主文献按路径 + SHA-256 从清单剔除。
- **逐篇笔记 + quote 硬核验**：`bma_blind_note` 抽取参考文献文本到 `blind/refs/<id>/text.txt`（SHA-256 缓存），把每条 claim 的 `quote` 归一化（大小写/空白/弯引号/破折号/软连字符）后做子串匹配；失败 `BMA_QUOTE_NOT_FOUND` 并列出失败项。只有题录/无文本可 `citation_only` + `access_limited_reason`，status=`limited`，必须在自检中登记证据缺口。
- **防形式主义**：`no_modeling_content` 需 ≥80 字理由；coverage 统计比例，`evaluateStop` 对超过 30%（或 2 篇）的情况阻止 stop。
- **自检台账**：`bma_blind_check` 支持 `status/goal/references/round/freeze/stop`。round 要求 summary≥80、≥3 checks（name/result/evidence）；问题分类 category/severity/status；`fixed` 需 fix/fix_kind/evidence；`impossible` 需 reason≥80 + why_general≥60 + evidence≥20；`over_budget` 需 spent_s ≥ 2×limit_s；`fix_kind="model"` 必须提交 hash 变化且 `bma.spec.validate` 通过的 spec（`BMA_MODEL_UNCHANGED` / `BMA_MODEL_INVALID`）。
- **停止判据**：goal 记录；参考文献 read 或由 impossible/over_budget 的 `covers_references` 覆盖；rounds ≥ min_rounds（默认 3）；无 open 问题；关闭论证齐全；模型已 `freeze`。否则 `BMA_STOP_BLOCKED` + 全部原因；通过后写 `blind/blind_summary.md`。
- **可选解封 + 8 维对照**：`bma_blind_reveal action:"reveal"` 仅在 stop 通过且模型冻结后解封并 ingest 全文，失败回滚封印；`action:"compare"` 校验 8 维（question/model_class/state_variables/mechanisms/parameters/assumptions/behavior/evidence_use），写 `blind/model_comparison.json|md`。
- **persona / skills**：preset 新增“盲文献建模模式（BLIND-LIT）”硬规则与 B0–B8；新增 skill `blind-literature-modeling`；`bio-modeling-workflow` / `bio-model-report` 增加盲建模衔接；任务列表纪律增加 B0–B8 整表。
- **复用工具**：新增 `bma.util.sha256File`（JVM SHA-256），`bma.run.importArtifact` 改为调用它（行为不变）。

### Tests
- 新增 `matlab/tests/test_blind_protocol.m`：摘要不泄漏正文、两层封印、转述 quote 拒绝、coverage、伪修复拒绝（hash 未变）、over_budget 2× 阈值、未冻结 stop 拒绝、freeze/stop、reveal 后全文可读、8 维 compare + 缺维拒绝、无 Abstract 时 abstract_path 兜底、from_primary 题录-only limited。
- `bridge/test/plugin-smoke.mjs`：注册 24/24 工具；端到端跑 `bma_blind_start` → `bma_literature_ingest` 被 `BMA_SEALED` 拒绝 → `bma_blind_note` quote 核验 → goal → 2 轮 round → freeze → stop → reveal → 8 维 compare。
- 全量 MATLAB 套件见 `docs/ACCEPTANCE.md` §7.24；`check_agent.ps1`（版本/manifest/bundle/MATLAB/插件冒烟）与 `check_isolation.ps1` 全绿。

### Docs
- 新增 `docs/BLIND_PROTOCOL.md`（数据模型、封印语义、工具/停止判据、诚实性边界）；更新 `docs/TOOL_REFERENCE.md`（24 工具、blind 小节、错误码）、`docs/DESIGN.md`、`docs/VERSIONING.md` §6、`docs/MODELING_METHODOLOGY.md` §8、`docs/USAGE.md`、`README.md`。

### Compatibility
- MINOR：`bma.modelSpec.v1` 不变；旧工具签名与 `summary` 字段不变；无 blind 协议的 run 的 ingest 行为不变；`blind/` 与 `.bma/blind/seals.json` 为新增产物。`bma_blind_*` 的 run_dir 必须显式给出（不自动新建），避免误建空协议。


## [0.14.0] - 2026-11-22

### Fixed
- **原生 2D PDE 永久挂起**（`+bma/+pde/simulate.m`）: 非线性求解器给出的试探状态可能是负值或 NaN;
  `qmax·u/(K_M+u)` 在 `u=-K_M` 处有极点, 一但返回 NaN, 误差控制器拒绝每一步、步长坍缩, `solvepde`
  不再返回且不报错. 真实案例(Stewart 2016 Case 4B, Monod 葡萄糖消耗)复现两次 1780 s RPC 超时.
  现在: 速率按 `u>=0` 求值(负试探状态钳位, 计入 `res.diagnostics.clamped_states`);
  初始化时 MATLAB 的 all-NaN 探针调用**原样透传**(若把它置 0, 雅可比退化为 0, 会静默返回
  无反应的均匀场——调试中实际出现过); 若有限状态仍产生非有限源项则**明确报错**
  `bma:pdeToolbox:nonfiniteSource`, 不再静默置 0.
  同一模型: 修复前 >90 s 未返回; 修复后 5.6 s 完成, 共钳位 545195 个负试探值, 非有限值 0.
- **`startup_bma.m` 根目录解析**: `fileparts` 多剥一层, root 被解析成盘符 `E:\` 并 addpath 到不存在的
  `E:\matlab`; 现在按 `VERSION` 标记定位, 兼容"放在仓库根"与"低一层"两种布局.

### Added
- **硬预算看门狗 `scripts/pde_watchdog.ps1`**: 在子 MATLAB 进程里执行同一次 `bma.pde.simulate`,
  `-DeadlineSeconds` 到点用 `taskkill /T /F` 强制终止, 返回
  `{status: completed|timeout, elapsed_s, result_mat, log}`; 结果以 `guarded_result.mat` 落盘。
  支持 `-OptionsFile`(JSON 文件) 以避免 Windows 命令行对 JSON 引号的剥离。
  已实测: completed 17.2 s / timeout 5.03 s 强杀。子进程日志经 ASCII 临时路径中转
  (`Start-Process` 重定向到非 ASCII 路径会静默失败, 这是此前"空日志"的真因)。
- 返回结构新增 `res.budget`(advisory/max_seconds/elapsed_s/interruptible/note) 与
  `res.diagnostics`(clamped_states/nonfinite_source) (只增字段). 真实 2D 案例端到端复核:
  钳位 517366 次后探针值与独立椭圆稳态解逐点一致 (97.46/79.93/73.95 vs 97.46/79.93/73.94).
- 新增回归测试 `matlab/tests/test_pde_nonlinear_budget.m`: 未正则化 Monod 必须完成且梯度方向正确、
  `budget` 必须如实标注 advisory、`steady:true` 必须给出均匀 C0 场.

### Changed
- `max_seconds` 语义**不变**(仍是求解后告警): `solvepde` 没有回调, `setInitialConditions` 只接受
  标量或长度 N 的向量(不能注入节点场), 因此进程内无法强制截止时间; `res.budget` 如实标注
  `advisory=true, interruptible=false`. 早前尝试的"分块续算"方案经实测不可行(MATLAB 无法注入节点场续算)已移除.
- 文档: `docs/TOOL_REFERENCE.md`(工具表/原生 PDE 小节)、`docs/VERSIONING.md` §6 兼容性契约、
  `README.md` 增补本节.

## [0.13.0] - 2026-11-22

### Added（flex-1：灵活性扩展）
- **`kind:"matlab"` 自定义速率定律**（`+bma/+spec/private/rateParse.m`）：`{function, file?, arguments[], unit, display?}`
  编译为 `fn(y(i), p(j), ...)`，与内建速率同构（`m.vfuns` / `m.rhs`），仿真/拟合/可辨识性/敏感性无需改动：
  - `unit` **必填**（函数体量纲无法静态推导），并产生 `BMA_RATE_DECLARED_UNIT` 警告；声明单位仍与化学计量要求的量纲比对；
  - `file` 自动 `addpath`，函数缺失报 `BMA_RATE_INVALID`；
  - `m.rate_functions` 记录 `{reaction,function,file,unit}`，代码生成在头注释里提示“必须保持在路径上”；
  - `+bma/+spec/normalize.m` 的 rate 白名单补齐 `function/file/arguments/unit/display`（否则字段会被归一化静默丢弃）。
- **非零 Neumann 与非零 Robin 边界**（原生 PDE）：`neumann{flux}` 支持非零通量，新增 `robin{q,g}`；
  `flux/q/g` 可为有限标量、参数 id 或按物种的 N 维向量。
- `docs/FLEXIBILITY.md`：记录三项限制的真实成因、本次落地内容、原生 PDE 拟合的可行路线与优先级。

### Tests
- 新增 `matlab/tests/test_flex_extensions.m`：自定义速率与解析解一致（`2·exp(-0.3·5)`，相对误差 < 1e-6）、
  缺 unit / 函数缺失的报错码、声明单位警告、代码生成提示、非零 Neumann 实际求解（probe 0 → 0.01604）、Robin 校验。
- 回归：`spec` / `model_*` / `pde` / `report_build` 共 12 个测试文件全部通过（0 失败）。

## [0.12.0] - 2026-11-19

### Added
- **PDF 矢量插图使用 PyMuPDF**：`bma.io.extractPdfFigures` 默认调用 Python + PyMuPDF；新增 `matlab/+bma/+io/private/pdf_figures_pymupdf.py`：
  - 提取嵌入位图（PNG/JPG）；
  - 对 `page.get_drawings()` 的 figure-sized 矢量 drawing 区域做 bbox 聚类，按 `dpi` 渲染为 `kind=vector_render` PNG；
  - 返回 `figure_class=bitmap|vector|vector_or_mask|mixed`、`vector_only`、`rasterized`、`reason`、`renderer=pymupdf`；
  - 页面无图幅级 cluster 时标记 `figure_class=vector, reason=no_figure_region`，可用 `render_pages=true` 渲染整页。
  - PyMuPDF/ Python 不可用时回退内置纯 MATLAB 位图解析器，并保留明确 warning。

### Tests
- 新增矢量 PDF fixture `tests/fixtures/upgrade/pdf/vector_figure.pdf`；`test_io_figures` 断言 PyMuPDF `vector_render`、`figure_class=vector`、`rasterized=true`。
- 完整套件见 `docs/ACCEPTANCE.md` §7.23。

## [0.11.1] - 2026-11-19

### Added
- `LICENSE`（MIT，Copyright (c) 2026 yuewu1648-spec）。
- `.gitattributes`：文本文件统一 LF；`.pdf/.docx/.png/.mat/.stl` 按二进制处理；`tests/fixtures/literature/*/paper.txt|html` 保留原始 CRLF。

### Changed
- `README.md` / `docs/USAGE.md`：快速开始改为「克隆 → `scripts\install_bundle.ps1` → `plugin_manager install_bundle`」，去掉本机安装路径。
- `scripts/install_bundle.ps1`：新增 `-MatlabExe` 参数（默认仍为 `C:\Program Files\MATLAB\R2024a\bin\matlab.exe`）。
- `MANIFEST.sha256` 重新封版（326 个文件），使 Windows 克隆后的行尾与完整性校验一致。
- 修复 `.gitignore` 中 `models/`、`figures/` 未锚定到仓库根的问题：此前会误伤 `matlab/tests/models/` 下 3 个测试夹具，导致完整性清单与仓库内容不一致。

### Notes
- 运行期目录 `.bma/`、`.tmp/`、`.qa/`、`tests/e2e/artifacts/`、`node_modules/` 由 `.gitignore` 排除，不进入版本库。
- 两篇第三方论文 PDF（`tests/fixtures/upgrade/pdf/`）仅作本地测试样本，仓库保持私有。

## [0.11.0] - 2026-11-19

### Fixed（按 NatRevMolCellBiol issues）
- **ISSUE-001 DDE 表达式延迟无效**：`ddesd`/`ddensd` 的延迟函数返回的是**过去时刻 t-τ**，不是 τ；已在 simulate 中改为 `t - delayFun`。常量值表达式延迟（如 `expression:"tau"`）自动归一到 `dde23`，与 `lag` 轨迹一致（回归 maxdiff=0）；`m.delays`/`m.requested_mode` 保留数值快照。DDE codegen 同步修正。
- **ISSUE-003 相图不产出**：`phase_x/phase_y` 现在可命名 species id（不只是 output id）；dispatch 显式 `plots:["phase"]` 会返回 `figures`，失败时给 `figure_warning`。新增 `phase3d`（`phase_x/y/z`，ISSUE-012C）。
- **ISSUE-004 模型选择超时**：每个候选有 `candidate_seconds` 独立预算；`candidate_status` 标记 ok/failed，每算完一个候选写 `model_selection.partial.json`，已完成的 AICc 行保留。
- **ISSUE-005 fit 回退/多起点**：补上缺失的 `timeGuard` OutputFcn 实现；wall-clock 停止的 lsqnonlin 转入 fmincon 而不是伪收敛；多起点默认至少探索 `min(4,multistart)` 个起点，`early_stop_r2`/`early_stop_min_starts` 可配；返回 `multistart_diagnostics`。
- **ISSUE-006/013 PDF**：区分 `figure_class=bitmap|vector|vector_or_mask`、`rasterized`/`reason=no_renderer`；不再把矢量掩膜误报为“单色插图”；文件字节只做提示，截断按解析文本字符数并返回 `text_chars/text_chars_total/truncated`。
- **ISSUE-007 DDE 量纲**：`units_check` 返回 `applicable=false, ok=true, reason=dde_units_not_derived`，不再用 `ok=false checked=0` 冒充失败。
- **ISSUE-008 profile 选项**：`bma_model_identifiability` 同时接受 `options.param` 与 `params_to_fit/params`；全参数 `estimate:false` 时 profile 用默认参数向量继续扫描，不再直接失败。
- **ISSUE-009 cases 截断**：`simulate_cases` 返回 `n_cases`，写 `cases_summary.csv`（全部 case 的 initial/final/min/max），工具输出给出完整路径与截断提示。
- **ISSUE-010 fit 图覆盖**：`persistFit` 的图写入各自 `fits/<fit_id>/figures/fit.png`，不再共享 `run/figures/fit.png`。
- **ISSUE-011 无量纲时间**：允许 `time.unit:"1"`，`d/dt` 按无量纲处理，Rössler/Lorenz 类模型不再需要 `k0` 补丁。
- **ISSUE-018 长中文轴标签**：多子图 y 轴改为短 `id [unit]`，长 `name` 放子图标题并自动换行，避免相邻子图叠字。
- **ISSUE-012A 振荡指标**：`bma.model.simulate` 增加 `oscillation`（period/amplitude/min/max/mean/oscillation_exists/peak_times），工具摘要显示可识别振荡。

### Added
- `bma.plot.phase3d`；`oscillationMetrics`；`test_dde_simulate` 表达式/常量等价、DDE profile；`test_cases_summary`、`test_dimensionless_time`、`test_fit_figure_isolation`、`test_model_selection_partial`。

### Notes
- ISSUE-002 是 DSH workspace-write 的 Windows ACL 环境问题，本仓库代码无法修复；当前 full-access 会话不复现该错误。
- ISSUE-012B（参数延拓/不稳定分支）仍是后续能力；ISSUE-014/015/016/017 是文献数据/流程问题，已在 report skill 增加复现矩阵、文献类型/SI 可得性、公式位图降级规则。
- 完整套件：38/38 PASS（817.5 s）。

## [0.10.0] - 2026-11-18

### Added
- **DDE 全谱**：`dde_mode:"constant"|"state_dependent"|"neutral"`。
  - 常量延迟：`dde23`；
  - 状态/时间依赖延迟：`delays[].expression`（如 `1+0.2*sin(t)`），`ddesd`；
  - 中性型：`dde_mode:"neutral"` + `delay_deriv(S,tau)`，`ddensd`（要求 `time.start` > 最大导数延迟；v1 只提供导数延迟，不提供延迟状态）。
  - 表达式白名单新增 `sin/cos/tan/abs`。
  - **DDE fit/identifiability**：`bma_model_fit`/`bma_model_identifiability` 走 `bma.model.simulate` 的仿真目标（有限差分，无解析灵敏度）；DDE **codegen** 生成 `dde23`/`ddesd`/`ddensd` 独立 `.m`。
- **BVP fit/identifiability**：一维 `bvp4c` 模型可用空间剖面数据做 `bma_model_fit`；输出生成/拟合路径修复（`res.outputs` 优先）。
- **DAE**：
  - 新增 `kind:"dae"`，`dae.residuals` + `dae.initial_derivative`，用 `decic` 一致化初值后 `ode15i` 解全隐式 DAE；
  - 质量矩阵 DAE 支持 `bma_model_fit` 的 `mass_matrix` 选项（`simulatePredictions` 透传）。
- **SDE/SSA**：`bma_advanced_solve` 新增 `method:"ssa"`，表达式 propensity 的精确 Gillespie direct-method 随机模拟（mean/std/paths）；原有 `sde` Euler-Maruyama 保留。
- **测试**：DDE 增加 ddesd/ddensd/fit/identifiability/codegen；BVP 加 fit/identifiability；DAE 加质量矩阵 fit 与 `test_dae_implicit`（ode15i fit）；advanced 加 SSA。

### Notes
- `ode15i` 是通用全隐式形式，但实际可靠范围仍以 index-1 为主；任意高阶 DAE 仍需人工指标约化（index reduction）。
- 中性 DDE 的 `ddensd` 只给导数延迟，不能直接使用 `delay(S,tau)`；用 `delay_deriv(S,tau)`。`time.start` 必须大于导数延迟。
- DDE/BVP 的 fit 是仿真目标优化，不是解析灵敏度；参数多/延迟大时计算量大，报告需说明。
- 高级 PDE（任意 CAD、各向异性/非线性、PDE 特征值）仍不做。

## [0.9.0] - 2026-11-18

### Added
- **DDE**：新增 `kind:"dde"`，顶层 `delays:[{id,lag,unit}]`；速率表达式用 `delay(S,tau)`；`bma_model_validate` 校验，`bma_model_simulate` 用 `dde23` 解常量延迟。v1 要求 delay 单位与 `time.unit` 一致（不做静默换算），只支持 expression 速率；DDE 暂不支持 analyze/fit/codegen。
- **BVP**：新增 `kind:"bvp"`，`domain:{x0,x1,n}` + `bc:[{side:"left"|"right",expression}]`；`bvp4c` 解边值问题，输出空间剖面；BC 数量必须等于变量数。
- **DAE**：`bma_model_simulate` 新增 `options.mass_matrix`（N×N），用 `ode15s` 的 `Mass/MassSingular` 解线性隐式 DAE；奇异质量矩阵要求初值满足代数约束。
- **高级求解工具 `bma_advanced_solve`**（第 20 个工具，heavy worker）：
  - `system_id`：CSV + `tfest`/`ssest`/`arx` 黑箱系统辨识，返回 fit% 与对比图；
  - `symbolic`：`dsolve` 闭式 ODE 解，返回表达式/LaTeX；
  - `sde`：drift/diffusion 表达式的 Euler-Maruyama 随机模拟，返回 mean/std/paths。
- **回归**：`test_dde_simulate`（dde23 + dispatch + 延迟单位门）、`test_dae_mass`（质量矩阵 + 约束）、`test_bvp_simulate`（Poisson 解析解 + BC 门）、`test_advanced_solve`（dsolve/tfest/sde + dispatch）。

### Notes
- 高级 PDE（任意 CAD、各向异性/非线性系数、3D 复杂几何、PDE 特征值）仍不在一等支持范围；DAE 目前是常质量矩阵线性隐式形式，不是任意高指数 DAE。
- DDE/BVP 不进入 `bma_model_fit`/identifiability（fit 明确报 `bma:fit:unsupportedKind`）；DDE/BVP 代码生成也明确拒绝。
- 模型规格 schema 增加 `dde`/`bvp` 两种 kind；ODE/MOL/2D/3D PDE 行为保持兼容。

## [0.8.6] - 2026-11-18

### Added
- **经典形式图**：`bma_model_simulate` 对 2 状态/2 输出模型自动同时生成时间序列与相平面图；`options_json:{"plots":["phase"]}` 可只出相图，`phase_x`/`phase_y` 可指定轴。
- **极限环可视化**：`bma.plot.phase` 默认丢弃前 40% 瞬态，在尾部找最后一个平均穿越周期，用粗蓝线画出闭合环；检测不到周期时加粗后段并标“后段轨迹”，不会把瞬态硬说成极限环。相图仍保留完整轨迹（灰细线）、起点/终点与图例。
- **经典形式选择**：preset G7/G9 与 `bio-modeling-workflow`、`bio-model-report` 明确：振荡/极限环→相图（非仅时间序列）；剂量响应→剂量-响应曲线；双稳/开关→相图/稳态；酶动力学→v-S/抑制曲线；时空 PDE→场快照。
- **去重**：继续使用 0.8.5 的 report 内容哈希去重；同一经典图只出现一次，§11 与 extra sections 不重复。

### Tests
- `test_plot_outputs.m` 增加 Selkov 极限环：生成 `phase_limit_cycle.png`（163 KB），并验证 `model.simulate` dispatch 对 2 状态模型自动产生 2 张图（timeseries+phase）。
- 完整套件 **29/29 PASS（456.4 s）**。

### Notes
- 只改绘图/分发/preset/docs 与测试，模型规格与求解逻辑不变；按 SemVer 记 PATCH 0.8.6。
- 3 状态以上振荡模型默认不自动加投影相图；需要时显式传 `plots:["phase"]` 与 `phase_x/phase_y`。

## [0.8.5] - 2026-11-16

### Fixed
- **report 图片重复**：`collectFigures` 不再回扫 `report/figures`（该目录是 extra section 的输出副本）；extra section 引用的图片按**源路径 + 内容 SHA-256** 从 §11“图表”排除；同一图片即使以不同文件名/目录出现也只嵌入一次；不同图同名时用内容哈希后缀避免覆盖。
- **大图溢出横宽**：CSS 增加全局 `img{max-width:100%;height:auto;}`；Markdown 表格增加 `table-layout:fixed` 与 `td img{max-width:100%}`，原图/复现图并排时不会撑破 1080px 页面。
- **测试**：新增 `matlab/tests/test_report_images.m`：shared 图（extra section 引用）+ 同名副本（artifacts）+ 独立 model/artifact 图，断言报告只有 3 个唯一 data URI、§11 不重复、CSS 含 max-width/fixed layout；**PASS**。
- report 的 extra section 图片源路径现在由 `prepareExtraBody` 返回，供 `collectFigures` 做去重；图数量/`figures_used` 不会因扫描报告输出目录而膨胀。

### Notes
- 只改 `bma.report.build` 与测试；工具名/spec/MATLAB 求解不变；按 SemVer 记 PATCH 0.8.5。
- 旧报告不会自动变化；需要重新调用 `bma_report_build` 生成新 report。

## [0.8.4] - 2026-11-15

### Added
- **文献图复现成为强制工作流**：G1 除证据表外必须读 `figures/figures.json` 与图注，登记每张图/panel 的 caption、page、图片路径、x/y 轴/单位、实验条件与报道趋势/数值；无法抽图时记录“原图不可得”。
- **G2.5 文献图目标**：先于建模/仿真，从图清单挑出与模型可观测量对应的必复现 panel（时间过程、剂量响应、空间剖面、相图），写明条件、模型输出与判据（digitized 点的 RMSE/相对误差/R²，或定性方向/排序/峰值时间/平台）；示意图/方法图可标“不复现”并说明。
- **G7 条件对齐**：仿真必须使用文献图的时间窗/剂量/空间范围/单位，生成 `<run_dir>/figures/reproduction/` 下相同坐标/图例/轴范围的对照图；禁止用通用模拟图冒充文献图。
- **G9 文献图复现矩阵**：报告逐 panel 列出 图号/caption → 条件/模型输出 → 原图/复现图并排 → 判据/状态（quantitative/qualitative/not_reproduced）→ 局限；失败 panel 也必须列出，不能只报成功的图。
- preset/skills（`bio-modeling-workflow`、`bio-model-report`）与 `docs/MODELING_METHODOLOGY` 同步；明确没有 digitized 数据时只能标 qualitative，不得写“定量一致”。

### Notes
- 只改 agent 提示词、skills 与文档；工具面/模型规格/MATLAB 计算逻辑不变；按 SemVer 记 PATCH 0.8.4。
- 图的复现仍受原图可读性、矢量图未栅格化、参数/条件缺失限制；报告必须如实列出 not_reproduced，而不是用泛泛的“趋势一致”替代。

## [0.8.3] - 2026-11-15

### Added
- **MATLAB 后端空闲自动回收**：插件记录每个 work_dir 的 control/worker 对，最后一次 `bma_*` 调用结束后启动 idle 计时；默认 **300 s** 无调用即依次 `stop()` control+worker，删除 bridge 对，下一次调用惰性重启。计时器 `unref()`，不会单独拖住 DSH 进程。
- **`BMA_IDLE_SHUTDOWN_SECONDS`**：环境变量调整空闲秒数（上限 3600；`0` 关闭自动回收）。默认 300 s。
- **DSH 插件 dispose 清理**：`ctx.effect` 在插件卸载/DSH 退出时停止所有已知 MATLAB 后端，避免孤儿进程。
- preset G0/G9 与 `matlab_status` 工具说明：自动关闭是正常资源回收；不要手动 `taskkill` MATLAB；若需立即释放可设小空闲值或结束会话。
- 新测试 `bridge/test/idle-shutdown.test.mjs`：用 2 s 空闲值启动真实 control+worker，验证两者自动退出；**PASS**。

### Notes
- 不改工具名/必填参数、模型规格或 MATLAB 计算逻辑；按 SemVer 记 PATCH 0.8.3。
- 默认 300 s 是“任务结束后释放资源”与“避免频繁冷启动（20–120 s）”的折中；用户可设 `BMA_IDLE_SHUTDOWN_SECONDS=60` 等更短值。

## [0.8.2] - 2026-11-15

### Added
- **G6.5 求解器前置门（A2/A3）**：任何自写 Newton/Picard/定点/`fsolve`/`fmincon` 包装、时间/参数/延拓循环、自建 FEM/PDE 装配，在写循环之前必须先做 A2 雅可比方向导数校验与 A3 方程残差验收，并写入 `artifacts/solver_preflight.json`。
- **A2**：`eps=1e-8*max(1,norm(u))`, `rng(0)`, `du=randn(n,1)`；`err=||R(u+eps*du)-R(u)-eps*J*du||/||R(u+eps*du)||`；目标 `<1e-8`，`1e-8~1e-5` 复测，`>1e-5` 判失败；J 与 R 必须同源。
- **A3**：只以归一化方程残差 `||R(u)||/max(||F||,||K||*||u_ref||,realmin)` 验收，`<=1e-6` 才接受；正性钳位/截断后重算 `R(u_clamped)`；禁止用 `||u_new-u||`、`|r|/c_amb` 或单纯 exitflag。
- preset 与 `bio-modeling-workflow`/`matlab-modeling-troubleshooting` skills 增加强制预检步骤与 MATLAB 模板；KB 的 `numerical_convergence_checklist` 与 `matlab_pde_toolbox_pitfalls` 更新为 0.8.2，新增 A2/A3 公式、诊断与反例。
- 预检失败时禁止写求解循环、禁止参数扫描/拟合；先修装配/边界/符号/权重。PDE Toolbox 内置 `solvepde` 无自定义 J 时，A2 用制造解/无源解析对照，A3 仍用残差或制造解误差。

### Notes
- 本次只改 agent 提示词、skills 与知识库，不改 MATLAB 工具面/模型规格/求解器代码；按 SemVer 记 PATCH 0.8.2。
- 来源：`E:\matlab建模\胰岛\NUMERICAL_PITFALLS.md` 的 A2/A3；未引入任何模型/复现结论。

## [0.8.1] - 2026-11-14

### Fixed
- **任务列表结束仍显示未处理**：会话日志显示 agent 只在开头调用一次 `todo_write`，之后质量门/工具调用都不再更新；DSH 的 `todo` projection 按“整表替换 + turn/end 保留最后快照”工作，因此旧列表一直留在 UI。
- preset 新增“任务列表纪律（强制，每次会话）”：G0 前建表；每完成一个质量门立即重发完整列表；失败/跳过项改成 completed 并注明原因或删除；最终回答前必须最后一次 `todo_write`，确认 `0 pending, 0 in progress` 才可结束。
- `bio-modeling-workflow` skill 增加步骤 0（建表）与步骤 13（收尾清零），与 preset 同步。

### Notes
- 这是 agent 行为/提示词修复，不改工具面、模型规格或 MATLAB 后端；按 SemVer 记 PATCH 0.8.1。
- 任务列表仍由 DSH 内置 `@deepseek-ai/dsh-tool-todo` 管理；子代理各自维护自己的列表，不共享。

## [0.8.0] - 2026-11-14

让 agent 在合适场景**直接使用 MATLAB PDE Toolbox**，不再把所有 PDE 都展开成 ODE。按 `docs/VERSIONING.md` 记 **MINOR**：新增可选 `bma_pde_simulate` 工具、`kind:"pde"` 的 2D/3D 原生子路径与可选字段；旧 ODE 与 1D MOL 行为不变。

### Added
- **`bma_pde_simulate`（第 19 个工具）**：`kind:"pde"` + `pde.dim=2|3` + `pde.solver="toolbox"`，直接 `createpde -> geometry -> generateMesh -> specifyCoefficients -> applyBoundaryCondition -> setInitialConditions -> solvepde`，不转 ODE。
- **2D 几何**：`rectangle`（size）、`circle`（radius）、`polygon`（points）；**3D**：`box`（size，结构化四面体 mesh）与 `stl`（`domain.file`，PDE Toolbox `importGeometry`；需有效闭合 STL，CI 覆盖 box，STL 未作黄金值）。
- **物理与边界**：各向同性扩散 `c` 按物种列向量（多组分）；局部反应/源项 `f = S*rates` 支持 mass_action / michaelis_menten / hill / constant / expression；Dirichlet 与零通量 Neumann；2D `edge`、3D `face`，`"all"` 或编号。
- **输出/预算**：`pde.probes` 观测点（最近节点时间序列）、`field_stats`（max/min/mean/integral）、CSV、PNG；`max_dof`/`max_seconds` 预算门与 elapsed 报告。
- **Agent 决策**：preset/skill 明确“1D / 需要 fit/identifiability/analyze → MOL；真正 2D/3D / 非规则几何 / 场输出且预算允许 → PDE Toolbox”；原生 PDE 结果不能直接喂 `bma_model_fit` / `bma_model_identifiability`。
- **校验**：`bma_model_validate` 对 `pde.dim>=2` 路由到 `bma.pde.validate`（几何/网格/边界/扩散/许可），返回原生 PDE 专用 summary。
- **测试**：`matlab/tests/test_pde_toolbox.m` 覆盖 2D rectangle 瞬态/CSV/PNG、双组分、circle、3D box、max_dof 预算门；`bridge/test/plugin-smoke.mjs` 增加 2D 原生工具调用（19/19 注册）。

### Changed
- `bma.spec.validate`：`pde.dim>=2` 或 `pde.solver="toolbox"` 不再调用 MOL expand；走原生校验。
- `bma.server.dispatch`：新增 `pde.simulate`；`model.simulate` 在 2D 原生 spec 上自动路由到 `bma.pde.simulate`。
- `bridge/lib/index.js`：`pde.simulate` 加入 heavy worker 方法集；control 仍只做轻调用。
- 工具面从 18 增至 19；旧工具名/参数不变。

### Known limitations
- 原生 PDE 路径不做参数拟合/可辨识性；需要时用 1D MOL 降维，或在报告中明确“未做参数估计”。
- 3D `box` 用结构化四面体网格（不是 CAD 几何）；复杂 3D 需 STL。`stl` 的边界编号由几何导入决定；CI 只覆盖 `box`，STL 需有效闭合文件并调 `hmax`，不能假定一次导入即成功。
- 尚不支持非线性/各向异性张量 `c`、对流项、非零 Neumann 通量、移动边界、DAE+PDE；这些需后续版本。
- `field_stats` 的 `integral` 用“节点平均 × 总体积/面积”近似；严格积分需后续单元级求积。
- 2D/3D 原生路径没有 `bma_model_analyze` 的守恒/稳态符号分析；用 field/probe 与 steady solve 代替。

## [0.7.0] - 2026-11-14

按 `E:\matlab建模\生物膜\issues\0001-bma-pde-support.md` 实现 **PDE spec → MOL ODE spec** 编译器。按 `docs/VERSIONING.md` 记 **MINOR**：`kind:"pde"` 与 `pde` 子树是新增可选字段，旧 ODE 规格行为不变，工具名/必填参数不变。

### Added
- **`kind:"pde"` + `bma.spec.pde.expand`**：1D 规则几何 `slab`/`cylinder`/`sphere`，uniform 网格；编译期展开为节点状态 `C_1..C_n`，下游 simulate/fit/identifiability/validate/report/codegen 零改动复用。
- **有限体积算子 `bma.spec.pde.fvOps`**：面/体积系数、Dirichlet 半细胞系数；cylinder/sphere 使用面积/体积加权，避免把径向网格当成 slab。
- **PDE 子树**：`{dim:1, domain:{geometry,extent,grid,approximation,zones?}, diffusion:[{species,coeff}], bc:[x0,x1], discretization?}`；支持 Dirichlet（参数/数值）与零通量 Neumann；De 按 length²/time 转换到 extent/time 单位。
- **输出语法 `bma.spec.pde.rewriteExpression`**：`C[i]`、`max(C)`、`min(C)`、`mean(C)`、`mean_over_domain(C)`、`integral(C)`；`argmax(C)` 明确抛 `BMA_PDE_UNSUPPORTEDOUTPUT`。
- **Gap A**：`initial:{param:"p0"}` 或 `initial:{expression:"p0*2"}` 在 validate/compile 中解析；ODE 与 PDE 都支持，不再静默变成 0。`normalize` 保留 param/expression。
- **报告/模型卡/codegen**：报告新增“2B. PDE 离散与边界条件”并写入 approximation 限制；`m.pde` / model card `pde` 记录 geometry/n/dx/faces/expander_version/sha256；codegen 生成展开后的 `_ode.m` 与记录 PDE 元数据的 `<name>_pde.m`。
- **黄金值测试 `matlab/tests/test_model_pde.m`**：G1 零阶 slab 耗尽支、G2 全穿透支、G3 sphere 一阶（n=256 FV 收敛）、G4 Monod 柱 C1/C16/mu（与参考 run 0.5% 内）；PDE 量纲、initial.param、报告小节；1/1 PASS。
- **PDE fixtures**：`tests/fixtures/upgrade/pde/*.json`（4 个规格）。

### Changed
- `bma.spec.validate`：接受 `kind:"pde"`；先做 PDE 子树/单位/网格/BC 检查，再展开为 ODE 复用完整校验；`normalized_spec` 保持 PDE 规格。
- `bma.spec.checkUnits`：PDE 规格先展开再走 ODE 量纲引擎；`bma.spec.compile` 检测 pde 后编译展开模型并恢复 `m.kind/m.pde/m.spec`。
- `bma.spec.normalize`：initial 保留 `param/expression`；`bma.spec.validate` initial 分支支持参数/表达式并检查未知参数。
- `bma.codegen.modelCard` 写入 `pde` 元数据；报告 `pdeHtml/pdeMd` 渲染网格/边界/近似。

### Fixed
- 球坐标/柱坐标扩散面反应原先只写一对 ±1 化学计量，导致两个相邻单元体积不同时通量不守恒；现在每个单元各写一条面反应，按各自体积加权。
- `De` 单位与 time.unit 不同（如 `um^2/s` + `h`）时缺少换算因子；现在按 kb/units.json factor 计算 `conv` 并嵌入速率。
- PDE 输出的 `C[i]` 越界、未知场统计量、2D/非 uniform 网格、非零 Neumann 通量均给出明确错误，而不是静默降级。

### Known limitations
- 仅 1D 规则几何（slab/cylinder/sphere）+ uniform 网格；2D 矩形、非结构网格、自由边界、对流/变张量扩散、DAE+PDE 不在 v1。
- `argmax(C)` 作为标量时间序列输出不支持；需要后处理。
- G3 的 FV n=256 与解析/参考径向解差约 0.5–0.8%（离散误差）；报告应记录网格/收敛，不应宣称与解析解逐位一致。
- PDE 初始/边界只支持 1D 规则网格上的标量 Dirichlet/零通量 Neumann；非零 Neumann 需后续版本。

## [0.6.0] - 2026-11-14

彻底隔离 MATLAB 单线程卡死：把后端拆成 **control server** 与 **heavy worker** 两个独立进程，并修复 0.5.0 遗留的启动/取消边界问题。按 `docs/VERSIONING.md` 记 **MINOR**：工具名与必填参数不变，新增可选 `serverSubdir`、worker health 字段与测试资产。

### Added
- **heavy worker 进程（I1 根治）**：`bma.server.start(workDir, token, struct('serverSubdir','worker/server'))` 在 `<work_dir>/.bma/worker/server` 启动第二个 MATLAB；`matlab_status` 并行启动/检查 control+worker，返回 `worker: idle|BUSY pid=...`、worker queue/last_timeout。重调用（literature/analyze/simulate/fit/identifiability/validation/report/codegen）走 worker，control 保持可响应。
- **worker 生命周期**：`bma_cancel(hard=true)` 默认只杀 busy worker（不等待新 MATLAB 启动，避免 cancel 自己卡在冷启动）；worker 超时同样只杀当前进程，下一次重调用惰性启动新 worker；control 继续 status/kb/run/validate。两个进程使用各自的 `.tmp` pref/temp/home（worker 为 `.tmp/worker-server/`），不共享 prefdir。
- **状态可观测**：`state.json`/`server.info` 增加 `server_subdir`、`last_method`；worker 健康快照独立；`health()` 不再把自身 `server.info` 误报为 BUSY。
- **回归资产**：`bridge/test/worker-isolation.test.mjs`（15 断言：analyze 走 worker、worker 阻塞时 control 138 ms 响应、cancel 只杀 worker、replacement 惰性启动）；`bridge/test/plugin-smoke.mjs` 现在停止 control+worker。

### Changed
- `matlab_status` 超时 240 s，首次并行启动两个 MATLAB（20–120 s）；摘要分 control/worker 两段。
- `bma_cancel` 返回 `worker`/`control` 两份 cancelled/killed/restarts_on_next_call/method/health（不再声称同步重启）。
- `bridge-client` 支持 `serverSubdir`，请求带 `server_subdir`；`_spawnServer` 按 server 角色隔离 runtime 目录；`restart` 清理陈旧 `cancel.flag`，避免下一次重调用被误取消。
- 文档/技能/preset 更新：control+worker 拓扑、worker busy 判读、只杀 worker + 惰性重启、调试路径。

### Fixed
- `bma.server.start` 的 `maxIdleSeconds=0` 被当成“立即 idle 退出”，E2E/长驻服务启动即停；现在 `<=0` 表示不设 idle 超时。
- `tool_layer_e2e.ps1 -StartServer` 在沙箱下 `-batch` 引号/pref 重定向问题；现在用 `ProcessStartInfo` + 独立 pref/temp/home。
- worker 重启后全局 `cancel.flag` 残留导致后续 Sobol 误取消。
- `bma_cancel` 对空闲 worker 也写 cancel flag 的副作用；现在空闲时直接返回。

### Tests
- MATLAB 完整套件 **26/26 PASS（1121.4 s）**；0.5.0 回归 1/1；worker isolation 14/14；插件冒烟 18/18；工具层 E2E 31/31（见 docs/ACCEPTANCE.md §7.10–7.11）。
- 说明：完整套件 1121 s 主要来自 fit/validation 的计算量（单测 `test_validate_suite` 253 s），不是死锁；worker 架构保证这些慢任务不冻结 control。

### Known limitations
- 两个 MATLAB 进程增加内存/启动开销；首次 `matlab_status` 约 20–120 s。
- worker 仍可能被不可中断 builtin 占住；此时只能 cancel/杀 worker，下一次重调用重新启动，丢失该次部分计算，但 control 不受影响。
- SimBiology `.sbproj` 在沙箱下仍按环境限制跳过保存（模型构建成功）。
- 双栏 PDF 栏内重排、PDE 原生 kind、宿主 ACL 仍按 0.5.0 的已知限制处理。

## [0.5.0] - 2026-11-13

按 `tests/fixtures/upgrade/AGENT_ISSUE_buchwald2009.md`（来源会话：无血管胰岛氧输运复现，工作目录 `E:\matlab建模\胰岛`，agent 0.4.0）升级。重点是“卡死可恢复、降级有记录、报告自包含、数值结果可自检”，而不是继续增加模型表达力。

### Added
- **`bma_cancel`（I1/U1.1）**：先写 `cancel.flag`（Sobol/fit 在检查点协作退出），`grace_seconds` 后仍运行则杀进程并重启 MATLAB；返回 `cancelled/restarted/method/health`。工具绕过串行调用队列，因此可以取消正在阻塞的调用。
- **`matlab_status` 健康快照（I1/U1.3）**：新增 `server_alive/busy/current_call/busy_ms/queue_depth/last_timeout/last_error/restarts/workspace_writable`；忙碌时直接返回快照，不再排队等 `server.info`。MATLAB `state.json`/`server.info` 同步记录 busy/current_call/queue/last_call/last_error。
- **analyze 符号难度预判与数值降级（I1/U1.2）**：`steadyStates` 在符号求解前计算静态复杂度（状态数、状态乘积、有理项、幂、超越/护栏函数）；默认 `symbolic_max_states=6`、`symbolic_max_score=12`，超限直接走数值多起点，返回 `analysis.symbolic_skipped/reason/complexity`、`analysis_mode="numeric_fallback"`。数值多起点受 `numeric_budget_seconds`（默认 120 s）限制；仍可用 `symbolic:"on"` 强制。
- **`bma_artifact_import`（I2/I5）**：把 run_dir 外文件/目录复制到 `<run_dir>/artifacts/`，写 `artifacts.json`（name/kind/rel_path/bytes/sha256），用于沙箱里 MATLAB 批处理只能写外部目录的场景。
- **`bma_gate_waive`（I7）**：写 `<run_dir>/gates.json`（gate/reason/substitute/evidence/recorded_at/agent_version）；报告新增“4B. 质量门与豁免（显式记录）”章节，model card 增加 `gates.waivers`，局限性自动引用。
- **报告图片与路径（I5）**：`extra_sections_json` 接受 `.json`/`.md` 文件路径；Markdown `![alt](path)` 渲染为 `<img>`，本地图片复制到 `report/figures/` 并 base64 内嵌，`report.md` 使用相对路径；缺失/远程/不支持图片进入 `warnings`。`collectFigures` 支持 jpg/jpeg/gif/webp 并扫描 `artifacts/`。
- **KB `matlab_pde_toolbox_pitfalls`（I4）**：8 类 decsg/系数/源项/相切/只读 SolverOptions/assembleFEMatrices 静默陷阱，附反应体积、无源检验、方向检验、解析对照的修复写法。
- **KB `numerical_convergence_checklist`（I8）**：收敛≠物理正确；归一化残差、守恒、方向性、解析极限、网格收敛阶与证据落盘清单。
- **双栏 PDF 置信度（I6/U6.2）**：`sectionize` 为每个 section 增加 `section_confidence`（high/medium/low）；ingest 汇总 `section_confidence/low_confidence_sections/low_confidence_ratio`，低置信度时给出明确 warning，提示回 `text.txt` 核对；句级 `sentence_id` 保持可用。
- **回归资产**：`matlab/tests/test_upgrade_050.m`（6 组：analyze 降级、extra_sections 路径/图片、artifact import+RPC、gate waiver+RPC、section confidence、KB 检索）；`bridge/test/resilience.test.mjs`（超时不重试/重启/健康/cancel 9 断言）。

### Changed
- **超时语义（I1）**：`BMA_TIMEOUT` 不再被桥接自动重试；改为重启服务并立即返回结构化 `details{method,timeout_ms,elapsed_ms,restarted:true,retried:false}`。`BMA_SERVER_EXITED/AUTH/START_TIMEOUT` 仍重试一次。新增 `BMA_SERVER_UNHEALTHY`、`BMA_CANCELLED`。
- `bma_model_analyze` 工具摘要显示 `analysis_mode`、`symbolic.skipped/reason/complexity`、numeric budget；`options_json` 文档补齐 symbolic/预算参数。
- `bma_report_build` 的 `extra_sections` 正文/图片/warnings 处理重写；报告图 CSS 支持多种 MIME。
- `run` 布局新增 `artifacts/`；`bma.run.artifact` 支持 `kind="artifacts"`。
- preset persona 与 4 个 skills 更新：G0 沙箱 preflight、G6 数值降级/豁免、G8 超时后先 cancel、G9 artifact import/图片自包含；troubleshooting 增加 ACL/执行策略/PDE 自检。
- `bridge/package.json` 的 `files` 补齐 `lib/version.js`、`lib/rpc-cli.mjs`、`lib/server-keeper.mjs`，避免打包安装时缺文件。

### Fixed
- `extra_sections_json` 传文件路径被工具层当 JSON 解析而报 `invalid ... not valid JSON`（文档承诺与实际不符）。
- Markdown 图片 `![]()` 被渲染成 `<a href>` 链接、报告里看不到图；run_dir 外绝对路径图片不内嵌。
- 符号求解含 min/max 护栏时，候选解只写 `candidates` 未写 `candMethods/candResiduals/candCons`，后续筛选可能下标错位。
- `emptySections` 未包含新增 `section_confidence` 字段，导致 `sectionize` 的 struct 数组赋值报 `MATLAB:heterogeneousStrucAssignment`。
- `matlab_status` 摘要重复打印 `project root`。
- `run.import_artifact`/`run.waive_gate` 的 dispatch 路径与工具层参数名已对齐（测试覆盖）。

### Known limitations
- 双栏 PDF 的**栏内重排**未实现（Text Analytics 不暴露 x 坐标）；0.5.0 只提供低置信度标记与 warning。
- `SetNamedSecurityInfoW failed`/pwsh 执行策略是 DSH 沙箱/主机层问题；agent 提供 preflight、替代工作流与文档，不能代替宿主修复。
- MATLAB PDE 不是 `bma.modelSpec.v1` 原生 kind；KB/自检模板是知识层支持，自建 FEM 仍需 agent 手工执行并导入产物。
- `bma_cancel(hard=true)` 通过重启中止不可中断的 builtin，会丢弃该次调用的部分计算；协作取消只在 Sobol/fit 检查点生效。
- `symbolic:"on"` 仍可能在高维非线性模型上长时间不返回；只建议小模型使用。

## [0.4.0] - 2026-11-12

完成 ISS-12（文献插图/句子级引用），并补齐 ingest 的引用语义。

### Added
- **PDF 位图插图抽取（ISS-12）**：新增 `bma.io.extractPdfFigures`，纯 MATLAB 实现，无需 Python/PDFBox：
  - `DCTDecode` 直接导出 `.jpg`；`FlateDecode` 用 `java.util.zip.Inflater` 解压后导出 `.png`；
  - 支持 8 位 DeviceRGB/DeviceGray/DeviceCMYK/ICCBased、1 位灰度、PNG Predictor 10–15；
  - 支持 `/Indexed` 调色板（数组型 ColorSpace 不再误判为 RGB）；
  - 跳过空白/软掩膜图，限制最多 40 图、单图 25MB；页号按 Page 对象顺序估算，图注用正文 “Fig. N” 做 best-effort 匹配；
  - 明确告警：矢量图、JPX/CCITT、扫描版 PDF 无法在无外部渲染器时栅格化（返回 0 图 + warning，而不是假装成功）。
- **句子级引用（ISS-12）**：新增 `bma.io.sentenceize`，每个 section 增加 `sentences`（`section#sN`、绝对 char_start/char_end），ingest 写 `sentences.json`；句子切分跳过小数（3.5）、常见缩写（Fig./Eq./et al./e.g.）并剔除标题行。
- **数字→句子溯源**：`literature.ingest` 为每个 number 写 `sentence_id`；数字/句子偏移均可回取原文。工具摘要现在显示 section/sentence/figure 与每个数字的 sentence_id。
- **跨行下标符号合并**：`ks\n2 = 3.5e-4` 这类 PDF 断行可恢复为 `ks2`（新增 `symbolAcrossLineBreak`）。

### Changed
- `literature.ingest` 默认对 PDF 抽图（`ExtractFigures=true`，可用选项关闭），产物新增 `figures/`、`figures.json`、`sentences.json`；返回新增 `sentence_count/sentences_path/figure_count/figures_path/figure_warnings`。
- `bma_literature_ingest` 工具描述与摘要更新，明确“位图可抽、矢量/JPX 需外部渲染器”。

### Tests
- 新增 `matlab/tests/test_io_figures.m`：真实 PDF 抽 3 张位图 + 尺寸/清单校验；矢量 PDF 0 图 + 告警；ingest 集成；
- 新增 `matlab/tests/test_io_sentences.m`：93 个句子 id 唯一、偏移可回取、87/87 数字带 sentence_id、跨行 `ks2` 恢复；均 PASS；IO 套件 7/7 通过。

### Known limitations
- 纯矢量图 PDF（如 `s00421-026-06316-4.pdf`）无位图可抽，返回 0 图 + 显式 warning；要栅格化需要外部渲染器（PyMuPDF/PDFBox/Ghostscript），当前环境未安装。
- 图注按 `Fig. N` 与抽取顺序 best-effort 配对；多子图/非连续编号可能错位，引用时应人工核对。

## [0.3.0] - 2026-11-12

按 `tests/fixtures/upgrade/ISSUE_bma_agent_upgrade.md`（来源会话 session-10cc77dd，Mader 2003 肌肉能量代谢复现）升级；重点是“不卡死、不静默丢数据、能表达平衡态模型”。

### Added
- **Algebraic helper variables（ISS-03）**：`variables[].kind="algebraic"`（或 `algebraic:true`）+ `expression`，在编译期按依赖拓扑展开为 states/parameters 表达式后内联到速率/输出；不进入 ODE 状态、S 矩阵与守恒律。支持链式引用与循环检测（`bma:spec:spec_cycle`）；展开长度上限 20k，超出时提示拆分。
- **signed 变量（ISS-09）**：`variables[].signed=true` 的变量不触发“负浓度”告警（ΔG 等热力学量）。
- **Sobol 预算与取消（ISS-01）**：`bma.fit.sensitivity` 默认 `method='local'`；`sobol_n` 默认 64；执行前用一次基准仿真估算 `N*(P+2)` 成本，超过 `budget_seconds`（默认 120 s）直接跳过并返回 `skipped/budget/suggestion`（`force=true` 可强制）；支持 `max_seconds` 总墙钟上限、`max_sample_seconds` 单样本上限、`progress_path` 进度 JSON、`<work_dir>/.bma/server/cancel.flag` 协作取消；超时返回 `partial` 部分结果。ODE 积分增加墙钟 Events 守卫，坏样本快速失败为 NaN。
- **多工况对比图（ISS-10）**：新增 `bma.plot.cases`；`simulate_cases` 现在实际生成 `cases_<id>.png` 并把 `comparison_figure` 写入结果。
- **热力学/功率/压强/质量摩尔浓度单位（ISS-08）**：kb/units.json 新增 J/kJ/J·mol⁻¹/kJ·mol⁻¹/W/W·kg⁻¹/Pa/kPa/mmHg/mol·kg⁻¹/mmol·kg⁻¹ 等维度；核心量纲表支持 energy/power/pressure/molar_energy/specific_power/molality。
- **fit 反馈（ISS-14）**：`solver_info` 每个起点的 sse/exitflag/iterations/converged/seconds 全量返回；参数表工具侧不再截断（最多 50 行），CI/固定/撞界信息保留。
- **profile-on-request（ISS-11）**：`bma_model_identifiability` 传 `options.param` 且有数据时实际执行剖面似然并把 `profile` 结果/路径写入返回；无法执行时明确给出 `profile_requested/profile_reason`。
- 新增 `matlab/tests/test_upgrade_features.m`（aux/signed/units/guards/budget/report extras）覆盖上述能力。

### Changed
- **报告（ISS-04/05）**：`extra_sections` 接受 `{title, markdown/body/content/text/file}` 与文件路径；正文完整渲染进 HTML/Markdown（支持标题/列表/表格/代码/粗体/链接）；多 `evidence` 参数不再崩溃，模型卡与参数表逐条渲染；空正文给出 warning。
- **仿真输出（ISS-06）**：dispatch 的 `timeseries.csv` 现在同时写 states 与 outputs；结果增加 `outputs_final` 与 `series_columns`；仿真图按 `timeseries_<sim_id>.png` 命名，支持 `options.outputs` 选择输出。
- **护栏剥离（ISS-07）**：分析含 min/max 的模型时，对纯数值护栏自动剥离后尝试符号稳态（`guard_substitution.stripped`），数值稳态仍用原始 RHS；可用 `options.substitute_guards` 控制。
- **RPC 健壮性（ISS-02）**：server 启动清理陈旧 inbox/outbox/claims/done 与 cancel.flag；桥接层用 PID 判活（无法探测时仅信任 15 s 内心跳），重启时清理 2 分钟前的陈旧请求；新增桥接 `cancel()`；`matlab_status` 超时 180 s 并在服务死亡时快速重启而非等满超时。
- **bounds 告警（ISS-13）**：`estimate=false` 的参数保留 bounds 不再被建议删除，明确说明其仍用于敏感性/Sobol 抽样。
- **run_dir 一致性（ISS-11）**：fit.estimate/profile/identifiability 均显式使用请求的 run_dir；报告/敏感性/参数表路径回显一致。
- 工具层：`bma_model_sensitivity`/`bma_model_analyze` 增加 `options_json`；sensitivity 摘要显示预算/跳过/取消/部分结果；simulate 摘要显示 outputs_final 与 CSV 列。

### Fixed
- 多 evidence（≥2 条）时 model card 构建崩溃（`struct('evidence', cell)` 被展开为 struct array）。
- `server.info` 在 MATLAB 死亡但心跳未过期时误判存活、导致调用等满超时。
- 内置 ODE 积分无墙钟上限，坏样本可长时间占用 MATLAB。
- `extra_sections` 的 `markdown` 字段被静默丢弃（只写标题）。

### Not included / 已知残留
- **ISS-12（文献 PDF 插图抽取、句子级引用、跨行下标合并）尚未实现**：当前 `literature_ingest` 仍只解析文本/表格，不抽 PDF 位图；建议下一版单独做。已在 issue 记录中标注。
- 代数变量目前仅支持在 `expression` 速率与 output 表达式中使用；不得出现在 `stoichiometry`、mass_action 的 species 列表或作为 ODE 状态。
- 数值护栏剥离只处理“一侧为纯数值常数”的 min/max；非数值护栏（min(x,y)）仍会跳过符号求解并告警。
- 仿真单样本墙钟守卫依赖 ODE Events（MATLAB R2024a 可用）；极端病态模型仍可能在单步内耗时较久，但总 Sobol 成本有上限且可取消。

## [0.2.1] - 2026-11-12

绘图标准化版本（无工具/规格契约变更，PATCH）。

### Added
- 新增 `matlab/tests/test_plot_outputs.m`：覆盖 timeseries / phase / fit / profile / sensitivity 五类图，断言 PNG 合法、分辨率、figure 全部关闭。

### Changed
- 所有报告图统一走 MATLAB 内置图形系统：`figure` + `plot/scatter/barh/area/yline/xline/tiledlayout/nexttile/legend/exportgraphics`；新增 `bma.plot.internal.newFigure/styleAxes` 统一白底、紧凑排版、中文字体自适应（Microsoft YaHei/SimHei 等）与 200 dpi 导出；timeseries/fit 改用 `tiledlayout`，替代 `subplot`。
- 报告 HTML 内嵌图随导出分辨率提高（示例约 120KB → 187KB）。

## [0.2.0] - 2026-11-12

版本纪律与工作区隔离版本。

### Added
- 版本纪律：`VERSION`（SemVer）为唯一来源，`bridge/package.json` 必须一致；`agent_version / bundle_version / spec_schema / matlab_version` 写入 `bma.version()`、`server.ping/info`、每次 `run.json` 与 `matlab_status` 工具输出；新增 `scripts/make_manifest.ps1`（交付文件 SHA-256 清单）、`scripts/check_agent.ps1`（版本/完整性/bundle/后端/工具冒烟自检）、`scripts/update_agent.ps1`（受控版本升级）、`scripts/check_isolation.ps1`（工作区隔离自检）。
- 工作区隔离：运行产物只写会话工作区（`<work_dir>/.bma`、`<work_dir>/.tmp`）；MATLAB 以会话工作区为 cwd，pref/temp/home 重定向到会话工作区；bridge 只写 `<work_dir>/.bma/server`；dispatch 拒绝把运行产物写到工作区之外（`BMA_WORKSPACE_ESCAPE`）。
- 隔离验证：`bridge/test/isolation.test.mjs` 在两个独立临时工作区各跑建模调用，断言产物只落各自工作区、agent 源码哈希零改动、越界 `run_dir` 被拒绝。

### Changed
- `run.json`/`server.info`/`matlab_status` 输出增加版本字段（向后兼容）。
- 文档重写：`docs/VERSIONING.md`（SemVer 语义、发布/回滚、隔离模型、兼容性契约）、`docs/USAGE.md` §8-9、README “版本与工作区隔离”。

### Removed
- 移除只读模式脚本：其 NTFS deny ACE（`(W)` 含 SYNCHRONIZE）曾导致工作区不可读、连带 DSH 启动崩溃；改为上述工作区隔离模型，不再修改文件系统权限。


## [0.1.0] - 2026-11-12

首个可交付版本。

### Added
- MATLAB 计算后端 `matlab/+bma/`：spec（模型规格 v1 校验/单位/量纲）、model（ODE 构建、守恒律、稳态/稳定性、ode15s/45 仿真）、fit（有界多起点参数估计+CI、剖面似然、Sobol/局部敏感性、可辨识性）、validate（AICc 模型选择、交叉验证、残差）、plot、report（自包含 HTML/MD/模型卡）、io（PDF/DOCX/TXT/MD/HTML 解析、数值事实抽取、表格）、run、kb、codegen、simbiology（可选）、server（文件式 JSON-RPC）、util。
- 知识库 `kb/`：13 个机制 archetype、12 条第一性原理、ontology、84 单位表；13 个可直接验证的 spec_template。
- DSH bundle `@local/dsh-bio-matlab`：agent preset「MATLAB 生物系统建模」、15 个 `bma_*` 工具、4 个 skills、MATLAB 桥（自动启动/重试/状态管理）。
- 示例与验收资产：`spec/examples/`（3 个模型+合成数据）、`tests/fixtures/literature/`（3 篇原创文献×5 格式）、`tests/e2e/`（31 项工具层 E2E、headless overlay、桌面人工验收步骤）、`docs/ACCEPTANCE.md`。

### Known limitations
- headless profile 需 `DEEPSEEK_API_KEY`；真实 LLM 正式路径为桌面 preset 会话。
- SimBiology 可选导出：模型构建、`.sbproj` 保存/回读、`sbiosimulate` 可运行；sir 示例数值等价通过，enzyme/goodwin 等价性未达 1e-3（P2 遗留），失败时生成回退 `.mat` + `export_simbio.m`。
- 酶示例数据未覆盖结合瞬态，kf/kr 个体不可辨识（报告如实记录，验收采用派生 Km/Vmax + kcat）。
- 长驻 MATLAB RPC 会话修改 `.m` 后需 `clear functions; rehash`（或重启服务）。
