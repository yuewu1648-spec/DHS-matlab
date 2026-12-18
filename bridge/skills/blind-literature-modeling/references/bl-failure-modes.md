# BLIND-LIT 常见失败模式

本文件是 `blind-literature-modeling` 的按需参考：自检、freeze/stop 被拒、或怀疑自己在“过门”而不是建模时加载。

| 失败 | 表现 | 正确做法 |
|---|---|---|
| 偷看主文献 | 用 read/ingest 打开主文献；引用主文献正文 | 只用摘要；ingest 会被拒；引用必须来自参考文献 |
| 摘要式敷衍 | 每篇参考文献只写一句“相关” | 每篇至少一条可核验 quote + 与主问题的关系 |
| 题录当全文 | `from_primary` 后直接说“读完了” | 找全文；没有就 limited + 证据缺口 |
| 把无建模价值当免死金牌 | 大量 `no_modeling_content` | 超过 30%/2 篇会阻止 stop；补读或记为缺口 |
| 伪修复 | `fix_kind:"model"`/`"rebuild"` 但 spec hash 未变 | 真正改模型并提交新快照，或改 fix_kind |
| 到 3 轮就停 | 只做旧 `min_rounds` 轮，没做嵌套自检 | 每个大自检内嵌≥5 个干净小自检，大自检≥4 轮 |
| 只做全局 5 轮小自检 | 4 个大自检共用 5 轮小自检，而不是嵌套 | 每个大自检各自完成≥5 轮干净小自检；大自检提交时检查当前组内小自检数 |
| 把失败尝试当轮次 | 含 fail/open error 的提交被算进小自检 | 先修复再交干净轮次；工具会把失败提交标为 attempt |
| 小自检处理 impossible | 小自检把问题关闭为 impossible/over_budget | 只能在大自检处理；小自检只修 error |
| 假停止 | 还有 open 问题就 stop | 先修/降级并写理由；工具会拒绝 |
| 滥用 impossible | 因为跑得慢/难就写 impossible，不尝试改模型 | 先在大自检推倒/重建模型并记录 `rebuild_attempts≥1`；只有原理性障碍才可关闭为 impossible/over_budget |
| 摘要误抽 | 摘要夹带引言/正文 | 用 `abstract_path` 提供只含摘要的文本 |
| 解封后改写历史 | 把原文机制说成建模时就用了 | 对照表 `evidence_use` 如实写盲建模用了什么；解封后修正要标注 |
