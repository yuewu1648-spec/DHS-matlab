"""RPC 错误码与可重试分类。

分类语义继承 MATLAB bridge（bridge/lib/bridge-client.js）的既有约定：

* ``BMA_TIMEOUT``          调用超时 → 服务器已被杀，**不自动重试**（重试只会翻倍等待）
* ``BMA_SERVER_EXITED``    服务器进程异常退出 → 可重试一次（换新进程）
* ``BMA_SERVER_START_TIMEOUT`` 启动超时 → 可重试一次
* ``BMA_AUTH``             token 不匹配 → 可重试一次（会重新读取状态）
* ``BMA_SPEC_INVALID``     规格错误 → 不可重试，改 spec 再说
* ``BMA_CANCELLED``        被取消 → 不可重试
"""

from __future__ import annotations

RETRYABLE = frozenset(
    {
        "BMA_SERVER_EXITED",
        "BMA_SERVER_START_TIMEOUT",
        "BMA_AUTH",
    }
)

NEVER_RETRY = frozenset(
    {
        "BMA_TIMEOUT",
        "BMA_SPEC_INVALID",
        "BMA_CANCELLED",
    }
)


class BmaError(RuntimeError):
    """MATLAB 侧返回的结构化错误。"""

    def __init__(self, code: str, message: str, details=None, rpc_id: str | None = None):
        super().__init__(f"[{code}] {message}")
        self.code = code
        self.message = message
        self.details = details
        self.rpc_id = rpc_id

    @property
    def retryable(self) -> bool:
        return self.code in RETRYABLE

    def to_dict(self) -> dict:
        return {
            "code": self.code,
            "message": self.message,
            "details": self.details,
            "rpc_id": self.rpc_id,
            "retryable": self.retryable,
        }


class BmaTimeout(BmaError):
    """调用超时（服务器已被杀掉，等待下次惰性启动）。"""

    def __init__(self, message: str, details=None, rpc_id: str | None = None):
        super().__init__("BMA_TIMEOUT", message, details=details, rpc_id=rpc_id)


class BmaServerError(BmaError):
    """服务器生命周期错误。"""


__all__ = [
    "BmaError",
    "BmaTimeout",
    "BmaServerError",
    "RETRYABLE",
    "NEVER_RETRY",
]
