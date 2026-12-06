# Version, update discipline & workspace isolation (agent 版本更新纪律与工作区隔离)

本文件定义 BioModel-MATLAB agent 的**版本语义、发布流程、工作区隔离模型与回滚方式**。任何影响对外契约的改动都必须走本流程。

## 1. 版本唯一来源

| 来源 | 内容 | 用途 |
|---|---|---|
| `VERSION` | `MAJOR.MINOR.PATCH`（如 `0.1.0`） | agent 对外版本；`bma.version()`、`server.ping/info`、`run.json`、`matlab_status` 读取 |
| `bridge/package.json` → `version` | 必须与 `VERSION` 相同 | DSH bundle 安装/升级识别 |
| `CHANGELOG.md` | 每个版本的变更条目 | 升级者阅读，必须与版本同步 |
| `MANIFEST.sha256` | 全部交付源文件的 SHA-256 | 完整性证明；`check_agent.ps1` 校验 |

每次建模的 `run.json` 都会记录 `agent_version / bundle_version / spec_schema / matlab_version`，
请在研究项目/论文中引用该版本，保证模型可复现。

## 2. SemVer 语义

| 变更类型 | 版本位 | 例子 |
|---|---|---|
| **MAJOR**：破坏性变更——工具名称/参数/返回结构不兼容、`bma.modelSpec` schema 升版且不向后兼容、preset 组成需要手工迁移、MATLAB 最低版本提高 | `X.0.0` | 把 `bma_model_fit` 的参数 `options_json` 改为对象；spec v2 |
| **MINOR**：向后兼容的新能力——新增工具/方法/知识库条目/报告小节、新增可选参数、spec v1 内新增可选字段 | `0.X.0` | 新增 `bma_model_selection`；KB 增加新 archetype |
| **PATCH**：不改契约的修复——bug fix、提示词/描述改进、性能、文档、测试 | `0.0.X` | 修 dispatch 的 `server.ping`；报告排版 |

规则：
- 工具**名称**、**必填参数**、**输出 schema 的 required 字段**、**`bma.modelSpec.v1` 必填字段**的变化一律按 MAJOR。
- 工具参数只增可选字段、返回只加字段 → MINOR。
- 任何产物格式变化（report/model_card/run.json 结构）都要在 CHANGELOG 写明并考虑 MINOR。
- 不确定时按更高版本位处理。

## 3. 发布/更新 checklist

1. 修改代码/知识库/文档；在 `CHANGELOG.md` 写好条目。
2. **升版本并封版**（自动更新 VERSION、bundle version、CHANGELOG，并生成完整性清单）：
   ```powershell
   .\scripts\update_agent.ps1 -Version 0.2.0 -Note "新增 ..." -Seal
   ```
3. **重新安装 bundle**（DSH 内，需 Full access；删除+安装确保 patch 层重新组合）：
   - `plugin_manager remove_bundle { target: "@local/dsh-bio-matlab" }`
   - `plugin_manager install_bundle { target: "E:\matlab系统建模\bridge" }`
4. **自检**：
   ```powershell
   .\scripts\check_agent.ps1        # 版本一致 / manifest / bundle / MATLAB 后端 / 25 工具冒烟 / skill 一致性
   .\scripts\check_isolation.ps1    # 工作区隔离（两个独立工作区 + agent 源码零改动 + 越界拒绝）
   ```
   两者都必须全绿。
5. 在 DSH 新会话选择 preset 做一次冒烟（`matlab_status` 应返回新 `agent version`）。

> 只改 `bridge/lib/*.js` 或 `matlab/**.m` 不需要重装 bundle（junction 实时读取，但长驻 MATLAB
> 需要 `clear functions; rehash` 或重启服务）；改 `cordis.patch.yml`/preset 必须重装。

## 4. 工作区隔离模型（在其他工作区使用 agent）

三层隔离，运行期不需要也不应该写 agent 安装目录：

| 层 | 位置 | 内容 | 生命周期 |
|---|---|---|---|
| 安装层（本仓库） | `E:\matlab系统建模` | MATLAB 源码、bridge 插件、知识库、示例、文档 | 只在安装/升级/维护窗口变化 |
| 工作区层 | `<work_dir>/.bma/` | 每次运行的 run 目录、spec、fit、figures、report、RPC server 状态 | 随研究工作区；可整体删除 |
| 临时层 | `<work_dir>/.tmp/` | MATLAB pref/temp/home、安装缓存 | 可随时删除 |

保证措施：
- MATLAB 进程以 `<work_dir>` 为 cwd 启动，pref/temp/HOME 重定向到 `<work_dir>/.tmp`；
- bridge 只写 `<work_dir>/.bma/server/` 日志与状态；
- 每个工作区独立启动/复用自己的 MATLAB 服务，工作区之间不共享可变状态；
- **越界保护**：dispatch 拒绝把运行产物写到 `<work_dir>` 之外（`BMA_WORKSPACE_ESCAPE`）；
- 输入文件（文献、数据）可以位于工作区之外（只读访问），但输出只落在工作区。

**自检**：`scripts\check_isolation.ps1` 在两个独立临时工作区各跑一次建模调用，断言：
产物只落在各自工作区、agent 源码文件哈希零改动、越界 `run_dir` 被拒绝、两个工作区互不包含对方产物。

## 5. 回滚

- 升级失败/结果异常：把 `VERSION`、`bridge/package.json`、`CHANGELOG.md` 恢复到上一个版本 →
  DSH 内 remove/install bundle → `check_agent.ps1` + `check_isolation.ps1`。
- 保留上一个版本的 `MANIFEST.sha256`（或复制整个目录）可随时比对/回退；研究的 `run.json` 记录了
  建模所用 agent_version，可据此说明复现条件。
- 破坏性升级（MAJOR）必须在 CHANGELOG 给出迁移说明（spec schema 转换、工具参数迁移、preset 变更）。

## 6. 兼容性契约

- **`bma.modelSpec.v1`**：v1 内只做向后兼容扩展；0.7.0 新增可选 `kind:"pde"` + `pde` 子树与 `initial.param/expression`，旧 ODE 规格行为不变；0.8.0 在同一 `pde` 子树上新增 `dim=2|3`/`solver`/`geometry`/`mesh`/`probes` 原生字段（1D MOL 不变）；0.8.4 新增文献图复现工作流（不改 spec）；破坏性修改升 v2 并提供迁移工具（未来）。
- **工具面**：`bma_*` 工具名稳定；0.5.0 起共 18 个（新增 `bma_cancel` / `bma_artifact_import` / `bma_gate_waive`，属于 MINOR 向后兼容扩展）；0.6.0 把重调用分流到独立 heavy worker（`serverSubdir`/worker health 为新增字段），工具名与必填参数不变；0.7.0 PDE 通过编译期展开复用同一工具面；0.8.0 新增 `bma_pde_simulate`（共 19 个，原生 PDE Toolbox，MINOR），旧工具名/必填参数不变；0.9.0 新增 `bma_advanced_solve`（共 20 个）；0.15.0 新增 4 个 `bma_blind_*`（共 24 个，BLIND-LIT 盲建模）；参数只增不改；输出 `summary` 字段始终存在。
- **产物**：`run.json`/`model_card.json` 字段只增；`report.html` 章节可增不可删（PATCH 可调整排版）。0.5.0 新增 `gates.json`、`artifacts.json`、`analysis.symbolic/analysis_mode`；0.6.0 新增 `.bma/worker/server/` 与 `state.server_subdir/last_method`；0.7.0 新增 `m.pde`/model card `pde`/报告“2B. PDE 离散与边界条件”；0.8.3 新增后端空闲自动回收（`BMA_IDLE_SHUTDOWN_SECONDS`，默认 300 s，0=关闭）；0.8.4 报告新增“文献图复现”矩阵；0.8.5 report 图片去重 + 全局 max-width/表格 fixed layout。
- **MATLAB**：基线 R2024a；提高最低版本按 MINOR（若影响工具箱授权则 MAJOR）。
- **0.14.0（原生 PDE 硬化，MINOR）**：`bma_pde_simulate` 只增可选参数 `enforce_budget` / `chunk_seconds`；`max_seconds` 语义**不变**（仍是事后告警；MATLAB 未提供可中断接口），`res.budget` 只增并如实标注 `advisory=true/interruptible=false`；`steady:true` 由抛物推进改为椭圆直接求解；新增 `scripts/pde_watchdog.ps1` 提供真正的硬预算（子进程 + 强杀）；返回结构只增 `budget` / `diagnostics`。同版本修复 `startup_bma.m` 的根目录解析（属 PATCH 级 bug fix，随本次发版一并交付）。
- **0.15.0（BLIND-LIT 盲建模，MINOR）**：新增 4 个工具 `bma_blind_start/note/check/reveal` 与 RPC 方法 `blind.*`；新增 `<run_dir>/blind/` 产物（协议/摘要/参考文献缓存/笔记/自检台账/停止摘要/对照）与工作区级 `<work_dir>/.bma/blind/seals.json` 封印登记；`bma.io.ingest` 增加封印拒绝（无协议时行为不变）；新增 `bma.util.sha256File`（artifact import 复用，行为不变）；旧工具名/参数/返回结构不变。停止判据、封印语义、数据模型见 `docs/BLIND_PROTOCOL.md`。
- **0.16.0（BLIND-LIT 回归硬化，MINOR）**：`blind/protocol.json` 新增 `rules_version`（新协议 0.16.0；旧协议缺省按 0.15.0 加载，不追溯新门）与 `question.ambiguities`/`coupled_species`/`equivalence`/`identifiability`；`bma_blind_check` 新增 action `coupled_species`/`equivalence`/`identifiability`，`goal` 增 `ambiguities`；`bma_model_identifiability` 增写 `artifacts/identifiability_actions.json`；`bma.spec.validate` 新增可选第三参数与 `metadata.coupled_species` 校验（algebraic 池物种未登记为 error，普通 ODE 规格不受影响）；`bma_blind_start` 增可选 `doi`/`abstract_fallback`/`network_timeout`/`min_equivalence_modules`，摘要 DOI 元数据回退（Europe PMC → Crossref），PDF 文本 PyMuPDF 回退；新协议 `impossible` 必填 `data_needed`。旧工具名/必填参数不变；`bma.modelSpec.v1` 不变。
- **0.17.0（BLIND-LIT 词表泛化，MINOR）**：新增 `blindVocabulary` 与 `bma_blind_start` 的 `vocabulary_json`（`ambiguity_terms`/`coupled_species`/`disable`）；默认触发词与池物种扩展；检测项新增 `strict`，非 strict 进入 `missing_advisory` 不再阻塞；`bma.spec.validate` 去掉固定 `poolIds`，普通校验只 warning、blind strict 模式才 error，`coupled_pool_ids` 由协议传入；`blind/protocol.json` 只增 `vocabulary` 与 `*.missing_strict`。旧 0.16 协议无 `missing_strict` 时按 `missing` 兼容。
- **0.18.0（证据核验，MINOR）**：新增 `bma_evidence_check`（RPC `evidence.check`，共 25 个工具）与 `bma.evidence.check`；只读 run 的 `text.txt` 与 spec，不写产物、不改 spec；旧工具名/必填参数/返回不变；`bma.modelSpec.v1` 不变。
- **0.18.1（fit time_unit，PATCH）**：`bma_model_fit` 的 `options.time_unit` 真正生效（`bma.fit.timeFactor` 换算到 `spec.time.unit`）；未传时仍按 spec 单位解释时间列；fitResult 只增 `data` provenance 字段；`bma.modelSpec.v1` 不变。
- **0.18.2（workflow 重组 + resolveModel 修复，PATCH）**：`bio-modeling-workflow` 去掉版本节、按当前行为合并；`bma.fit.resolveModel` 改用 `which` 解析 `bma.model.build`，直接传 spec 可用；无工具/spec schema 变化。
- **0.18.3（skill 去版本化收尾，PATCH）**：`matlab-modeling-troubleshooting`/`bio-model-report`/`model-fit-identifiability` 去掉版本追加节并按当前行为重组；无工具/spec schema 变化。
- **1.1.0（内核并行，MINOR）**：ma.fit.estimate 新增可选 options.parallel（uto|off|N，默认 auto，分批并行且批大小受 early_stop_min_starts 约束，早停语义与串行一致）；ma.model.simulate 新增可选 oscillation（默认 true，行为不变）；ma.fit.simulatePredictions 在拟合路径关闭振荡指标。并行与串行结果逐位一致；时间守卫下的触发时刻可能不同，需要逐位复现时用 parallel:'off'。ma_* 工具名/必填参数不变，ma.modelSpec.v1 不变。
- **1.0.0（pybma 编排层总目标达成，MAJOR-里程碑）**：新增 pybma/cache.py（内容寻址指纹与命中验证）、un --reuse/--no-cache、pybma cache stats|clear、dag.precheck/fingerprints；TaskResult.state 新增 CACHED（只增）；修复 un_dag 在全部命中时误判 SKIPPED 的缺陷。ma_* 工具面、ma.modelSpec.v1、MATLAB 代码均不变——升级对既有建模流程无破坏性影响。
- **0.23.0（依赖调度，MINOR）**：Task 增加可选 depends_on；新增 pybma/dag.py（alidate/	opo_order/un_dag）与 un --dag；上游失败时下游返回 state=SKIPPED、error.code=PYBMA_UPSTREAM_FAILED（新增状态值，属只增）。MATLAB 代码、ma_* 工具面与 ma.modelSpec.v1 不变。
- **0.22.0（运行摘要，MINOR）**：新增 pybma/report.py（pybma.digest.v1 JSON + Markdown）与 pybma report 子命令、un --digest；Markdown 可直接作 ma_report_build 的 extra_sections_json；MATLAB 代码、ma_* 工具面与 ma.modelSpec.v1 不变。
- **0.21.0（pybma 冷启动校准，MINOR）**：新增 pybma calibrate（分层抽样填充耗时台账）与 pybma run --auto-n（按 plateau 自动选并发度）；cli 内部重构出 _load_tasks/_stratified_sample/_execute（行为不变）；MATLAB 代码、ma_* 工具面与 ma.modelSpec.v1 不变。
 记录在 un 输出中（只增字段）。
- **0.20.0（pybma 自适应派发，MINOR）**：新增 `pybma/schedule.py`（`CostModel`/`lpt_order`/`makespan`/`plan_batch`）与 `pybma plan --tasks` / `pybma run --adaptive`；`journal` 记录增加 `method`/`params_key`（只增字段）；MATLAB 代码、`bma_*` 工具面与 `bma.modelSpec.v1` 不变。
- **0.19.0（pybma 编排层，MINOR）**：新增 `pybma/` Python 包（客户端/并发池/任务策略/产物索引/遥测/台账）与 `scripts/pybma_*.py` 基准脚本；MATLAB 代码、`bma_*` 工具名与参数、`bma.modelSpec.v1` 均不变；新增 `docs/PY_ORCHESTRATION.md`。`pybma` 自带独立版本号（0.1.0），与 agent 版本解耦；其 CLI 与 `bma_*` 工具互不依赖（同一 `.bma/server` 文件协议）。
- **1.6.0（场计算后端策略 + dt 收紧，MINOR）**：新增 `bma.compute.gpuProbe`/`cfl`/`plan` 与 `bma.pde.stencil`/`stencilRun`（显式 2D/3D 场引擎，CPU/GPU）；`pde.solver` 增加可选值 `stencil`，`auto` 从"等同 toolbox"改为真正按规模/CFL/显存选择（`toolbox` 仍是 1.5.0 原路径），新增可选 `pde.grid.n`；返回只增 `res.plan`；`bma_model_simulate` 默认 `rtol` 1e-6→1e-7（`atol` 仍 1e-9）、原生 PDE 设 `RelTol=1e-7/AbsTol=1e-9` 且默认输出点 51→201、显式场按 CFL 45% 取步；`bma_model_fit` 多起点并行每 worker 限 1 个 BLAS 线程（实测 3.1×→4.9×，结果仍逐位一致）。`bma_*` 工具名/必填参数不变，`bma.modelSpec.v1` 不变。
- **1.6.1（PDE 时间预算，PATCH）**：`bma_pde_simulate` 的 `max_seconds` 默认 300→1800、RPC `timeoutMs` 30→90 分钟；`res.budget` 只增 `enforced`（toolbox=false，stencil=true）；超时告警文案明确"可能是未收敛中间态"。工具名/必填参数/`bma.modelSpec.v1` 均不变。
- **1.6.3（撤销 dt 收紧，PATCH）**：`bma_model_simulate` 默认 `rtol` 回到 1e-6；原生 PDE 不再默认覆盖 `SolverOptions`（仅在显式传 `rtol/atol` 时设置）；`bma.compute.cfl` 默认 safety 0.45→0.9。PDE 输出点数 51→201 保持不变。工具名/必填参数/spec 均不变。
- **知识库**：archetype/principle 的 `id` 稳定；删除或重命名按 MINOR 记录在 CHANGELOG。
- **1.7.0（公式层恢复，MINOR）**：新增工具 `bma_literature_equations`（RPC `literature.equations`，共 26 个工具）与 MATLAB 函数 `bma.io.extractPdfMath`；`bma.io.ingest` 新增 MATLAB 层可选参数 `Equations`（auto/always/never）、`EquationPages`、`EquationDpi`、`MaxEquationCrops`，返回只增 `math_ok/math_broken/math_verdicts/math_crop_count/math_crops/math_pages_scanned/math_pages_total/math_report_path/math_manifest_path/math_equations_path/math_dir/math_warnings`；新增产物 `<run_dir>/literature/<doc>/equations/`（crops + math_report.json + math_manifest.json + equations.md）。工具名/必填参数/旧返回字段不变，`bma.modelSpec.v1` 不变。
