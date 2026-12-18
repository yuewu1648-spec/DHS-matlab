---
name: blind-literature-modeling
description: BLIND-LIT 盲文献建模协议：只用主文献摘要 + 全部参考文献重建主文献研究的问题/目标，机械封印主文献全文，逐篇参考文献逐字证据笔记，自检-修补-重建模多轮直到只剩 impossible/over_budget 问题，最后可选解封并对照原文献模型；在用户要求“摘要+参考文献”盲建模时加载。
whenToUse: 用户给出一篇主要原文献和全部参考文献，要求建模期间不得查看主文献摘要以外内容，或要求“盲重建/预注册”该文献的问题或模型时。
---

# BLIND-LIT：盲文献建模协议（0.15.0）

## 0. 三个不可协商的约束

1. **主文献只许看摘要。** 建模期间不得用 `read`/`pwsh`/`grep`/`bma_literature_ingest`/`bma_literature_equations` 打开主文献文件；图、表、正文、参考文献表以外的内容都不行。唯一可读的是 `bma_blind_start` 写出的 `blind/primary_abstract.md`。`bma_literature_ingest` 与 1.7.2 起的公式裁图工具会按路径和 SHA-256 拒绝主文献（同一工作区新建 run 也会被拒）；绕过封印的工具行为属于违反协议，不是“聪明”。
2. **每一篇参考文献都要看。** 不得抽样、不得只看标题、不得把主文献的参考文献表当作“读过全文”。每篇都要用 `bma_blind_note` 留下可核验笔记：至少一条逐字 `quote`（工具会到原文中比对，转述/编造会被拒绝），并说明它与主问题的关系。只有题录、扫描件无文本时，只能记 `citation_only` + `limited`，并在自检中作为证据缺口登记。
3. **停止必须满足判据，不能“感觉差不多了”。** 0.18 嵌套自检至少 **5 轮干净小自检**（修 error）和 **4 轮干净大自检**（修 impossible，可推倒重建）；失败的提交不算轮次。所有问题只能是 `fixed` / `impossible` / `over_budget`；`impossible` 必须先尝试模型修改（`rebuild_attempts≥1`）并说明为什么在一般情况下不可能解决，`over_budget` 要满足已花费 ≥ 2× 申报预算。最后模型必须冻结（且每个 spec 通过 `bma_model_validate`）。

## 1. 与普通工作流的区别

普通流程 G1 是“通读主文献关键章节”。BLIND-LIT 中 G1/G2.5/G7（文献图复现）**不适用**：主文献的图与结果不可见，因此：

- 建模目标来自**摘要里的问题/目标**，不是主文献的结果或图；
- 机制、参数、条件只能来自**参考文献**；
- 不能承诺复现主文献图；能承诺的是“对摘要问题的可证伪预测 + 参考文献支持的结构/参数”；
- 解封后才可以（可选）读全文、看原图、对照原文献模型。

## 2. 产物布局

```
<run_dir>/blind/
├─ protocol.json            # 状态机：sealed/revealed、清单、coverage、selfcheck、freeze
├─ primary_abstract.md      # 唯一可读的主文献内容（摘要 + 元数据）
├─ seals.json              # 工作区级封印登记（在 <work_dir>/.bma/blind/）
├─ refs/<id>/text.txt      # 参考文献抽取文本缓存（供 quote 核验/阅读）
├─ notes/<id>.json         # 每篇参考文献的笔记与核验结果
├─ blind_summary.md        # stop 后生成的报告小节
├─ model_comparison.md     # 可选：解封后的模型对照
└─ model_comparison.json
```

## 2.5 强制清单（BL-1…BL-6，freeze/stop 会卡）

完整字段、JSON 示例与 freeze 顺序见本 skill 目录的 `references/bl-gates.md`；在做 BL-1…BL-6 之前先读它。要点：

- **BL-1 摘要含糊表述**：strict 触发词逐条登记到 `goal.ambiguities`（逐字 quote + ≥2 候选解释 + 判别实验 + 选择理由）；`missing_strict`/高影响 `open` 阻塞 freeze/stop。
- **BL-2 代数耦合物种**：strict 池物种登记 definition/unit/basis/`identifiability_scope`；spec 的 algebraic 池物种同时写 `metadata.coupled_species`；`missing_strict` 阻塞。
- **BL-3 等价类**：≥`min_equivalence_modules` 个速率模块，每个 ≥2 个观测等价写法；`max_rel_error≤1e-8`，`ΔAICc≥8` 选参数最少的写法。
- **BL-4 可辨识性动作**：`identifiability_actions.json` 的 open 必须关闭（folded / reported_combination / accepted_limitation / not_applicable）。
- **BL-5 抽取鲁棒化**：摘要与 PDF 自动回退；仍失败用 `abstract_path` 或标 `limited`，不伪造。
- **BL-6 impossible 模板**：`reason≥80` + `why_general≥60` + `data_needed≥20` + `evidence≥20`；缺 `data_needed` 在 round 阶段即 `BMA_ISSUE_INVALID`。

**freeze 门顺序**：BL-1 → BL-2 → BL-3 → BL-4 → 每个 spec `bma_model_validate`（含 `metadata.coupled_species`）→ 记录冻结版本；任何一项失败都会列出原因。

## 3. 操作序列

### B0 识别材料（不要先偷看）

- 找主文献：用户明确给出的那一篇（路径/标题）。
- 找参考文献：一个目录（推荐）、一份 JSON 清单，或主文献的 References 列表。
- 分不清哪篇是主文献、或多篇候选时，用 `ask_user_question` 问一次；**不要**先 `bma_literature_ingest` 或 `read` 主文献来判断。
- 用 `todo_write` 建 B0–B8 列表（与普通 G0–G9 不混用）。

### B1 封印 + 摘要

```json
bma_blind_start({
  "primary_path": "<主文献绝对路径或相对 work_dir>",
  "references_dir": "<参考文献目录，递归扫描 PDF/DOCX/TXT/MD/HTML>",
  "min_small_rounds": 5,
  "min_large_rounds": 4,
  "budget_seconds": 0
})
```

- 摘要提取失败、或章节识别不可靠时：把**只含摘要**的 UTF-8 文本写成文件，用 `abstract_path` 传入。绝不“从正文里截一段当摘要”。
- 从主文献 References 列表起清单可用 `from_primary=true`：工具只返回题录字符串，不暴露正文；题录仍需逐篇找全文并读。
- 返回的 `run_dir` 固定不变；后续所有工具都传它。**不要中途换 run**（换 run 会丢掉协议；且同一工作区的封印登记仍会阻止读主文献）。
- 其它 start 选项：`max_references`（默认 300）、`abstract_fallback`（默认 true）、`network_timeout`（默认 25 s）、`min_equivalence_modules`（默认 1）、`doi`（覆盖 DOI 识别）；`force=true` 会覆盖已有协议，正常建模不要用。
- 中途发现新参考文献：用 `bma_blind_check action:"references"` + `references_dir`/`references_json`/`from_primary` 追加，不要新建 run、不要手工改 `protocol.json`。
- 启动后 `matlab_status` 无需重复调用，除非后端异常。

### B2 问题/目标

```json
bma_blind_check({
  "run_dir": "<run_dir>",
  "action": "goal",
  "goal_json": {
    "question": "≥40 字：主文献摘要要研究/回答的问题（不是你的模型问题）",
    "objective": "≥20 字：本次建模要交付什么（结构、参数、可证伪预测）",
    "success_criteria": ["≥2 条可判定判据", "例如：能复现某方向/量级，或能区分两个机制"],
    "out_of_scope": ["明确不做什么（如主文献图复现、未给数据的定量拟合）"],
    "ambiguities": ["BL-1 要求：摘要扫描到的每个含糊项一条，见 §2.5 与 references/bl-gates.md；缺了 stop 会被阻塞"]
  }
})
```

问题必须来自摘要原文，不能自己发明一个更好做的问题。成功判据要能判定“通过/不通过”，不能写“模型合理”。goal 返回的 `ambiguities.missing` 与 `coupled_species.missing` 必须清零后再往下走。

### B3 逐篇参考文献（核心）

先看 `bma_blind_check action:"status"` 的清单，拿到 `R1…Rn` 和 `path`。对每一篇：

1. **读**：`bma_literature_ingest` 处理该参考文件（或在 note 后读 `blind/refs/<id>/text.txt`），至少读摘要 + 结果/方法关键段；能做全文就全文。不要只看标题。**参考文献 PDF 的公式层也可能损坏**：若 ingest 返回 `math_broken=true`，按普通工作流的公式层硬规则，用该参考文件自己的 `equations/crops/*.png`（或对**参考文献**调用 `bma_literature_equations`）逐张 `read_image` 转录；不要用 `text.txt` 中的乱码公式，也不要用它去反推参数。主文献 PDF 仍被封印，公式裁图工具对主文献同样返回 `BMA_SEALED`。
2. **记**：`bma_blind_note`，`note_json`：

```json
{
  "depth": "full_text",
  "title": "…",
  "year": 2019,
  "venue": "J Biol",
  "sections_read": ["abstract", "results", "methods"],
  "claims": [
    {
      "kind": "mechanism|parameter|condition|method|negative|review|background",
      "claim": "≥15 字：这条证据支持/否定了什么",
      "quote": "≥6 字符，必须能在原文中逐字找到（工具会核验）",
      "location": "Abstract / Results 第 2 段 / Fig. 3 caption"
    }
  ],
  "parameters": [{"symbol": "Km", "value": 12.5, "unit": "uM", "context": "葡萄糖，野生型"}],
  "relevance": {
    "question_link": "≥30 字：这篇文献与主文献摘要问题的关系",
    "modeling_use": "mechanism|parameter|constraint|comparison|background|none"
  },
  "modeling_use": "具体写它进了哪个候选机制/参数/约束",
  "limitations": "只能看摘要/数据条件不同等"
}
```

- **quote 是硬门**：工具把 quote 与参考文献文本（空白/引号/连字符归一化后）比对；找不到就报 `BMA_QUOTE_NOT_FOUND` 并列出失败项。不要改几个字“意思一样”；按 `blind/refs/<id>/text.txt` 或原文复制。
- **没有可用全文**：`depth:"citation_only"`、`access_limited_reason`（≥60 字）、`no_modeling_content:true` + `no_modeling_content_reason`（≥80 字）。它会记为 `limited`，必须在自检里作为证据缺口登记，不能充当已读。
- **确实无关的文献**：才可 `no_modeling_content:true`；工具/停止判据会限制比例（超过 30% 或 2 篇会阻止 stop）。不要把不相关当借口批量糊弄。
- 参数值只有在原文出现时才写 measured/estimated；否则在 spec 里写 assumed 并说明依据，别把参考文献里的“典型值”冒充实测。

### B4 建模

- 先写**≥2 个候选机制**（若证据只支持一个，也要写清为什么排除另一个：缺乏证据/与热力学矛盾/与时间尺度不符），各给可证伪预测（什么实验/观测会让它失败）。
- 按 `bio-modeling-workflow` 写 `bma.modelSpec.v1`：变量/参数/输出有单位；参数带 `evidence`（quote 必须来自参考文献，**不得伪造主文献正文引用**）或显式 `assumed`；速率定律只用白名单。
- spec 写完后可用 `bma_evidence_check(spec_path, run_dir)` 复核 measured/estimated quote；它也会搜索 `blind/refs/<id>/text.txt`。
- 摘要没给的机制/参数，明确标注“文献未给/assumed/fitted”；模型是对摘要问题的**盲预测**，不是对主文献结果的拟合。
- 结构分析、仿真、拟合按普通流程做；自写 Newton/FEM/延拓先过 A2/A3（见 `bio-modeling-workflow` 6.5）。

### B5 嵌套自检（每个大自检内嵌≥5轮干净小自检，大自检≥4轮，工具强制）

完整字段、round JSON 与问题台账规则见 `references/bl-nested.md`。要点：

- 先用 `scope:"small"` 修 error；含 fail 或 open error 的提交只是 attempt，不占轮次，修完再交干净轮次。
- 每个大自检内先完成至少 5 轮干净小自检，再用 `scope:"large"` 修 impossible/模型级问题；可 `fix_kind:"rebuild"` 推倒重建；大自检至少 4 轮。
- `impossible`/`over_budget` 只能在大自检关闭，需 `level:"impossible"`、`rebuild_attempts≥1`、issue 发现后实际 hash 变化的新 `model_specs`，且 BL-6 论证齐全；不得因预算放弃解决。
### B6 冻结 + 停止

```json
bma_blind_check({"run_dir": "<run_dir>", "action": "freeze",
  "models_json": "[{\"name\":\"m1\",\"spec_path\":\"<run>/models/m1/spec.json\",\"role\":\"primary\"}]"})
```

- 冻结会对每个 spec 跑 `bma_model_validate`（含 `metadata.coupled_species`），必须 `valid=true`；hash 记录在协议里。
- 0.16.0 起 freeze 还会卡：BL-1 无 missing/open-high、BL-2 无 missing、BL-3 等价类 ≥ min、BL-4 `identifiability_actions.json` 存在且 open=0。缺一项会直接报错，不会先冻结再补。
- 然后 `action:"stop"`。工具会计算：目标已记录、参考文献 read/limited 全覆盖、小自检 ≥5 干净轮且大自检 ≥4 干净轮、无 open 问题、BL-1..BL-4 门、impossible/over_budget 论证齐全（含 `data_needed`、`rebuild_attempts≥1`）、模型已冻结。任何一项不满足都会 `BMA_STOP_BLOCKED` 并列出原因。
- `verdict:"passed"` 表示没有剩余不可解问题；`verdict:"stopped_with_limits"` 表示有 impossible/over_budget 项，必须写 ≥60 字 `note`。
- stop 写入 `blind/blind_summary.md`，这是报告必须嵌入的小节（含含糊表述、耦合物种、等价类、可辨识性动作与问题台账）。
- `impossible` 必须写 `data_needed`（需要什么数据/实验才能解）；缺了在 round 阶段就报 `BMA_ISSUE_INVALID`。

**什么算 impossible（一般性）**：数据在原理上不可辨识（组合量也定不下来）、文献互相矛盾且无法用现有证据裁决、模型类缺少描述该现象的必要物理（如需要三维场但只能 1D）、参考文献全文确实不可得且无替代证据。**不算**：没时间、没预算、懒得再跑、工具超时（这些要么记为 over_budget 并给 2× 预算，要么继续）。

### B7 可选解封与对照（用户要求或 stop 后）

```json
bma_blind_reveal({"run_dir": "<run_dir>", "action": "reveal",
  "reason": "用户要求/交付需要对照"})
```

- `reveal` 只在 stop 通过且模型冻结后允许；失败会恢复封印。
- 解封后可以 `read` 主文献 `text.txt`、看 `figures/`、重新考虑机制。**这时才允许读全文。**
- 对照必须用 `action:"compare"`，8 个维度全给：

```json
{
  "dimensions": [
    {"key":"question","agent":"…","paper":"…","agreement":"match|partial|diverge|not_comparable","evidence":"…","gap":"…","follow_up":"…"},
    {"key":"model_class","agent":"…","paper":"…","agreement":"…","evidence":"…","gap":"…","follow_up":"…"},
    {"key":"state_variables","agent":"…","paper":"…","agreement":"…","evidence":"…","gap":"…","follow_up":"…"},
    {"key":"mechanisms","agent":"…","paper":"…","agreement":"…","evidence":"…","gap":"…","follow_up":"…"},
    {"key":"parameters","agent":"…","paper":"…","agreement":"…","evidence":"…","gap":"…","follow_up":"…"},
    {"key":"assumptions","agent":"…","paper":"…","agreement":"…","evidence":"…","gap":"…","follow_up":"…"},
    {"key":"behavior","agent":"…","paper":"…","agreement":"…","evidence":"…","gap":"…","follow_up":"…"},
    {"key":"evidence_use","agent":"…","paper":"…","agreement":"…","evidence":"…","gap":"…","follow_up":"…"}
  ],
  "verdict": "close|partial|diverge|not_comparable",
  "summary": "≥100 字：哪些一致、哪些不一致、为什么（数据/摘要信息量/机制选择）",
  "limitations": "摘要未给数值、limited 文献、不可辨识参数等"
}
```

- `partial`/`diverge` 维度必须给 `follow_up`。`paper` 没写就写“文中未给出……”，不能留空。
- 对照结论要诚实：盲建模期间没看到的内容，不能在报告里说成建模时已知；解封后修正的内容要标注“解封后修正”。

### B8 交付

- `bma_report_build` 的 `extra_sections_json` 必须包含：
  1. `blind/blind_summary.md`（协议、覆盖、轮次、问题台账、停止判定）；
  2. 若已解封：`blind/model_comparison.md`。
- 报告的“局限”必须写：只用了摘要 + 参考文献；主文献全文未参与建模；哪些参考文献 limited；哪些 impossible/over_budget；模型对摘要问题的预测能力边界。
- 最终答复用中文：**结论 → 盲建模协议摘要（覆盖/轮次/停止判定）→ 模型与证据 → 自检发现与修补 → （可选）解封对照 → 局限与下一步**。
- 用户没要求解封时，不要擅自解封；如果用户要求“看看原文模型”，先确认是否已 stop/冻结，再 reveal。

## 4. 常见失败模式

见本 skill 目录的 `references/bl-failure-modes.md`；自检时优先查“伪修复 / 假停止 / 题录当全文 / 解封后改写历史”。

## 5. 最小命令序列

见本 skill 目录的 `references/bl-sequence.md`（B0–B8 的调用顺序与中途补文献的方式）。
