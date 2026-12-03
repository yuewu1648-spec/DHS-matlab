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
| `client.py` | 单工作区客户端：spawn / attach / call / cancel / stop |
| `pool.py` | N 工作区并发池、轮转调度、`map` / `map_settled` |
| `tasks.py` | 任务状态机、重试与预算降级、汇总统计 |
| `cli.py` | doctor / call / health / stop / bench / run |

## 路线图

- **M0 客户端**（完成）：协议复刻 + CLI + 10 个单元测试（含假服务器与真子进程杀树）。
- **M1 并发池**（完成）：2.45× 实测。
- **M2 报告/文献迁 Python**（未做）：`literature.ingest` 之外的 PDF 后处理、表格解析、报告模板；
  **绘图保留在 MATLAB**。
- **M3 可观测性**（未做）：每任务 JSONL 事件、队列指标、产物 SQLite 索引。

## 已知限制

- 单客户端内调用串行（协议本身是单线程 inbox）。
- `taskkill` 仅 Windows；Linux 走 `os.kill` 分支（未实测）。
- 未做 MATLAB 并发 license 检测；超内存前没有主动拒绝。
- 未实现断点续跑（任务失败后需重放清单）。
