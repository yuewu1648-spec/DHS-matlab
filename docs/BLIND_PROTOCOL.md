# BLIND-LIT 盲文献建模协议（0.15.0）

> 目标：只用**主文献摘要** + **全部参考文献**，重建主文献所研究的问题/目标对应的数学模型；建模期间机械封印主文献全文；自检-修补-重建模多轮，直到剩余问题只能是“一般不可解”或“极度过预算”；最后可选解封，对照自己的模型与原文献模型。
>
> 这是 `bma_blind_*` 四个工具的规范性说明。agent 的操作流程见 `bridge/skills/blind-literature-modeling/SKILL.md`；工具/方法对照见 `docs/TOOL_REFERENCE.md`。

## 1. 设计立场

普通建模流程假定可以通读主文献。BLIND-LIT 刻意破坏这个前提，用来检验 agent 是否真的能从**问题陈述（摘要）**与**邻近证据（参考文献）**独立构建可证伪模型，而不是把主文献的结论“抄”进模型。

因此协议有三条不可协商的规则：

1. 主文献只暴露摘要；全文的读取由工具拒绝，不靠自觉。
2. 每一篇参考文献都要留下**逐字可核验**的证据笔记；quote 由工具到原文比对。
3. 停止由台账判据决定，不由“感觉差不多了”决定；剩余问题必须分类为 fixed / impossible / over_budget。

## 1.1 0.16.0：BL-1…BL-6（盲建回归暴露的六类问题）

0.15.0 的锋刃（摘要封印 + 逐篇 quote + 自检停止）在 Mader 2003 盲建中成立，但暴露了六类“能登记却没强制动作”的问题。0.16.0 把它们变成工具门：

| 编号 | 问题 | 机制 | 工具门 |
|---|---|---|---|
| BL-1 | 摘要含糊表述（“as a function of…”、“time delay”）未登记，直接选了一种解释 | 扫描摘要中的 function_of/delay/threshold/compartment/feedback；每条要有 ≥2 候选解释 + 判别实验 + 选定理由 | `goal.ambiguities`；`missing`/高影响 `open` 阻塞 freeze/stop |
| BL-2 | AMP 由 AK 快速平衡钉死，却与 ADP 并列当独立机制；spec 里没有耦合物种清单 | 扫描摘要/问题中的 AMP/PCr/Pi/ΔG_ATP/ΦΔG/Cr；登记 definition/unit/basis/combination_only；spec `metadata.coupled_species` 校验 | `action:"coupled_species"`；未登记阻塞 freeze/stop；`bma_model_validate` 对 algebraic 池物种报 `BMA_COUPLED_MISSING` |
| BL-3 | 乘积式与 Hill(n=3) 观测等价，却选了 5 参数的 Hill + AMP 调制 | 每个速率模块提交 ≥2 个观测等价写法 + 数值等价误差 + 参数个数 + ΔAICc；ΔAICc≥8 必须选最简 | `action:"equivalence"`；freeze 前至少 1 个模块（可调） |
| BL-4 | `r(VmaxGly,KgADP)=-0.99999995` 已报告，但没有折叠/处置动作 | `bma_model_identifiability` 自动写 `artifacts/identifiability_actions.json`（共线对/零空间/动作） | `action:"identifiability"` 逐条折叠/报告组合量/接受限制；open 阻塞 freeze/stop |
| BL-5 | 摘要抽取失败、R2 PDF 损坏 | 摘要：abstract_path → 本地 → DOI（Europe PMC → Crossref）；PDF：Text Analytics 失败/过短时 PyMuPDF 回退 | `bma_blind_start` 自动回退并记录 source；`readSourceText` 自动回退 |
| BL-6 | impossible 只写“不可解”，没写需要什么数据 | impossible 必填 `data_needed`（≥20 字），与 reason/why_general/evidence 一起写入 summary | `validateIssue` / `evaluateStop` / `blind_summary.md` |

### BL-1 摘要含糊表述登记

`bma_blind_check action:"goal"` 的 `goal_json.ambiguities`：

```json
{
  "source_term": "delay",
  "abstract_quote": "time delay in transport",
  "candidates": [
    {"id": "C1", "interpretation": "一阶滞后（有限时间常数）", "discriminating_experiment": "阶跃响应初始斜率有限"},
    {"id": "C2", "interpretation": "纯死时间（输出延迟后突变）", "discriminating_experiment": "阶跃后输出严格为零直到延迟结束"}
  ],
  "chosen": "C1",
  "choice_reason": "一阶滞后物理可实现，且阶跃响应可与死时间区分",
  "impact": "high",
  "status": "resolved"
}
```

扫描器识别 5 类触发词：`function_of` / `delay` / `threshold` / `compartment` / `feedback`。`abstract_quote` 必须逐字出现在摘要（归一化后）；每个候选必须有 ≥10 字的解释和 ≥10 字的判别实验；`resolved` 必须有 `chosen` 与 ≥20 字理由。工具把 `missing`（未登记）与 `open_high`（高影响仍 open）写进协议；freeze/stop 都会阻塞。

### BL-2 代数耦合物种清单

`bma_blind_check action:"coupled_species"`：

```json
[
  {"id":"AMP","definition":"KAK*ADP^2/(ATPtot-ADP)","unit":"mM",
   "basis":"fast_equilibrium","identifiability_scope":"combination_only",
   "appears_in":["glycolysis"],"notes":"AK 快速平衡；只能报告组合量"}
]
```

`bma_blind_start`/`goal` 会扫描摘要与问题中的池物种（AMP/PCr/Pi/ΔG_ATP/ΦΔG/Cr），缺条目即 `missing`，freeze/stop 阻塞。spec 侧新增 `metadata.coupled_species`（同结构），`bma.spec.validate` 会：
- 对 `variables[].kind="algebraic"` 且 id 属于池词表的变量，要求登记；否则 `BMA_COUPLED_MISSING`；
- 校验 definition/unit/basis/`identifiability_scope`；声明 `identifiable` 时必须给 `identifiable_basis`；
- 盲建模 freeze 时把协议清单作为 `blind_coupled_species` 传给校验器：本 spec 实际用到的清单 id 必须在 `metadata.coupled_species` 中声明。

边界：静态校验不能从任意内联公式推断“这就是 AMP”；协议层用摘要/问题词表 + 强制清单覆盖这一类语义遗漏。

### BL-3 等价类 + 简约性

`bma_blind_check action:"equivalence"`：

```json
[{
  "module": "glycolysis",
  "variants": [
    {"id":"E1","expression":"VmaxGly*ADP^3/(KgADP^3+ADP^3)","parameters":5},
    {"id":"E2","expression":"VmaxGly/(1+ks2/(ADP*AMP))","parameters":1}
  ],
  "equivalence": {"max_rel_error": 7.5e-16, "n_states": 15, "range": "ADP 0.01-1 mM; ATP 3-8 mM"},
  "selected": "E2",
  "delta_aicc": 8.0,
  "choice_reason": "同优度下 ΔAICc≥8，按简约性选参数最少的乘积式"
}]
```

`max_rel_error` 必须 ≤1e-8；`delta_aicc ≥ 8` 时必须选参数最少的写法（否则 `BMA_EQUIVALENCE_INVALID`）。freeze 前至少 `min_equivalence_modules`（默认 1）个条目；不足 `BMA_EQUIVALENCE_MISSING`。

### BL-4 可辨识性 → 动作

`bma_model_identifiability` 在 `run_dir` 下自动写 `artifacts/identifiability_actions.json`：

```json
{
  "schema":"bma.identifiabilityActions.v1",
  "model":"m7","rank":2,"n_params":5,"deficient":true,"status":"open",
  "actions":[
    {"id":"IA1","kind":"collinear_pair","params":["VmaxGly","ks2"],
     "metric":-1.0,"reason":"灵敏度列相关","status":"open","resolution":""}
  ]
}
```

`bma_blind_check action:"identifiability"` 读取/更新它：

```json
[{"id":"IA1","status":"reported_combination",
  "resolution":"报告 VmaxGly/ks2 组合量，不再给个体参数 CI"}]
```

允许状态：`open|folded|reported_combination|accepted_limitation|not_applicable`。freeze/stop 要求文件存在且 `open=0`；否则 `BMA_IDENTIFIABILITY_MISSING/OPEN`。

### BL-5 抽取鲁棒化

摘要回退链（`bma_blind_start`）：
1. `abstract_path`（只含摘要的 UTF-8 文本）；
2. 本地 section/heading/inline 抽取；
3. DOI 元数据：Europe PMC（`resultType=core`）→ Crossref；URL 编码 DOI，失败重试一次；
4. 仍失败：`BMA_ABSTRACT_NOT_FOUND`，错误信息带 DOI 与 `abstract_path` 提示。

PDF 回退（`bma.io.internal.readSourceText`）：`extractFileText` 抛错或文本 <50 字符时，调用 PyMuPDF 脚本 `pdf_text_pymupdf.py`（`pymupdf`/`fitz`），文本写入临时 UTF-8 文件后读回；成功时 `info.reader='pymupdf_text'` 并 warning。纯图像扫描件仍可能得到空文本，此时按 `limited`/`abstract_path` 处理，不伪造。

### BL-6 “不可知”报告模板

`impossible` issue 除原有 `reason≥80`、`why_general≥60`、`evidence≥20` 外，新增必填 `data_needed≥20`：

> 一般不可解的理由 + 需要什么数据/实验才能解 + 已试过什么

`blind_summary.md` 的问题台账会追加“所需数据”列内容；缺 `data_needed` 的新协议（rules_version ≥0.16.0）在 `round` 阶段即被拒绝。旧的 0.15.x 协议保持可加载，不追溯阻塞。

## 1.2 0.17.0：词表可配置（去单篇文献特化）

0.16.0 的 BL-1/BL-2 词表来自 Mader 2003 摘要，属于**启发式默认值**，不是协议本体。0.17.0 把它们拆成可配置词表：

```json
// bma_blind_start(..., vocabulary_json)
{
  "ambiguity_terms": [
    {"id":"ultraslow","label":"超慢过程","phrases":["ultraslow","very slow"],"impact":"high","strict":true}
  ],
  "coupled_species": [
    {"id":"NADH","label":"NADH/NAD+ 池","phrases":["NADH","NAD+"],"unit":"mM","impact":"high","strict":true}
  ],
  "disable": ["Cr"]
}
```

- 每个 term 可给 `phrases`（自动加词边界）或 `pattern`（直接正则）；`strict` 缺省按 `impact`（high→true，否则 false）。
- 解析后的完整词表写入 `blind/protocol.json.vocabulary`，复现时不再依赖代码版本。
- **strict vs advisory**：只有 strict 检测项未登记才阻塞 freeze/stop；advisory 进入 `missing_advisory`，在 `status`/`summary` 中显示但不阻塞。默认 strict：`function_of`/`depends_on`、`delay`、`feedback`，核心磷酸池 `AMP/PCr/Pi/dGATP/PhiDG`；其余默认 advisory。
- 默认触发词扩充：`depends on/dependent on`、`sigmoid\w*`（含 sigmoidal）、`saturat\w*`、`Michaelis`、`plateau`、`two-pool`、`hysteresis/history-dependent/memory`、`biphasic/non-monotonic/U-shaped`、`adaptation/adaptive`。
- 默认耦合池扩充：NADH/NAD+、NADPH/NADP+、GSH/GSSG、Ca2+、Mg2+（advisory）。
- 旧 0.16 协议没有 `missing_strict` 时按 `missing` 处理，保持原阻塞行为；新协议写入 `missing_strict`。

### spec 侧的去硬编码

`bma.spec.validate` 不再把 `AMP/PCr/Pi/...` 固定名单当 error：

- 普通校验：浓度量纲（unit 不含 `/`）的 algebraic 变量被使用但未在 `metadata.coupled_species` 登记 → `BMA_SPEC_WARN_COUPLED_UNREGISTERED`（warning）。
- blind freeze：`strict_coupled_pool=true` 且 `coupled_pool_ids` 为协议 strict 池 id → 未登记才 `BMA_COUPLED_MISSING`（error）。
- 通量型 algebraic（如 Jox/Jgly，单位 `mM/s`）不会被误判为池物种；`Pi` 作为普通 algebraic 变量在普通校验中只 warning。
- 配置的池 id 即使没有同名变量（例如内联 AMP 公式），只要在 `coupled_pool_ids` 中且被使用/声明，也按 strict 规则要求登记。

## 1.3 0.18.0/0.19.0：嵌套大/小自检（1.8.0 起，1.9.0 收紧为每个大自检内嵌）

旧协议 0.15–0.17 的单一 round 语义仍可加载；新协议 `rules_version="0.18.0"` 把自检拆成两层：

- **小自检 `scope:"small"` 修 error**：每个大自检内最低 **5 个干净轮次**。含 `fail` 检查或仍有 open error 的提交只是 `attempt`，不占轮次；修好 error 后重新提交干净轮次。错误修复本身不消耗轮次。
- **大自检 `scope:"large"` 修 impossible/模型级问题**：最低 **4 个干净轮次**；每个大自检内部必须嵌套至少 **5 轮新的干净小自检**（0.19.0；因此合计至少 20 轮干净小自检）；可完全推倒重建模型（`fix_kind:"rebuild"` + 新 spec hash）。
- **error/ impossible 分层**：issue 新增 `level:"error"|"impossible"`。小自检不能处理 `level:"impossible"` 或 `impossible/over_budget` 终态；这些只能在大自检处理。
- **impossible 不能直接逃避**：关闭为 `impossible`/`over_budget` 必须发生在 large 轮次、`level:"impossible"`、`rebuild_attempts>=1`，并且 issue 发现后至少提交过一次 hash 变化的 `model_specs`（口头声明会被 `BMA_MODEL_UNCHANGED` 拒绝），同时保留 BL-6 的 reason/why_general/evidence/data_needed（或 over_budget 的预算证据）。工具要求先尝试改模型/换结构。
- **预算**：`budget_seconds` 默认 0（无默认时间上限），`min_rounds` 只是小自检兼容别名；`over_budget` 只在确实极端超预算且已尝试模型重建时使用。不要因预算担心而放弃解决。
- **计数**：只有干净提交才写入 `small_rounds`/`large_rounds` 并增加 `small_completed`/`large_completed`；所有提交（含失败）写入 `attempts` 供审计。`rounds` 仍保存已计数的合并列表（只增字段）。
- **兼容**：0.18.0 旧协议沿用“全局 5 小 + 大自检前至少 1 小”的旧语义；0.19.0 新协议要求每个大自检各自内嵌 5 个小自检；更旧协议仍按单一 `rounds`/`min_rounds`。`bma_blind_start` 新协议默认 `min_small_rounds=5`（每个大自检内）、`min_large_rounds=4`。

## 2. 工具与 RPC

| 工具 | MATLAB 方法 | Worker | 用途 |
|---|---|---|---|
| `bma_blind_start` | `blind.start` | heavy | 封印主文献、只抽摘要、建参考文献清单 |
| `bma_blind_note` | `blind.note` | heavy | 逐篇参考文献笔记 + quote 核验 + coverage |
| `bma_blind_check` | `blind.check` | control | goal（含 BL-1 ambiguities）/ coupled_species / equivalence / identifiability / references / round / freeze / stop 台账 |
| `bma_blind_reveal` | `blind.reveal` | heavy | 解封（stop 后）+ 8 维模型对照 |

`bma.io.ingest` 在读取前调用 `bma.blind.enforceSeal`，因此任何调用路径（包括 `bma_literature_ingest` 以及 MATLAB 内部直接调用）都会命中封印。1.7.2 起 `bma.io.extractPdfMath` / `bma_literature_equations` 也在渲染前调用同一封印检查，主文献 PDF 的公式裁图同样被拒绝（`BMA_SEALED`）。

## 3. 封印模型（两层）

| 层 | 文件 | 作用 |
|---|---|---|
| run 级 | `<run_dir>/blind/protocol.json` 的 `guard.sealed` | 保护当前 run 的 ingest |
| 工作区级 | `<work_dir>/.bma/blind/seals.json` | 防止“新建一个 run 再 ingest”绕过封印 |

匹配规则：主文献**规范路径相同**或**SHA-256 相同**都拒绝。`bma_blind_reveal` 在 ingest 之前把两层都置为未封印；若 ingest 失败则回滚为封印。

诚实性边界：agent 仍拥有通用文件工具，若违反协议直接用 `read`/`pwsh` 打开主文献，工具层无法检测。协议把它定义为**违反协议**，并在报告的诚信声明中要求写明“未读取全文”。机械封印覆盖的是“误调用 ingest / 换 run 绕过 / 复制文件改名”这类可自动阻止的路径。

## 4. 数据模型（`protocol.json`，schema `bma.blindProtocol.v1`）

```json
{
  "schema": "bma.blindProtocol.v1",
  "run_id": "r20261123-...",
  "status": "sealed",
  "created_at": "2026-11-23T...",
  "updated_at": "...",
  "primary": {
    "source_path": "<abs>",
    "source_rel": ".bma/.../paper.pdf",
    "bytes": 123456,
    "sha256": "64 hex",
    "title": "...",
    "format": "pdf",
    "abstract": {
      "text": "只含摘要",
      "source": "section|regex_heading|regex_inline|provided_file",
      "section_id": "s2",
      "confidence": "high|medium|low",
      "chars": 1234,
      "warnings": []
    },
    "sealed_at": "..."
  },
  "guard": {"sealed": true, "ingest_blocked": true, "full_text_exposed": false, "note": "..."},
  "options": {"min_rounds": 5, "min_small_rounds": 5, "min_large_rounds": 4,
              "budget_seconds": 0, "max_references": 300, "allow_citation_only": true},
  "question": {
    "question": "≥40 字，来自摘要",
    "objective": "≥20 字",
    "success_criteria": ["≥2 条可判定判据"],
    "out_of_scope": [],
    "recorded_at": "..."
  },
  "references": [
    {
      "id": "R1", "citation": "...", "path": "...", "abs_path": "...",
      "url": "", "doi": "", "bytes": 0, "sha256": "...", "format": "pdf",
      "access": "file|citation_only|url", "status": "pending|read|limited",
      "note_path": "blind/notes/R1.json", "text_path": "blind/refs/R1/text.txt",
      "text_chars": 0, "depth": "full_text|abstract_only|citation_only",
      "verified": true, "read_at": "...", "access_limited_reason": "",
      "added_from": "dir|list|bibliography", "source": "file|list|bibliography",
      "no_modeling_content": false, "claims_count": 0,
      "quotes_verified": 0, "note_status": "verified"
    }
  ],
  "coverage": {
    "total": 0, "read": 0, "verified": 0, "limited": 0, "pending": 0,
    "no_modeling": 0, "with_claims": 0, "percent": 0, "complete": false,
    "blocking_ids": [], "limited_reasons": [],
    "depths": {"full_text": 0, "abstract_only": 0, "citation_only": 0, "none": 0}
  },
  "model": {
    "frozen": false, "current": 0, "versions": [],
    "primary_spec": "", "primary_sha256": "", "latest": {"round": 1, "models": []}
  },
  "selfcheck": {
    "rounds": [], "small_rounds": [], "large_rounds": [], "attempts": [],
    "issues": [], "rounds_completed": 0, "small_completed": 0, "large_completed": 0,
    "model_rebuilds": 0,
    "started_at": "...", "elapsed_seconds": 0,
    "stop": {"met": false, "verdict": "", "note": "", "evaluated_at": "", "reasons": []},
    "summary_path": "blind/blind_summary.md"
  },
  "reveal": null
}
```

## 5. 摘要提取

优先级：

1. `abstract_path` 提供的外部摘要（权威）；
2. sectionize 识别到的 Abstract/Summary 章节（`confidence=high`）；
3. 行锚点 `^\\s*Abstract\\s*$`（`medium`）；
4. 行内 `Abstract: ...`（`low`，可能夹带引言，出现 warning）。

都失败时抛 `bma:blind:abstract_not_found`，**不猜**、不返回正文。摘要长度上限：外部 12000、section 6000、行内 4000 字符；截断会 warning。摘要档案 `blind/primary_abstract.md` 只含摘要与元数据。

真实出版社/双栏 PDF 的 Abstract 可能被 Text Analytics 拆散或乱序（例如 "Abstract" 后直接正文、摘要在版面上被前一栏截断）。这种情况工具宁可报 `BMA_ABSTRACT_NOT_FOUND`，也不返回半段摘要或正文；请用 `abstract_path` 提供只含摘要的 UTF-8 文本。已实测：合成 fixture `paper.pdf` 可得到 section 摘要（1360 字符）；Springer 双栏 review `s00421-002-0676-3.pdf` 会正确拒绝（需外部摘要）。

## 6. 参考文献

来源可组合：

- `references_dir`：递归扫描 `.pdf/.docx/.txt/.md/.markdown/.html/.htm`，排除主文献（路径 + SHA-256）。
- `references_json`：JSON 数组或 JSON 文件路径；元素为字符串（题录）或 `{citation, path, url, doi}`。
- `from_primary=true`：只从主文献 References 章节抽题录字符串（工具内部解析，不暴露正文/参考文献章节原文）。

`bma_blind_note` 的核验：

- 对有文件的条目：抽取全文文本到 `blind/refs/<id>/text.txt`（按 SHA-256 缓存），把每条 claim 的 `quote` 归一化（大小写/空白/弯引号/破折号/软连字符）后做子串匹配；失败报 `BMA_QUOTE_NOT_FOUND` 并列出失败 quote。
- 对只有题录的条目：只能核对题录字符串；`depth=citation_only`、`access_limited_reason`（≥60 字），status=`limited`。
- 无法抽取文本的扫描件：同样只能 limited；不能假装 verified。
- `no_modeling_content=true` 需要 reason（≥80 字）；coverage 记录 `no_modeling` 比例，`evaluateStop` 对“超过 30% 或 2 篇”的情况阻止 stop，防止“批量标记无关”的形式主义。

## 7. 自检与问题台账

`round` 输入：

```json
{
  "scope": "small|large",
  "summary": "≥80 字",
  "checks": [{"name": "...", "result": "pass|fail|skipped", "evidence": "..."}],
  "issues": [
    {"category": "evidence|coverage|units|structure|parameters|identifiability|numerics|reproduction|reporting|other",
     "severity": "P0|P1|P2|P3", "title": "≥10", "detail": "≥20",
     "status": "open|fixed|impossible|over_budget",
     "level": "error|impossible", "rebuild_attempts": 0,
     "fix": "≥20", "fix_kind": "model|rebuild|parameter|evidence|report|method", "evidence": "≥10",
     "reason": "≥80", "why_general": "≥60", "data_needed": "≥20", "evidence": "≥20",
     "budget": {"spent_s": 0, "limit_s": 0}, "covers_references": ["R3"]}
  ],
  "model_specs": [{"name": "m1", "spec_path": "...", "role": "primary|alternative"}],
  "elapsed_seconds": 600
}
```

校验规则：

- ≥3 个 checks；每个必须有 name/result/evidence；有 `fail` 必须至少一条 issue。
- `scope` 默认 small；small 只处理 error，large 处理 impossible/模型级问题。0.19.0 起每个 large 必须内嵌至少 `min_small_rounds`（5）轮新的干净 small（否则 `BMA_LARGE_UNFRAMED`）；0.18.0 旧协议要求至少 1 轮。
- 只有无 fail 检查且无对应 open issue 的提交才计入 completed；否则只记为 attempt。小自检的 open error 不阻塞大自检，但会阻止小自检计数；大自检要求 error/impossible 均无 open。
- 新 issue 必须有 category/severity/title/detail；id 由工具分配（`I1…`），更新已有 issue 必须带 id。
- `fixed`：fix ≥20、fix_kind ∈ {model,rebuild,parameter,evidence,report,method}、evidence ≥10。
- `impossible`：只能在 large 轮次关闭，level="impossible"、rebuild_attempts≥1、issue 发现后实际有 hash 变化的 model_specs、reason ≥80、why_general ≥60、evidence ≥20、data_needed ≥20（rules_version ≥0.16.0；旧协议不追溯）；否则 `BMA_ISSUE_INVALID`、`BMA_SCOPE_INVALID` 或 `BMA_MODEL_UNCHANGED`。
- `over_budget`：只能在 large 轮次关闭，level="impossible"、rebuild_attempts≥1、issue 发现后实际有 hash 变化的 model_specs、reason ≥80、evidence ≥20、budget.spent_s ≥ 2×limit_s（limit_s>0）。
- `fix_kind="model"` 或 `"rebuild"`：必须提交 `model_specs`，且至少一个 spec 的 SHA-256 与上一轮不同；否则 `BMA_MODEL_UNCHANGED`。`rebuild` 允许更换整个模型结构。
- 每个 spec 必须是可通过 `bma.spec.validate` 的 `bma.modelSpec.v1`；否则 `BMA_MODEL_INVALID`。

每个提交保存 checks/issues/新增与关闭项/model 快照到 `attempts`；只有计数的提交写入 `small_rounds`/`large_rounds`/`rounds`。任何提交都会重置 stop（需要重新判定）。

## 8. 停止判据（`stop`）

全部满足才允许：

1. `question.question` 已记录；BL-1 无 `missing_strict`，无高影响 `open`（`missing_advisory` 只显示不阻塞）；
2. 参考文献总数 > 0；`read == total`，或 `limited`/`pending` 的 id 全部被某个 `impossible`/`over_budget` 问题的 `covers_references` 覆盖；`no_modeling` 不超限；
3. BL-2 无 `missing_strict`（所有 strict 池物种已登记定义/单位/combination_only；advisory 只显示）；
4. BL-3 等价类 ≥ `min_equivalence_modules` 且全部合法；
5. BL-4 `artifacts/identifiability_actions.json` 存在且 `open=0`；
6. 0.19.0 新协议：`large_rounds >= min_large_rounds`（默认 4），且每个 large 的 `nested_small_rounds >= min_small_rounds`（默认 5；每大自检内嵌 5 轮干净小自检）；0.18.0 旧协议按全局 `small_rounds >= 5` 与每个大自检至少 1 小；更旧协议仍为 `rounds >= min_rounds`；
7. 没有 `open` 问题；
8. 每个 `impossible`/`over_budget` 重新校验论证字段、`data_needed`、`rebuild_attempts>=1` 与预算比例（新协议）；
9. `model.frozen == true` 且至少有一次冻结版本。

不满足时 `bma:blind:stop_blocked` 返回全部原因。`stop` 写 `blind/blind_summary.md`；`verdict=passed|stopped_with_limits`，后者需要 `note ≥60` 字。

## 9. 解封与对照

`reveal` 的前置：`status=sealed` + stop 通过 + 模型冻结。步骤：

1. 把 `guard.sealed=false`（run + 工作区登记）并保存；
2. `bma.io.ingest` 主文献到 `<run_dir>/literature/<doc_id>/`；
3. 失败则回滚封印；
4. 记录 `reveal {revealed_at, doc_id, text_path, sections_path, figures_path, char_count}`。

`compare` 要求 8 个维度齐全：

`question, model_class, state_variables, mechanisms, parameters, assumptions, behavior, evidence_use`

每维：`{key, agent≥8, paper≥8, agreement:match|partial|diverge|not_comparable, evidence≥10, gap, follow_up}`；`partial`/`diverge` 必须给 `follow_up≥10`。顶层：`verdict`、`summary≥100`、`limitations?`。写 `blind/model_comparison.json|md`。

## 10. 产物与报告

| 产物 | 用途 |
|---|---|
| `blind/protocol.json` | 状态机与全部台账（可审计） |
| `blind/primary_abstract.md` | 唯一允许阅读的主文献内容 |
| `blind/refs/<id>/text.txt` | 参考文献缓存（供 quote 核验/精读） |
| `blind/notes/<id>.json` | 逐篇笔记 + 核验结果 |
| `blind/blind_summary.md` | stop 后生成的报告小节（覆盖/轮次/问题/停止判定） |
| `blind/model_comparison.md` | 解封后 8 维对照 |

报告必须把 `blind_summary.md`（和已生成的 `model_comparison.md`）作为 `bma_report_build` 的 `extra_sections_json` 嵌入；局限必须写明盲建模证据边界。

## 11. 版本兼容

- 0.15.0 新增，MINOR：4 个 `bma_blind_*` 工具、`blind.*` RPC 方法、`blind/` 产物；旧工具名/参数/返回不变。
- 0.16.0，MINOR：`blind/protocol.json` 增加 `rules_version`（新协议 `0.16.0`；旧协议缺省按 `0.15.0` 加载，不追溯 BL-1…BL-4/BL-6 门）；新增 `question.ambiguities`、`coupled_species`、`equivalence`、`identifiability` 字段与 `action:"coupled_species"|"equivalence"|"identifiability"`；`bma_model_identifiability` 增写 `artifacts/identifiability_actions.json`；`bma.spec.validate` 新增可选第三参数与 `metadata.coupled_species` 校验（algebraic 池物种未登记为 error，普通 ODE 规格不受影响）；`bma_blind_start` 增可选 `doi`/`abstract_fallback`/`network_timeout`/`min_equivalence_modules`；损坏/无文本 PDF 自动 PyMuPDF 回退；impossible 新协议要求 `data_needed`。旧工具名/必填参数不变。
- 0.17.0，MINOR：新增 `blindVocabulary` 与 `bma_blind_start` 的 `vocabulary_json`；`blind/protocol.json` 只增 `vocabulary`、`question.ambiguity_scan.missing_strict`、`coupled_species.missing_strict`；检测项增加 `strict`，非 strict 进入 `missing_advisory` 不阻塞；`bma.spec.validate` 去掉固定池名单，普通校验只 warning、blind strict 模式才 error（`coupled_pool_ids` 由协议传入）。旧 0.16 协议无 `missing_strict` 时按 `missing` 兼容。
- 1.7.2，PATCH：`bma.io.extractPdfMath` 新增可选 `RunDir`，渲染前调用 `bma.blind.enforceSeal`；`bma_literature_equations` 自动传入当前 run_dir，主文献 PDF 的公式裁图也被 `BMA_SEALED` 拒绝；非盲建调用不传 `RunDir` 时行为不变。
- 1.8.0，MINOR：盲建协议 `rules_version=0.18.0` 新增嵌套 `small`/`large` 自检、`small_rounds`/`large_rounds`/`attempts`、`min_small_rounds`(5)/`min_large_rounds`(4)、issue `level`/`rebuild_attempts`/`found_scope`/`closed_scope` 与 `fix_kind:"rebuild"`；旧协议按原 `rounds`/`min_rounds` 兼容。`bma_blind_start` 新增可选 `min_small_rounds`/`min_large_rounds`；`bma_blind_check action:"round"` 的 `round.scope` 控制大小自检。
- 1.9.0，MINOR：盲建协议 `rules_version="0.19.0"` 把“全局 5 小 + 大自检”收紧为**每个大自检内嵌至少 5 轮干净小自检**（大自检仍至少 4 轮）；新增 `large_rounds[].nested_small_rounds`，每个大自检提交时校验当前组内干净小自检数；0.18.0 旧协议保持旧语义，工具名/必填参数/`bma.modelSpec.v1` 不变。
- `bma.io.ingest` 新增封印检查；没有 blind 协议的 run 行为完全不变。
- `bma.util.sha256File` 为复用工具（artifact import 改为调用它，行为不变）。
