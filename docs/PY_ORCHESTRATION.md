# pybma 编排层（Python）

MATLAB 内核外面的**调度与并发层**。一句话：Python 负责"什么时候、在哪个工作区、跑哪个调用"，
MATLAB 继续负责"算"。

> 绘图**不迁移**：图仍由 MATLAB `exportFig` 产出（`bma_model_simulate`/`fit` 自带），
> Python 只负责调度与报告排版。

## 边界

| 归 Python | 归 MATLAB |
|---|---|
| 任务队列、并发池、超时/取消 | ODE/DAE/DDE/BVP 求解 |
| 工作区隔离（一工作区一服务器） | 参数拟合、可辨识性、敏感性 |
| 重试与预算策略 | 原生 PDE（`solvepde`） |
| 产物索引、运行日志 | 绘图（`exportFig`）、SimBiology 导出 |
| 报告排版（后续 M2） | spec 校验（唯一真相源，Python 不重实现） |

**不重实现 spec 校验**是硬约束：双实现必然漂移，Python 只调用 `spec.validate`。

## 协议（与 `matlab/+bma/+server/start.m` 对应）

```
<work_dir>/.bma/<subdir>/
  state.json         {pid, token, work_dir, matlab_version, busy, current_call, heartbeat, ...}
  inbox/<id>.json    {schema,id,token,method,params,work_dir,server_subdir,timeout_s}
  outbox/<id>.json   {id, ok, result | error{code,message,details}, elapsed_ms}
  cancel.flag        协作取消（服务器在调用之间检查）

启动：matlab -batch "addpath('<repo>/matlab'); bma.server.start('<work>','<token>')"
```

Python 侧 ~400 行实现，**MATLAB 代码零改动**。

## 语义

- **attach**：`state.json` 存活时客户端复用其 token，多个进程可共享同一服务器（串行）。
- **超时不重试**：`BMA_TIMEOUT` 直接杀进程树，下次调用惰性重启（继承 bridge 的 issue I1 教训）。
- **可重试一次**：`BMA_SERVER_EXITED` / `BMA_SERVER_START_TIMEOUT` / `BMA_AUTH`。
- **取消**：写 `cancel.flag`；`hard=True` 再 `taskkill /T /F`，用 PID 判活而非退出码。

## 并发模型

一个工作区一个 MATLAB 进程，因为 `addpath`、`prefdir`、`clear functions` 都是**进程级全局状态**
（`kind:"matlab"` 自定义速率会把外部函数目录挂进路径）。共享进程 = 任务互相污染。

内存预算：每个 MATLAB 约 1.5–3 GB → `n ≈ (可用内存 − 4 GB) / 3 GB`。

## 实测（2026-12-03，R2024a，16 核/32 GB）

| 场景 | 结果 |
|---|---|
| `pybma doctor` 冷启动 + ping + info | **15.1 s**（含 MATLAB 启动；agent 0.18.3，工具箱全授权） |
| 8 × `spec.validate`（3 个示例 spec 之一）串行 | 2.531 s（3.2 calls/s） |
| 8 × `spec.validate`，2 工作区并行 | **1.032 s（7.8 calls/s，2.45×）** |
| 2 台服务器并行冷启动 | 14.6 s（串行会是 ~30 s） |

## 快速开始

```bash
python -m pybma doctor  --work-dir .pybma-w1            # 启动并体检
python -m pybma call    spec.validate --params-file p.json
python -m pybma bench   --work-root .pybma-bench --n 2 --calls 4 --method spec.validate
python -m pybma health  --work-dir .pybma-w1            # 只读
python -m pybma stop    --work-dir .pybma-w1            # 优雅停止
python -m unittest discover -s tests -v                 # 10 个用例，不需要 MATLAB
```

## 模块

| 文件 | 职责 |
|---|---|
| `protocol.py` | 路径、原子写、PID 判活（ctypes）、杀进程树 |
| `client.py` | 单工作区客户端：spawn / attach / call / cancel / stop；可选 JSONL 遥测 |
| `pool.py` | N 工作区并发池、轮转调度、`map` / `map_settled` |
| `tasks.py` | 任务状态机、重试与预算降级、汇总统计 |
| `artifacts.py` | run 目录索引：扫描 / 摘要 / SQLite（**不启动 MATLAB**） |
| `sysinfo.py` | 内存探测 + 并发度建议（`n = (可用 − 预留) / 单worker`） |
| `journal.py` | 任务台账（JSONL），支撑 `run --resume` 断点续跑 |
| `telemetry.py` | 每任务一行 JSONL：`call.ok` / `call.error` / `call.timeout` |
| `cli.py` | doctor / call / health / stop / bench / run / plan / runs / digest / index / stats |

## 真实工作区验证：随机HH（Fox 1997 随机 Hodgkin-Huxley）

工作区 `E:\matlab建模\随机HH`（0.18.3 产出，2 个 run、2 个模型、85 个产物）：

| 操作 | 结果 |
|---|---|
| `pybma doctor`（冷启动 + ping + info） | **12.8 s** |
| `pybma call run.list` | 43 ms，识别 2 个 run |
| `pybma call model.simulate`（HH，50 ms，5001 点，6 输出） | **6.2 s**，写 CSV + PNG |
| `pybma call run.info` | 9 ms |
| `pybma runs`（**不启动 MATLAB**） | **0.25 s**，4 个 run 的模型/报告/体积摘要 |
| `pybma digest`（85 个产物 + SHA-256 + SQLite） | **0.4 s** |

索引出来的模型：`foxlu_channel_meanfield`（20 状态 / 12 参数）、`hh_det_fox1997`（4 状态 / 10 参数）；
产物分布：figure 16、literature 15、artifact 13、model 8、data 4、report 20。

### 两个真实踩到的坑（已修，写进代码注释）

1. **Windows 参数文件必须是 UTF-8**：`Set-Content -Encoding ascii` 会把 `随机HH` 变成 `??`，
   MATLAB 侧报 `BMA_READJSON: Cannot open JSON file`。CLI 现在用 `utf-8-sig` 读，兼容 PowerShell 的 BOM。
2. **`run_dir` 必须放进 `params`**：`server/dispatch.m:ensureRun` 只看 `params.run_dir`，
   请求信封里的 `run_dir` 不被使用——最初因此生成了一个"意料之外"的新 run。
   `client.call(run_dir=...)` 现在同时写两处（信封为兼容 bridge 语义，params 为让 dispatch 生效），并有单测锁定。

## 业务级并行回归：I_app 扫描（4 工作区）

真实业务场景：`foxlu_channel_meanfield`（20 状态 / 29 反应）扫 8 个 `I_app` 值。

| 阶段 | 结果 |
|---|---|
| 4 台服务器并行冷启动 | 21.6 s |
| 每台预热 1 次（丢弃） | 13.5 s |
| 串行 8 次仿真 | 17.73 s（单次 1.64–2.89 s） |
| **4 工作区并行 8 次** | **6.47 s（2.74×）** |
| 一致性 | `final/min/max` 逐位相同（`determinism: identical`） |
| 覆盖检查 | 24 个 CSV 恰好 8 种大小 ↔ 8 个 `I_app`，说明参数覆盖确实生效 |

**方法学教训**：不预热会得出虚假加速比。第一次用 `n=1` 试跑时，"并行"比"串行"快 2.12×——
其实只是第一调用的 JIT/编译开销（7.3 s）被算进了串行基线（稳态 1.9 s）。现在脚本强制先预热再计时。

## 业务级并行回归（二）：4 个不同模型的拟合

| 阶段 | 结果 |
|---|---|
| 4 台并行冷启动 | 20.4 s |
| 串行 4 个拟合（enzyme / goodwin / sir / enzyme-ms8） | 219.0 s |
| **4 工作区并行** | **169.9 s（1.29×）** |
| R² 一致性 | 4/4 完全相同（多起点也一致） |

单次耗时：goodwin **163.1 s**、enzyme 29.1 s、enzyme-ms8 22.3 s、sir 4.2 s。

**这是个反直觉但重要的结果**：4 个 worker 只换来 1.29×。因为工作量极不均衡——goodwin 一个就占了 163 s，
Amdahl 上界是 `219/163 ≈ 1.34×`，实测 1.29× 已经贴着上限。

结论（写进设计而不是只写进 benchmark）：

- 池化对**均衡批任务**有效（HH 扫描 2.74×）；
- 对**长尾单任务**几乎无效——这时正确的并行在**拟合内部**（多起点分核），而不是跨模型；
- 编排层应该先做一次"任务耗时分布"再决定 `n`，否则会把内存花在等待上。

## 业务级并行回归（三）：崩溃恢复

| 操作 | 结果 |
|---|---|
| 拟合进行到 3 s 时杀掉 MATLAB 进程树 | 调用抛 **`BMA_SERVER_EXITED`**（可重试码，符合分类） |
| 紧接着一次普通调用 | **18.3 s 惰性重启**并成功返回 `run.list` |

这验证了继承自 bridge 的语义在真实系统里成立：进程死 ≠ 客户端卡死，错误码分类 → 重试策略 → 自动恢复。

## 运维能力：并发度建议与断点续跑

**`pybma plan`** 按内存给建议（实测本机 31.7 GB 总量、当时仅 2 GB 可用 → 建议 1 个 worker；
若 16 GB 可用 → 建议 4 个）。公式写在输出里，不是黑箱：

```
(可用 − 4 GB 预留) / 3 GB ≈ n，限制在 [1, 8]
```

**`pybma run --resume`** 用 JSONL 台账跳过已完成任务。实测：第一次跑 2 个任务全部记录；
第二次带 `--resume` 直接返回 `n: 0`（跳过 2 个），不再重复启动/调用。
这对"一次扫描几十个拟合、跑到一半挂了"的场景是必需的——重来一次 goodwin 就是 163 s。

**`pybma reap`** 回收残留服务器（按 `.bma/*/state.json` 里的 pid）。
这不是假想需求：我自己在测试时删掉了工作区却没停服务器，留下 2 个 MATLAB 进程占着 6 GB；
`reap --dry-run` 先看，再真杀，实测 `found=1 killed=true`，之后进程归零。

## 自适应派发：先预测，再决定开几个 worker

前两组实测给出的教训是**"池化对均衡批任务有效，对长尾任务几乎无效"**，所以调度不能靠拍脑袋。
`pybma/schedule.py` 做三件事：

1. **学耗时**：从台账（JSONL）读历史，三级回退——精确参数签名 → 同方法中位数 → 全局中位数 → 默认 5 s；
   每条预测都带 `basis` 字段，明确"这条估计有多可信"。
2. **排顺序**：LPT（最长优先），让长任务尽早占住 worker。
3. **算完工**：用堆模拟"空闲 worker 取下一个任务"，给出 n=1..N 的 FIFO/LPT 预测完工时间与 plateau 点。

用 0.19.0 拟合基准的真实耗时做预测（4 个任务，goodwin 163 s 排最后）：

| n | FIFO 完工 | LPT 完工 |
|---|---|---|
| 1 | 218.78 s | 218.78 s |
| 2 | 185.44 s | **163.15 s** |
| 3 | 167.38 s | 163.15 s |
| 4 | 163.15 s | 163.15 s |

读法：**2 个 worker + LPT 就等于 4 个 worker + FIFO**，少占 2 个 MATLAB（3–6 GB）；
`plateau_n=2` 说明该批次再多开 worker 只烧内存不省时间。

```bash
pybma plan --tasks tasks.json --history .pybma-run/.pybma-journal.jsonl --n-max 6
pybma run  tasks.json --n 2 --adaptive
```

## 冷启动：为什么不给"静态先验"，而是"先测再排"

试过用静态特征（状态数 S、时间点 n、拟合参数数 P、multistart m）预测拟合耗时，结论是否定的。
用 4 个真实样本检验：

| 模型 | S | n_pts | P | m | 实测 |
|---|---|---|---|---|---|
| sir | 3 | 1601 | 2 | 3 | 4.2 s |
| enzyme | 4 | 601 | 3 | 4 | 29.1 s |
| enzyme-ms8 | 4 | 601 | 3 | 8 | 22.3 s |
| goodwin | 3 | 1201 | 4 | 3 | **163.1 s** |

两条反例：

- sir 与 goodwin 的规模特征几乎一样（3 变量、1200–1600 点、3 起点），实测差 **39×**；
- enzyme-ms8 起点数是 enzyme 的 2 倍，反而更快（22.3 vs 29.1 s）——单调性不成立。

耗时由**优化器行为**决定（振荡/刚性导致步长塌缩、多起点收敛路径），不是模型规模。
所以这里不发布"看起来很专业"的先验，而是提供两条务实路径：

1. **`pybma calibrate`**：分层抽样（每个方法 1 个）跑一小批，把真实耗时写进台账；
2. **`pybma run --auto-n`**：有历史时按预测的 plateau 点选 n；没历史时按可用内存给默认值，
   并在 stderr 明确写"无历史，按内存给默认值"。实测两条路径：`n=3（历史 4 条，plateau=3）` vs
   `n=2（无历史）`。

```bash
pybma calibrate tasks.json --work-root .pybma-run --sample 1 --n 2
pybma plan      tasks.json --history .pybma-run/.pybma-journal.jsonl
pybma run       tasks.json --work-root .pybma-run --auto-n --max-workers 4
```

## 运行摘要进入交付物

编排层的证据要能进报告，而不是烂在日志里。`pybma/report.py` 输出两件东西：

- `digest.json`：`schema=pybma.digest.v1`，含任务表（名称/方法/状态/耗时/尝试次数/错误码）、
  成功/失败计数、p50/max、最慢三个、失败清单；
- 同名 `.md`：**可以直接作为 `bma_report_build` 的 `extra_sections_json` 输入**（它接受 Markdown 文件路径），
  所以报告附录里的"编排与运行证据"不需要再起 MATLAB 扫目录。

```bash
pybma run tasks.json --n 2 --digest out/digest.json        # 跑完自动写 JSON + MD
pybma report --journal .pybma-run/.pybma-journal.jsonl \
             --work-dir /path/to/work --out out/digest.json   # 事后重建，不启动 MATLAB
```

生成的附录长这样（真实输出，含失败任务）：

```
## 编排与运行证据（pybma）
- 任务 3 个：成功 2，失败 1；并发度未记录。
- 单次调用耗时（成功任务）：p50 24.67 s，最长 24.67 s，合计 30.63 s。
| 任务 | 方法 | 状态 | 耗时 (s) | 尝试 |
| e1_action_potential | model.simulate | OK | 5.96 | 1 |
| enzyme_fit | fit.estimate | OK | 24.67 | 1 |
| goodwin_fit | fit.estimate | TIMEOUT | 0.00 | 1 |
### 失败任务（未隐藏）
- goodwin_fit（fit.estimate）：JOURNAL_FAILED
```

三条设计约束：

1. **失败不隐藏**：失败任务单列一节，带错误码；`n_failed` 直接进 JSON。
2. **不推断**：只搬运台账/产物里已有的事实，不重算、不补全；台账缺 `n_workers` 就写"并发度未记录"。
3. **可重建**：`report` 只读台账与 run 目录，不需要 MATLAB（实测 <0.2 s）。

## 依赖调度（DAG）：上游失败，下游别跑

真实建模流程有依赖，不是平铺清单：

```
literature.ingest → spec.validate → model.build → fit.estimate → report.build
```

`pybma/dag.py` 支持在任务清单里写 `depends_on`：

```json
[
  {"name": "spec", "method": "spec.validate", "params": {"spec_path": "m.json"}},
  {"name": "fit",  "method": "fit.estimate",  "params": {...}, "depends_on": ["spec"]},
  {"name": "rep",  "method": "report.build",  "params": {...}, "depends_on": ["fit"]}
]
```

语义：

- **就绪即派发**：依赖全部成功的任务立刻进池，按预测耗时降序（与 LPT 一致）；
- **失败传播是保守的**：只有显式声明的依赖才传播；上游 `FAILED`/`SKIPPED` → 下游标记
  `SKIPPED` + `PYBMA_UPSTREAM_FAILED`，**不执行**，不浪费 163 s 去跑一个注定没用的拟合；
- 无依赖的任务照常跑，不被牵连；
- 环 / 未知依赖 / 重名在派发前就报 `DagError`，不会跑到一半才发现。

真机验证（`随机HH` 工作区，2 工作区，故意让第二步失败）：

```
bad        → FAILED   (BMA_READJSON: 文件不存在)
after_bad  → SKIPPED  (PYBMA_UPSTREAM_FAILED, upstream=[bad])
ping       → OK
independent→ OK        ← 无依赖，不被牵连
```

`pybma run --dag` 可强制启用；清单里只要出现 `depends_on` 也会自动走 DAG。

## 内容寻址复用（L4）：输入不变，就不调用 MATLAB

指纹定义 `pybma.fp.v1`：

```
sha256( method, 物化后的 params, agent_version, 排序后的上游(名, 指纹) )
```

两个关键设计：

1. **文件按内容哈希**：`spec_path`/`data_csv` 参与指纹的是**文件 SHA-256**，不是路径字符串。
   改 `spec.json` 内容 → 指纹变；只挪位置 → 指纹不变（但产物验证要求文件仍在）。
2. **上游指纹进哈希** → **脏传播自动级联**。改叶子参数，下游指纹自动全变，
   不需要单独维护"哪些下游脏了"——少一套状态，就少一类 bug。

**命中必须验证产物**：条目记录了每个输出文件的 SHA-256，命中时逐个复核；
产物被删/被改 → 按未命中处理（宁可重算，也不返回陈旧结果）。

实测（`随机HH` 工作区，`spec.validate → model.simulate` 两节点图）：

| 场景 | 结果 |
|---|---|
| 首次运行（未命中） | 两个任务执行，22.7 s（含 MATLAB 冷启动） |
| **输入不变，再跑** | **2/2 CACHED，0.12 s，未启动任何 MATLAB 进程**；省下 7.19 s 计算 |
| 只改叶子参数 `I_app` 8→12 | `spec` **CACHED**，`sim` 重算；再跑一次又全命中 |

```bash
pybma run tasks.json --reuse          # 命中则跳过（默认不开启，避免静默复用）
pybma cache stats --work-root W       # 条目数 / 按方法 / 可省时间
pybma cache clear --work-root W
```

写这段时踩到一个真 bug：全部命中后 `inflight` 为空，代码误判为"依赖永远无法满足"，
把后续任务标成 SKIPPED。修法是区分"本轮有进展"与"真的走不动"。
这也说明**缓存的正确性必须用"二次运行"来测**，只测首跑是测不出来的。

## 路线图

- **M0 客户端**（完成）：协议复刻 + CLI + 单测（假服务器线程 + 真子进程杀树）。
- **M1 并发池**（完成）：2.45× 实测。
- **M2 产物索引与遥测**（完成）：`artifacts.py` + `telemetry.py` + `runs/digest/index/stats`。
- **M3 报告/文献迁 Python**（未做）：PDF 后处理、表格解析、报告模板；
  **绘图保留在 MATLAB**（`exportFig`），Python 只做排版与索引。

## 已知限制

- 单客户端内调用串行（协议本身是单线程 inbox）。
- `taskkill` 仅 Windows；Linux 走 `os.kill` 分支（未实测）。
- 未做 MATLAB 并发 license 检测；超内存前没有主动拒绝。
- 未实现断点续跑（任务失败后需重放清单）。
- 索引只记敏感性产物的路径与哈希，不解析其数值。
