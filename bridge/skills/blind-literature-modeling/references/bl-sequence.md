# BLIND-LIT 最小命令序列（伪代码）

本文件是 `blind-literature-modeling` 的按需参考：开始一个盲建模 run 或不确定下一步调用顺序时加载。

```text
todo_write(B0..B8)
bma_blind_start(primary_path, references_dir, min_small_rounds=5, min_large_rounds=4)
read(blind/primary_abstract.md)
bma_blind_check(action="goal", goal_json={question, success_criteria, ambiguities:[...]})
bma_blind_check(action="coupled_species", coupled_species_json=[...])
for each R in status.references:
    bma_literature_ingest(ref.path) / read(blind/refs/R/text.txt)
    bma_blind_note(R.id, note_json={claims:[{quote,...}], relevance:{...}})
write spec.json（algebraic 池物种带 metadata.coupled_species）
bma_model_validate(spec_path) -> valid
bma_model_analyze/simulate/fit/...  # 按需
bma_model_identifiability(spec_path, data_csv?, run_dir)  # 生成 identifiability_actions.json
bma_blind_check(action="identifiability", actions_json=[{id,status,resolution}])
bma_blind_check(action="equivalence", equivalence_json=[...])
for j in 1..4:                      # 每个大自检内嵌至少 5 轮小自检
    for i in 1..5:                  # 小自检修 error；失败/有 open error 的提交不计轮次
        bma_blind_check(action="round", round_json={scope:"small", summary, checks, issues, model_specs})
        if fail/open error: 修复 -> 重新 validate/analyze -> 再交干净轮次
    bma_blind_check(action="round", round_json={scope:"large", summary, checks, issues, model_specs})
bma_blind_check(action="freeze", models_json=[{name,spec_path,role:"primary"}])
bma_blind_check(action="stop", verdict="passed|stopped_with_limits", note=...)
# 可选（用户要求）：
bma_blind_reveal(action="reveal")
read(主文献 text.txt / figures)
bma_blind_reveal(action="compare", comparison_json={8 dims, verdict, summary})
bma_report_build(..., extra_sections_json=["blind/blind_summary.md","blind/model_comparison.md"])
```

中途补参考文献时，在 `bma_blind_start` 之后用 `bma_blind_check(action:"references", references_dir=.../references_json=.../from_primary=true)`，不要新建 run。
