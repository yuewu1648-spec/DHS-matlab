"""pybma — Python 编排层。

只做调度、并发、任务状态与产物索引；数值计算仍由 MATLAB 内核完成。

模块划分：
    errors    RPC 错误码与可重试分类
    protocol  .bma/server 文件协议（路径、原子写、进程判活）
    client    单个 MATLAB 服务器客户端（spawn/health/call/cancel/stop）
    pool      N 个隔离工作区 × N 个服务器的并发池
    tasks     任务状态机与重试/预算策略
    cli       命令行入口（doctor/call/bench/health/stop）
"""

__version__ = "0.1.0"
PROTOCOL_SCHEMA = "bma.rpc.v1"
