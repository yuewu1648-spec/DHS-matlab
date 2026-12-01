# BLIND-LIT 强制清单（BL-1…BL-6）

本文件是 `blind-literature-modeling` 的按需参考：在做 BL-1…BL-6、或在 `bma_blind_check` 报出对应门错误时加载。`freeze`/`stop` 会强制检查这些门。

## BL-1 摘要含糊表述（goal 里登记）

`bma_blind_start` 用**可配置词表**扫描摘要（默认：`as a function of`/`depends on`、`delay/lag`、`threshold/cooperative/sigmoid/Hill`、`saturation/Michaelis/plateau`、`compartment/two-pool/exchange`、`feedback/adaptation`、`hysteresis`、`biphasic`）。词表可在 `bma_blind_start` 的 `vocabulary_json` 里加/删：

```json
{"ambiguity_terms":[{"id":"ultraslow","label":"超慢过程","phrases":["ultraslow","very slow"],"impact":"high","strict":true}],
 "coupled_species":[{"id":"NADH","label":"NADH/NAD+ 池","phrases":["NADH","NAD+"],"unit":"mM","impact":"high","strict":true}],
 "disable":["Cr"]}
```

每个 **strict**（默认高影响）触发词都要在 `bma_blind_check action:"goal"` 的 `ambiguities` 里登记；medium/low 默认 advisory，可显示但不阻塞：

```json
{"source_term":"delay","abstract_quote":"time delay in transport",
 "candidates":[
   {"id":"C1","interpretation":"一阶滞后（有限时间常数）","discriminating_experiment":"阶跃响应初始斜率有限"},
   {"id":"C2","interpretation":"纯死时间（输出延迟后突变）","discriminating_experiment":"阶跃后输出严格为零直到延迟结束"}],
 "chosen":"C1","choice_reason":"一阶滞后物理可实现且可与死时间区分",
 "impact":"high","status":"resolved"}
```

- `abstract_quote` 必须逐字出现在摘要；候选 ≥2，每个 interpretation/discriminating_experiment ≥10 字；`resolved` 必须给 `chosen` 与 ≥20 字理由。
- `missing_strict` 非空或高影响项 `open`：freeze/stop 都会 `BMA_AMBIGUITY_MISSING/OPEN`；`missing_advisory` 只显示。**不要**把“摘要没写清楚”当借口跳过；登记一个“字面解释 vs 替代解释”也算合格。

## BL-2 代数耦合物种（action:"coupled_species"）

默认词表覆盖核心磷酸池 `AMP/PCr/Pi/ΔG_ATP/ΦΔG`（strict）与 `Cr/NADH/NADPH/GSH/Ca/Mg`（advisory）；可在 `vocabulary_json.coupled_species` 增删/改 strict。摘要/问题命中 strict 项时必须登记：

```json
[{"id":"AMP","definition":"KAK*ADP^2/(ATPtot-ADP)","unit":"mM",
  "basis":"fast_equilibrium","identifiability_scope":"combination_only",
  "appears_in":["glycolysis"],"notes":"AK 快速平衡；只能报告组合量"}]
```

- 定义/单位/basis/`combination_only` 缺一不可；freeze/stop 前 `missing_strict` 必须为空；`missing_advisory` 只显示。
- spec 里如把 AMP 写成 `variables[].kind:"algebraic"`，还要在 `metadata.coupled_species` 里登记同一个 id。普通 `bma_model_validate` 只给 `BMA_SPEC_WARN_COUPLED_UNREGISTERED`；blind freeze 的 strict 模式才报 `BMA_COUPLED_MISSING`（error）。
- 通量型 algebraic（如 Jox，单位 mM/s）不是池物种，不会被误判；不要把“由守恒池决定”的物种当独立状态变量。

## BL-3 等价类 + 简约性（action:"equivalence"）

每个速率模块在 freeze 前提交 ≥2 个**观测等价**写法：

```json
[{"module":"glycolysis",
  "variants":[{"id":"E1","expression":"VmaxGly*ADP^3/(KgADP^3+ADP^3)","parameters":5},
              {"id":"E2","expression":"VmaxGly/(1+ks2/(ADP*AMP))","parameters":1}],
  "equivalence":{"max_rel_error":7.5e-16,"n_states":15,"range":"ADP 0.01-1 mM; ATP 3-8 mM"},
  "selected":"E2","delta_aicc":8.0,
  "choice_reason":"同优度下 ΔAICc≥8，按简约性选参数最少的乘积式"}]
```

- `max_rel_error ≤1e-8`；`delta_aicc ≥8` 时必须选参数最少的写法。
- 至少 `min_equivalence_modules`（默认 1）个模块；缺了 freeze 报 `BMA_EQUIVALENCE_MISSING`。
- 示例（糖酵解，非协议要求）：`1/(1+ks2/([ADP][AMP]))` 与 `Hill(n=3, Km=(ks2·ATP/K_AK)^(1/3))` 在标准 AK 下数值等价；Hill+AMP 调制用了 5 个参数，乘积式只用 1 个 → 同优度下选乘积式。换成别的通路时按同样格式写自己的等价类，**不要把糖酵解模块当成必须出现的结构**。

## BL-4 可辨识性 → 动作（action:"identifiability"）

`bma_model_identifiability` 现在自动写 `<run>/artifacts/identifiability_actions.json`。运行后：

```json
bma_blind_check({"action":"identifiability"})          // 看 open/total
bma_blind_check({"action":"identifiability",
  "actions_json":"[{\"id\":\"IA1\",\"status\":\"reported_combination\",\"resolution\":\"报告 VmaxGly/ks2 组合量，不再给个体 CI\"}]"})
```

- 状态：`open|folded|reported_combination|accepted_limitation|not_applicable`。
- `open>0` 时 freeze/stop 报 `BMA_IDENTIFIABILITY_OPEN`；文件缺失报 `BMA_IDENTIFIABILITY_MISSING`。
- 如果 `r(VmaxGly,KgADP)≈-0.999` 这类共线出现，必须真的折叠/报告组合量，不能只在报告里提一句。

## BL-5 抽取鲁棒化（自动，无需手工修）

- 摘要：`abstract_path` → 本地 section/heading/inline → DOI 元数据（Europe PMC → Crossref）。`bma_blind_start` 会记录 `abstract_source=doi_europepmc|doi_crossref` 与 DOI；仍失败时用 `abstract_path` 提供只含摘要的文本。
- PDF：Text Analytics 抛错或文本 <50 字符时自动 PyMuPDF 回退（`info.reader=pymupdf_text`）；纯图像扫描件仍可能为空，此时按 `limited`/`abstract_path` 处理，**不伪造**。
- 参考文献文本抽取同样走该回退；损坏 PDF（如 R2）恢复后 note 的 quote 仍会逐字核验。

## BL-6 “不可知”模板（impossible 必填）

新协议（rules_version 0.16.0）的 `impossible` issue 必须同时有：

- `reason ≥80`：一般不可解的理由；
- `why_general ≥60`：为什么不是预算不够；
- `data_needed ≥20`：需要什么数据/实验才能解；
- `evidence ≥20`：已试过什么、为什么失败。

缺 `data_needed` 在 round 阶段直接 `BMA_ISSUE_INVALID`，不能等到报告里补。

## freeze 前的完整门（工具强制）

`action:"freeze"` 会依次检查：BL-1 无 missing/open-high → BL-2 无 missing → BL-3 等价类 ≥ min → BL-4 actions 文件存在且 open=0 → 每个 spec `bma_model_validate`（含 `metadata.coupled_species`）→ 记录冻结版本。任何一项失败都会列出原因；`bma_blind_check action:"status"` 的 `stop_reasons` 会显示同一组门。
