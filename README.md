# BioModel-MATLAB · 生物系统自主建模智能体（MATLAB 后端）

> 读文献 → 提机制假设 → 写可校验模型 → 用 MATLAB 算 → 交可复现报告。

BioModel-MATLAB 是一个面向生物系统建模的端到端 agent：读取给定文献，运用系统生物学与数学 / 物理 / 化学生物学知识，自主提出机制假设、构建数学模型，并用 MATLAB 完成符号分析、仿真、参数估计、可辨识性分析、验证与报告交付。

- **不是文献摘要器**：交付的是可校验的 `bma.modelSpec.v1`、参数与置信区间、验证指标、图与自包含报告；数据不足时明确降级并写清局限。
- **不是黑箱拟合**：证据逐字可核验、模型可证伪、失败可审计；质量门不过不静默跳过。
- **长任务可恢复**：control + heavy worker 双进程、协作 / 硬取消、批量并行、`pybma` 断点续跑与内容寻址复用。

**交付形态**：DeepSeek Harness (DSH) agent preset「MATLAB 生物系统建模」+ 独立 MATLAB 工程 + Python 编排层。MATLAB 负责全部科学计算（R2024a），DSH 负责对话编排与大模型推理，两者通过**文件式 JSON-RPC**（无网络端口）连接。

[VERSION](VERSION) · [CHANGELOG](CHANGELOG.md) · [工具参考](docs/TOOL_REFERENCE.md) · [安装与排障](docs/USAGE.md) · [MIT License](LICENSE)

## 目录

- [架构](#架构)
- [快速开始](#快速开始)
- [工具一览（26）](#工具一览26)
- [已实现能力](#已实现能力)
- [工作流与质量门](#工作流与质量门)
- [Python 编排层 pybma](#python-编排层-pybma)
- [仓库结构](#仓库结构)
- [质量、版本与工作区隔离](#质量版本与工作区隔离)
- [已知限制](#已知限制)
- [文档](#文档)

## 架构

```text
用户（DSH Web GUI / 自动化脚本）
        │
        ├── DSH preset「MATLAB 生物系统建模」
        │         │ 26 个工具（25 个 bma_* + matlab_status）
        │         ▼
        │   bridge（Node 插件，文件式 JSON-RPC 客户端）
        │         │
        └── pybma（Python 编排层）───┤
             并发池 / DAG / 内容缓存 / 索引
                                      ▼
                    文件式 JSON-RPC（inbox/outbox，无网络端口）
                                      │
                                      ▼
                MATLAB R2024a：control server + heavy worker
                +spec      规格校验 / 单位 / 量纲
                +model     ODE/DDE/BVP/DAE/PDE 构建、结构分析、仿真
                +fit       参数估计 / 剖面似然 / 敏感性 / 可辨识性
                +validate  交叉验证 / 残差 / AICc 模型选择
                +plot/+report  图与自包含 HTML/Markdown 报告
                +io        文献解析（PDF/DOCX/TXT/MD/HTML）
                +kb        生物系统学知识库检索
                +blind     BLIND-LIT 封印、自检与解封对照
                +evidence  证据 quote 核验
                +pde       原生 2D/3D PDE Toolbox
                +codegen/+simbiology  导出
```

- **DSH preset**：面向对话的建模工作流（G0–G9、BLIND-LIT B0–B8），带 5 个技能与强制质量门。
- **bridge**：把 26 个工具映射到 MATLAB RPC，有 `control` / `heavy worker` 双进程和空闲回收。
- **pybma**：不重实现科学计算，只负责调度、并发、缓存、索引与运行摘要；MATLAB 仍是唯一计算与校验真相源。

## 快速开始

### 环境要求

| 组件 | 要求 |
|---|---|
| MATLAB | R2024a；需要 SimBiology / Symbolic Math / Optimization / Statistics / Text Analytics / Report Generator / Curve Fitting / Global Optimization 授权 |
| DSH | 当前 Desktop 安装（Web GUI 新建会话时选择 preset） |
| Node.js | 24.x（bridge 插件依赖） |
| Python | 3.12（仅 `pybma` 编排层需要；`runs/index/digest` 等文件命令不需要 MATLAB） |
| Parallel Computing Toolbox | 可选；批量仿真 / 多起点并行需要，未授权时自动回落串行 |
| PyMuPDF | 可选；PDF 矢量图与文本回退用，DSH 运行时自带 Python 环境已包含 |
| 操作系统 | 当前在 Windows 10/11 + MATLAB R2024a 上验证 |

### 安装 DSH bundle

克隆仓库后，在仓库根目录运行安装脚本：

```powershell
git clone https://github.com/yuewu1648-spec/DHS-matlab.git
cd DHS-matlab
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\install_bundle.ps1
```

然后在 DSH 会话中执行（需要完全权限）：

```text
plugin_manager install_bundle { "target": "<克隆目录>\\bridge" }
```

`install_bundle.ps1` 会把 `bridge/cordis.patch.yml` 的 skills 路径改成当前检出目录，补齐 bridge 依赖，并检查 MATLAB（非默认路径时加 `-MatlabExe <matlab.exe>`）。

### 在 DSH 中使用

1. DSH Web GUI → **新建会话** → 选择 preset **MATLAB 生物系统建模**。
2. 工作目录选你的研究目录（产物写到该目录 `.bma/runs/`；agent 安装目录只读）。
3. 给出文献路径与任务。常规建模示例：

   > 阅读 `tests\fixtures\literature\enzyme_kinetics\paper.md`，依据其中的实验数据构建酶动力学数学模型，完成参数估计与验证，输出中文报告。

   盲建模示例（主文献只给摘要）：

   > 主文献 `papers\primary.pdf` 只允许看摘要；参考文献在 `papers\refs\`（全部都要读）。请重建该文献研究的问题/目标对应的模型，建模期间不得查看主文献全文，最后再解封对照。

Agent 会按质量门自动执行：环境检查 → 文献解析 / 证据抽取 → 知识库匹配 → 机制假设 → spec 校验 → 结构分析 → 仿真 → 拟合 → 可辨识性 → 验证 → 报告。

### 不用 DSH 的两种用法

独立 MATLAB：

```matlab
cd('<仓库目录>')
startup_bma
demo_end_to_end                       % 完整示例：validate→simulate→fit→validate→report
run_all_tests('Filter','test_')       % 运行 MATLAB 测试
```

Python 编排：

```powershell
python -m pybma doctor --work-dir .pybma-w1
python -m pybma run tasks.json --n 4 --work-root .pybma-run --dag --adaptive --reuse --digest digest.json
```

详见 [docs/PY_ORCHESTRATION.md](docs/PY_ORCHESTRATION.md)。

## 工具一览（26）

共 **26 个工具**：25 个 `bma_*` + `matlab_status`。参数与返回结构见 [docs/TOOL_REFERENCE.md](docs/TOOL_REFERENCE.md)。

| 类别 | 工具 |
|---|---|
| 服务与运维 | `matlab_status` `bma_cancel` `bma_artifact_import` `bma_gate_waive` |
| 文献 / 证据 | `bma_literature_ingest` `bma_literature_equations` `bma_evidence_check` `bma_blind_start` `bma_blind_note` `bma_blind_check` `bma_blind_reveal` |
| 知识库 | `bma_kb_search` `bma_kb_get` |
| 规格 / 结构 / 仿真 | `bma_model_validate` `bma_model_analyze` `bma_model_simulate` `bma_model_simulate_cases` `bma_pde_simulate` `bma_advanced_solve` |
| 拟合 / 辨识 | `bma_model_fit` `bma_model_identifiability` `bma_model_sensitivity` `bma_model_selection` |
| 验证 / 交付 | `bma_model_validate_fit` `bma_report_build` `bma_codegen` |

## 已实现能力

| 层 | 能力 |
|---|---|
| 模型规格 | `bma.modelSpec.v1`：变量 / 参数 / 反应 / 输出 / 单位 / 证据；ODE、DDE（`dde23`/`ddesd`/`ddensd`）、BVP（`bvp4c`）、DAE（`ode15i` / 质量矩阵）、1D MOL PDE、原生 2D/3D PDE Toolbox；5 类内建速率 + 受限表达式 + `kind:"matlab"` 自定义函数速率；非零 Neumann / Robin 边界 |
| 校验与结构分析 | 结构化错误码 + JSON 路径 + 修复提示；化学计量矩阵、守恒律、稳态、Jacobian 稳定性、量纲检查；高维 / 非线性模型自动数值降级（`symbolic_skipped/analysis_mode`） |
| 仿真 | `ode15s` / `ode45`、时间窗 / 初值 / 参数覆盖、情景对比、时间序列 CSV 与 PNG；2 状态模型自动相图；剂量响应 / v-S / 时空场等经典形式图；原生 PDE probes 与 `field_stats` |
| 批量仿真 | `bma_model_simulate_cases` 在**同一 MATLAB 进程**内 `parfor` 并行；`options.parallel = auto / off / N`；1.4.0 在 worker 内打包摘要回传（24×foxlu，8 worker：16.6 s → 7.1 s，2.34×） |
| 委派与并行 | 1.5.0 起 preset 提供 `subagent` / `subagent_fork` / `list_agents` / `send_message` / `wait_agent`；适合一文献一 `work_dir` 并行复现。子代理继承 Bio-MATLAB preset，每个子代理会独立启动 MATLAB，需自行控制并行度 |
| 参数估计 | 有界多起点 `lsqnonlin`（失败退 `fmincon`）、SE / 95% CI、R² / RMSE / NRMSE / AICc / BIC / loglik；`time_unit` 自动换算；多起点分批并行；wall-clock 超时转 fmincon |
| 可辨识性与验证 | 灵敏度矩阵秩、Fisher 信息、参数相关 / 条件数、剖面似然、Sobol 全局敏感性；k-fold 交叉验证、残差诊断、AICc 模型选择；不可辨识参数不给虚假 CI |
| 交付 | 自包含 HTML + Markdown 报告（方程、参数证据表、假设、拟合 / 可辨识性、验证、图、局限、复现命令、质量门豁免）、模型卡、独立 MATLAB 代码、可选 SimBiology 导出；`extra_sections` 内嵌图片；文献图复现矩阵 |
| 文献与证据 | PDF/DOCX/TXT/MD/HTML → 章节 / 句子 / 数值事实（值 + 单位 + 上下文 + 偏移）/ 表格；PyMuPDF 位图 + 矢量图渲染与纯 MATLAB 回退；公式层不可信时自动把公式区域渲染成高 DPI 裁图（`equations.md` 转录桩，供 `read_image` 转 LaTeX）；`bma_evidence_check` 把每条 quote 回原文逐字核验；DOI 摘要与文本回退 |
| BLIND-LIT | 只用主文献摘要 + 全部参考文献建模：两层封印（run + 工作区 SHA-256 登记）、逐篇 note + quote 硬核验、**每个大自检内嵌 ≥5 轮干净小自检（修 error），大自检 ≥4 轮（修 impossible，可推倒重建）**、freeze/stop 台账、伪修复拒绝、可选解封与 8 维对照 |
| 知识库 | 13 个机制 archetype + 14 条第一性原理 + 单位表（84 单位 / 20 量纲）+ 本体，均可被 `bma_kb_*` 检索并作为 spec 起点 |
| Python 编排 | `pybma`：并发池、DAG 依赖、内容寻址缓存、自适应派发、台账 / digest / SQLite 索引、残留服务器回收 |

## 工作流与质量门

### 常规建模（G0–G9）

`G0` 环境与沙箱 → `G1` 文献解析与逐字证据表 → `G2` 知识库匹配 → `G3` 竞争机制假设与可证伪预测 → `G4` 写 `bma.modelSpec.v1` → `G5` 校验到 `valid=true` → `G6` 结构分析 → `G7` 仿真 / 文献图复现 → `G8` 参数估计、可辨识性与敏感性 → `G9` 报告、模型卡与代码交付。

### 盲建模（BLIND-LIT，B0–B8）

`B0` 识别触发 → `B1` 封印主文献、只留摘要 → `B2` 从摘要立目标与成功判据 → `B3` 逐篇参考文献 note（quote 必须可在原文检索） → `B4` 建模与证据分级 → `B5` 多轮自检 / 修补 / 重建模 → `B6` 冻结 + 停止判据 → `B7` 可选解封与 8 维对照 → `B8` 交付（`blind_summary.md`，可选 `model_comparison.md`）。

### 硬门

- **求解器前置门 A2/A3**：任何自写 Newton / Picard / 时间步 / 参数延拓循环之前，先验证雅可比方向导数（A2）与归一化方程残差（A3），结果写入 `artifacts/solver_preflight.json`。
- **证据门**：模型 evidence 的 quote 必须在 `literature/<doc>/text.txt` 或 `blind/refs/<id>/text.txt` 中逐字出现；`missing>0` 必须修正或降级。
- **数据门**：拟合前核对时间列 / 观测列与 spec 单位，登记数据来源（measured / digitized / synthetic）。
- **验证强度**：报告区分「校准 / 复现」「留出预测」「独立验证」，同一份数据上的拟合不能称为验证。
- **豁免留痕**：确实无法执行的质量门用 `bma_gate_waive` 写 `gates.json`，报告中单独列出，不能静默跳过。

## Python 编排层 pybma

当一次建模包含多个独立或有依赖的 MATLAB 调用时，`pybma` 把「人排队等 MATLAB」变成声明式作业图。它不是第二个建模内核：spec 校验、求解、拟合、绘图仍全部由 MATLAB 完成。

| 能力 | 说明 |
|---|---|
| 并发池 | 一工作区一 MATLAB 服务器，按内存推荐并发度；`plan` / `calibrate` 先测再排 |
| DAG | 任务清单支持 `depends_on`；上游失败时下游 `SKIPPED`，不浪费长拟合 |
| 内容寻址复用 | 指纹 = `sha256(method, 物化 params, agent_version, 上游指纹)`；输入不变时 0 次 MATLAB 调用、0 个进程 |
| 断点续跑 | `--resume` 跳过台账中已成功任务；`reap` 回收残留服务器 |
| 运行摘要 | `--digest` 产出 JSON + Markdown，可直接作为 `bma_report_build` 的附录；`runs/index/digest` 不启动 MATLAB |
| 命令 | `doctor` `call` `health` `stop` `bench` `run` `plan` `calibrate` `report` `cache` `reap` `runs` `digest` `index` `stats` |

实测（Windows / R2024a）：4 工作区随机 HH 参数扫描 **2.74×**；输入不变二次运行 **2/2 CACHED、0.12 s、0 个 MATLAB 进程**；1.4.0 批量仿真 **2.34×**。总目标与 A1–A7 验收见 [docs/ORCHESTRATION_GOAL.md](docs/ORCHESTRATION_GOAL.md)，实现细节见 [docs/PY_ORCHESTRATION.md](docs/PY_ORCHESTRATION.md)。

## 仓库结构

| 路径 | 内容 |
|---|---|
| `matlab/+bma/` | MATLAB 核心包：spec / model / fit / validate / plot / report / io / run / kb / server / pde / blind / evidence / advanced / codegen / simbiology / util |
| `matlab/tests/` | 50 个单元 / 集成 / 契约测试，入口 `run_all_tests.m` |
| `bridge/` | DSH bundle：26 个工具、文件式 RPC、preset、5 个 skills（workflow / blind / fit / report / troubleshooting） |
| `pybma/` | Python 编排层：协议客户端、并发池、DAG、缓存、台账、索引、digest |
| `kb/` | 知识库：13 archetype + 14 principles + `units.json` + `ontology.json` |
| `spec/examples/` | 3 个模型规格样例 + 合成数据 + 真值 |
| `tests/fixtures/` | 文献 / 工具 / 升级回归 fixture；`tests/e2e/` 为工具层与 headless E2E |
| `scripts/` | 安装、版本更新、完整性 / 隔离 / 技能自检、MATLAB batch、PDE 硬预算 |
| `docs/` | 设计契约、工具参考、使用说明、盲建模协议、编排层、方法论、验收记录 |
| `startup_bma.m` | 把 MATLAB 源码树加入 path（按 `VERSION` 标记定位根目录） |
| `VERSION` / `CHANGELOG.md` / `MANIFEST.sha256` | 版本 / 变更 / 交付文件 SHA-256 |

## 质量、版本与工作区隔离

- **版本唯一来源**：`VERSION`（SemVer）、`bridge/package.json`、`CHANGELOG.md`、`MANIFEST.sha256`。每次运行的 `run.json` 记录 `agent_version / bundle_version / spec_schema / matlab_version`，论文中引用它即可说明复现条件。
- **完整性**：`MANIFEST.sha256` 固定全部交付源文件；`scripts\check_agent.ps1` 校验版本一致性、MANIFEST、bundle 安装、MATLAB 后端、插件工具与 skill 一致性。
- **工作区隔离**：agent 目录是安装目录，运行期不写入；产物只落在会话工作区的 `<work_dir>/.bma/`（runs / server 状态）与 `<work_dir>/.tmp/`（MATLAB pref/temp/home），越界写入返回 `BMA_WORKSPACE_ESCAPE`。
- **自检入口**：
  ```powershell
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts\check_agent.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts\check_isolation.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts\check_skills.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts\matlab_batch.ps1 -Filter test_ -TimeoutSec 3600
  ```
  验收矩阵、逐版本测试结果与限制见 [docs/ACCEPTANCE.md](docs/ACCEPTANCE.md)；版本更新纪律见 [docs/VERSIONING.md](docs/VERSIONING.md)。

## 已知限制

- 需要 MATLAB R2024a 与上述工具箱授权；没有「无 MATLAB」的纯 Python 计算路径。
- 每个工作区常驻 control + worker 两个 MATLAB 进程，首次启动约 20–120 s；空闲 300 s 自动回收（`BMA_IDLE_SHUTDOWN_SECONDS` 可调）。
- worker 可能被不可中断 builtin 占住；`bma_cancel(hard=true)` 通过重启 worker 中止，会丢弃该次部分计算，control 不受影响。
- 批量并行需要 Parallel Computing Toolbox；未授权或 `parfor` 序列化失败时自动回落串行并告警；冷池首次约多付 40 s。
- 原生 2D/3D PDE 不支持对流 / 各向异性张量、移动边界、DAE+PDE，也不能直接做参数拟合 / 可辨识性；需要参数估计时，必须先向用户说明并经用户明确同意后显式建立观测模型或降阶模型（**不得擅自转 1D**），否则在报告中明确“未做参数估计”。
- 1D MOL PDE 只支持规则几何与 uniform 网格；非零 Neumann / Robin 仅原生 PDE 路径支持，MOL 仍只支持零通量。`kind:"matlab"` 自定义速率不进入 1D MOL。
- SimBiology 为可选交付项；部分模型（enzyme / goodwin）数值等价性未达 1e-3，失败时回退 `.mat` + `export_simbio.m`。
- 双栏 PDF 的栏内重排未实现（Text Analytics 不暴露 x 坐标），分节不可靠时返回 `section_confidence` 与警告；扫描件 / 无文本参考文献在 BLIND-LIT 中只能 `citation_only` + `limited`。
- `pybma` 需要 Python 环境；它只做调度与证据整理，不能替代 MATLAB 校验，也不重实现 spec 语义。
- headless 自动化验收不读桌面登录凭据，需要 `DEEPSEEK_API_KEY`。

## 文档

| 文档 | 内容 |
|---|---|
| [docs/DESIGN.md](docs/DESIGN.md) | 架构、模型规格、RPC 协议、模块契约、验收标准 |
| [docs/USAGE.md](docs/USAGE.md) | 安装、preset 使用、故障排查、手动验收 |
| [docs/TOOL_REFERENCE.md](docs/TOOL_REFERENCE.md) | 26 个工具与 MATLAB 方法参考 |
| [docs/MODELING_METHODOLOGY.md](docs/MODELING_METHODOLOGY.md) | 建模方法论与质量门 |
| [docs/BLIND_PROTOCOL.md](docs/BLIND_PROTOCOL.md) | BLIND-LIT 协议、数据模型、停止判据 |
| [docs/PY_ORCHESTRATION.md](docs/PY_ORCHESTRATION.md) | pybma 编排层：协议、并发、缓存、命令 |
| [docs/ORCHESTRATION_GOAL.md](docs/ORCHESTRATION_GOAL.md) | pybma 总目标与 A1–A7 验收 |
| [docs/ACCEPTANCE.md](docs/ACCEPTANCE.md) | 验收矩阵、测试记录与限制 |
| [docs/VERSIONING.md](docs/VERSIONING.md) | 版本语义、发布流程、工作区隔离、回滚 |
| [docs/FLEXIBILITY.md](docs/FLEXIBILITY.md) | 速率 / 边界 / 原生 PDE 拟合的能力边界与路线 |
| [kb/README.md](kb/README.md) | 知识库格式与覆盖矩阵 |

## 许可

本项目以 [MIT License](LICENSE) 发布，Copyright (c) 2026 yuewu1648-spec。
