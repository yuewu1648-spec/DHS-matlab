---
name: bio-model-report
description: 生物系统建模最终报告的结构、证据表、假设与局限写法，以及向用户交付的规范；在调用 bma_report_build 或撰写最终答复前加载。
whenToUse: 模型与拟合/验证已完成、准备生成报告并向用户交付结论时。
---

# 建模报告规范

## 1. 报告必须回答的 7 个问题

1. **文献说了什么机制？**（引用 section + 逐字 quote）
2. **我们建了什么模型？**（方程、变量定义、单位、结构图）
3. **假设是什么？**（充分混合、恒温、时间尺度分离、忽略空间/随机性…）
4. **参数从哪来？**（measured / estimated / assumed / fitted + quote/CI）
5. **模型能否复现文献现象？**（仿真 vs 报道值，图 + 数值；优先原图/复现图并排；“文献图复现”矩阵覆盖成功与失败 panel）
6. **模型是否被数据约束？**（拟合指标、可辨识性、敏感性、交叉验证、残差）
7. **局限与下一步实验？**（不可辨识参数、数据不足、竞争模型未排除、建议测量）

无法回答的问题必须显式写“证据不足”，不得用泛泛表述掩盖。

## 2. 文献图复现（报告必须有）

- 在 G1 读 `figures/figures.json` 与图注，G2.5 定“必复现 panel”；复现图放 `<run_dir>/figures/reproduction/`。
- 报告增加“文献图复现”章节，逐 panel 表格：

| 图/panel | 文献展示（caption/quote） | 复现条件与模型输出 | 原图 | 复现图 | 判据/指标 | 状态 | 局限 |
|---|---|---|---|---|---|---|---|
| Fig.2A | 时间过程，x=min，y=µM | dose=…, 输出=… | ![](path/orig.png) | ![](path/repro.png) | digitized RMSE=… / 趋势 | quantitative/qualitative/not_reproduced | … |

- 原图与复现图都要嵌入（本地路径；报告会复制并 base64）。没有原图、矢量图未栅格化、或没有 digitized 数据时，明确写“原图不可得/仅定性”，不得声称“定量一致”。
- 未复现的 panel 也要列出并解释：参数缺失、条件不可控、模型缺机制、图不可读等；不能只报成功的图。
- **复现矩阵（强制）**：每个 panel 必须有 `status=quantitative|qualitative|not_reproduced`；`not_reproduced` 必须带 `reason` + `unblock_precondition` 两栏，不能只写“失败”。
- **文献类型**：先判定原始研究/综述/理论文章；综述或理论文章通常没有实验数据，所有拟合只能写“in-silico recovery/discrimination”，不得写 validated/验证；`data_origin` 要标注（synthetic_from_published_parameters / experimental）。
- **参数可得性**：复现前把模型参数与文献正文/图注/SI 做差集；SI 不可得或参数缺失时，先声明该 panel 降级为机制/定性复现，不得用假定值冒充文献数值。
- **公式/插图不可读**：公式只有位图、矢量图无法栅格化（`figure_class=vector`/`vector_or_mask`, `rasterized=false`）时，在局限里写明“原图不可得/需外部渲染器”，并用图注数值/趋势判据，不能声称并排图已比较。
- **经典形式优先**：极限环/振荡必须有相平面图（后段闭合环加粗），不要只放时间序列；剂量响应用剂量-响应曲线；双稳/开关用相图/稳态图；酶动力学用 v-S 或抑制曲线；时空 PDE 用场快照。
- **相图轴范围（硬规则）**：轴由数值轨迹包围盒决定（留 4% 边距；`bma.plot.phaseLimits`、`axis padded` 或 min/max×1.04），不得照搬文献示意图刻度；完整闭合环必须可见。文献轴更窄时，主图用数据轴，另附“与文献同轴”对照并注明该面板会截断轨迹。交付前逐张 `read_image`（或 `present`）自检闭环不贴边/不出框，把 bbox 与闭合间隙写入 `artifacts/phase_bbox.json`。
- 优先展示 2–4 张与机制结论最相关的复现对照图；其余放报告附录。

## 3. 验证强度分级（必写）

- ① 校准/复现：用同一批数据拟合后再展示该数据（fit quality）；只能写“复现/拟合良好”，不能写“验证通过”。
- ② 留出预测：留出时间段/剂量/条件未参与拟合（predictive check）；报告要给留出集指标。
- ③ 独立验证：新实验或独立数据集（external validation）；只有这一级可以写“验证/validated”。
- 同一张图 digitized 后拟合、再“复现”该图只能算①；k 折交叉验证不是外部验证。
- 报告结论必须写明当前属于哪一级；只有①时在局限里写“未做独立验证”。

## 4. 参数证据表（报告中必须有）

| 参数 | 值 | 单位 | 类型 | 来源（section / quote / CI） |
|---|---|---|---|---|
| Vmax | 0.24 | µM/s | measured | Results, "Vmax = 0.24 µM s−1" |
| Km | 12.5 | µM | measured | Results, "Km = 12.5 µM" |
| kdeg | 0.02 | 1/min | assumed | 未报道，取典型蛋白半衰期量级 |

- 参数可给多条 `evidence`，报告会逐条列出类型/引文；无证据的参数显示 assumed，不会被静默省略。
- `measured`/`estimated` 的 quote 必须已通过 `bma_evidence_check`；`fitted` 必须给 CI 与拟合来源。

## 5. 章节与 extra_sections 写法

- `extra_sections_json` 用 `[{"title":"...","markdown":"..."}]`；`markdown/body/content` 都会完整渲染到 HTML/Markdown。
- 大段正文/表格建议写入 `.md` 文件再传路径；也可以传 `.json`（数组或单对象）。工具层不会把路径误当 JSON 解析。
- 报告必须有“文献图复现”矩阵；“4B. 质量门与豁免”由 `bma_gate_waive` 自动渲染，正文要引用这些记录。
- 复现命令写清楚：run 目录、spec 路径、数据路径、工具调用顺序。

## 6. 图片、去重与外部产物

- Markdown 图片 `![alt](path)` 会渲染成 `<img>`；本地图片复制到 `report/figures/`，HTML 内嵌为 base64，Markdown 使用 `figures/...` 相对路径。图片不存在/远程 URL/格式不支持会进入 `warnings`，必须如实说明。
- 若图片/数据在 run_dir 之外（沙箱里 MATLAB 批处理只能写外部目录），先 `bma_artifact_import` 导入 `artifacts/`；报告会扫描 `artifacts/` 并内嵌图片。不要把 run_dir 外的绝对路径留在报告里。
- **去重**：报告不把 `report/figures` 的副本再次收进 §11“图表”，并按源路径/内容 SHA-256 排除 extra section 已用的图；仍要检查 `figures_used`/warnings，避免同一张图出现 2–3 次。
- **宽度**：大图/并排图自动受 `max-width:100%;height:auto` 约束；Markdown 表格用 fixed layout，原图/复现图不会撑破页面。
- 同一张图若需在不同章节重复，是内容选择而不是报告 bug；多数情况下只在“文献图复现”矩阵展示一次。

## 7. 质量门豁免与 warnings

- `bma_gate_waive` 会渲染到“4B. 质量门与豁免”一节，并写入 model card 的 `gates`；局限里也会列出。报告正文必须引用这些记录，不能把豁免写成“已完成”。
- 报告构建返回的 `warnings` 要逐条处理：缺图、空章节、图片未内嵌、JSON 解析失败都不是“无所谓的噪声”。
- 质量门豁免必须写 `reason`/`substitute`/`evidence`；不能用来掩盖“根本没跑”。

## 8. 写作要求

- 中文主文；方程用 LaTeX 或纯文本 `dS/dt = -Vmax*S/(Km+S)` 均可，但符号必须与 spec 一致。
- 每个结论后面跟证据（图号、数值、section、quote）；避免“显著”“明显”等无量化表述。
- 数值统一保留有效数字（参数 2–3 位有效数字，CI 给区间）。
- 局限部分要具体：哪个参数不可辨识、哪组实验条件未覆盖、哪个竞争机制未被排除。
- 结论不超出证据；assumed 参数的影响在局限中说明；没有外部验证时明确写“未做独立验证”。

## 9. 盲建模报告（若有 blind 协议）

- 盲建模 run 的 `extra_sections_json` **必须**包含 `blind/blind_summary.md`；若已解封对照，再包含 `blind/model_comparison.md`。
- “局限”必须具体写：建模只用了主文献摘要 + 参考文献；主文献全文/图/表未参与建模；哪些参考文献 `limited`（题录/无全文）；哪些问题以 `impossible`/`over_budget` 关闭；模型对摘要问题的预测边界。
- 不得声称复现了主文献的图或结果；解封后才看到的机制/数值，若修正了模型，必须标注“解封后修正”，不能写成盲建模时已知。
- 解封对照至少覆盖 8 维：question / model_class / state_variables / mechanisms / parameters / assumptions / behavior / evidence_use；`partial`/`diverge` 维度给 follow_up。
- 报告仍需普通参数证据表；盲建模中来自参考文献的 quote 要写清来源（文献 id + location），`assumed`/`fitted` 不得伪装成 measured。

## 10. 调用方式

```
bma_report_build({
  spec_path: "<run>/models/<name>/spec.json",
  fit_result_path: "<run>/fits/<fit>/fit.json",   // 可选
  analysis_path: "<run>/models/<name>/analysis.json", // 可选
  title: "竞争性抑制的米氏动力学：从文献到可验证模型",
  references_json: "[{\"citation\":\"Lineweaver H, Burk D. 1934. JACS 56:658\",\"doi\":\"10.1021/ja01318a036\"}]",
  extra_sections_json: "[{\"title\":\"实验设计建议\",\"markdown\":\"...\"}]"
})
```

## 11. 交付

1. `present` 报告 HTML 与 2–4 张关键图（仿真、拟合、参数 CI/可辨识性）。
2. 最终答复结构：**结论（3–5 句）→ 模型 → 证据与参数 → 验证结果 → 局限 → 下一步**。
3. 明确指出生成物路径（报告、spec、代码、数据），让用户可复现或修改。

## 12. 反模式（出现即停）

- 把同一批数据的拟合优度称为“定量一致/验证”。
- 把 assumed/fitted 参数写成 measured；把 in-silico recovery 写成实验验证。
- 通过放宽容差、删 panel、换判据让复现矩阵“通过”。
- 只报成功 panel，隐藏 `not_reproduced`。
- 用“模型合理”“趋势一致”代替可判定判据。
- 未实际运行的步骤声称完成；工具报错不处理也不写进局限。
