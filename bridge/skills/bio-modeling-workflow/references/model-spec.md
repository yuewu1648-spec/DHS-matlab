# bma.modelSpec.v1 写法（5 种 kind）

本文件是 `bio-modeling-workflow` 的按需参考：**写/改 spec 前先读**；`bma_model_validate` 报错时查 §7。所有字段以本机 `bma.spec.validate` 的实际校验为准，示例只覆盖最小正确形态。

## 1. 写作顺序

1. **选 kind 与状态变量**：ODE/DDE/BVP/DAE/PDE；只把文献测量或机制必需的量放进 `variables`，其余用 `kind:"algebraic"` 或 outputs 表达。
2. **写反应与速率**：先写 `stoichiometry`（产物正、反应物负），再选 `rate.kind`；不确定的速率先用 `expression` 显式写出。
3. **参数与证据**：每个参数先定单位，再填文献值或 `assumed`；要估计的设 `estimate:true` 并给 `bounds`。
4. **输出量**：`outputs[].expression` 用变量/参数/隔室 id 与白名单函数，单位必须与数据列一致。
5. **假设与元数据**：`assumptions` 写清楚混合/恒温/时间尺度/空间近似；耦合池写 `metadata.coupled_species`。
6. **校验**：`bma_model_validate` 到 `valid=true`；warnings 逐条处理。

## 2. 顶层字段与最小 ODE

| 字段 | 必填 | 说明 |
|---|---|---|
| `schema_version` | 是 | 固定 `"bma.modelSpec.v1"` |
| `name` | 是 | `[A-Za-z][A-Za-z0-9_]*`，用作目录/函数名前缀 |
| `title` / `description` | 否 | 报告标题/说明 |
| `kind` | 是 | `ode` / `pde` / `dde` / `bvp` / `dae` |
| `time` | 通常是 | `{unit,start,end,n}`；`n>=2`。BVP 有 `domain` 时可省略；DAE 需要 |
| `compartments` | 否 | `[{id,volume,unit}]`；缺省单室 `cell`（1 L） |
| `variables` | 是 | 状态变量/代数变量 |
| `parameters` | 是 | 参数（可为空数组） |
| `reactions` | 通常是 | DAE 可省略（用 `dae.residuals`）；其它 kind 必需 |
| `outputs` | 否 | 缺省等于 variables；拟合/报告强烈建议显式写 |
| `assumptions` | 否 | 字符串数组；无假设会告警 |
| `evidence` | 否 | 顶层证据列表（模型级主张）；参数证据优先放参数上 |
| `datasets` | 否 | 内联数据（校验/留档；`bma_model_fit` 仍用 `data_csv`） |
| `metadata` | 否 | 自由字段；`metadata.coupled_species` 见 §5 |
| `delays` / `dde_mode` / `history` | DDE | 见 §3.2 |
| `domain` / `bc` | BVP | 见 §3.3 |
| `dae` | DAE | 见 §3.4 |
| `pde` | PDE | 见 §3.5 |

最小 ODE（酶动力学 + 证据）：

```json
{
  "schema_version": "bma.modelSpec.v1",
  "name": "enzyme_mm_inhibited",
  "title": "竞争性抑制的米氏动力学",
  "kind": "ode",
  "time": {"unit": "s", "start": 0, "end": 600, "n": 1201},
  "variables": [
    {"id": "S", "name": "底物", "unit": "uM", "initial": {"value": 50}},
    {"id": "P", "name": "产物", "unit": "uM", "initial": {"value": 0}}
  ],
  "parameters": [
    {"id": "vmax", "name": "最大速率", "unit": "uM/s", "value": {"value": 0.24},
     "estimate": true, "bounds": [0.001, 10],
     "evidence": [{"type": "measured", "quote": "Vmax = 0.24 µM s−1", "section_id": "sec_results"}]},
    {"id": "km", "name": "米氏常数", "unit": "uM", "value": {"value": 12.5},
     "estimate": true, "bounds": [0.01, 1000],
     "evidence": [{"type": "measured", "quote": "Km = 12.5 µM", "section_id": "sec_results"}]}
  ],
  "reactions": [
    {"id": "catalysis", "name": "催化", "stoichiometry": {"S": -1, "P": 1},
     "rate": {"kind": "michaelis_menten",
              "parameters": {"vmax": "vmax", "km": "km"},
              "species": {"substrate": "S"}}}
  ],
  "outputs": [{"id": "P_obs", "name": "产物浓度", "unit": "uM", "expression": "P"}],
  "assumptions": ["充分混合", "准稳态假设（ES 不显式建模）"]
}
```

## 3. 五种 kind

ODE 见 §2。DDE/BVP/DAE/PDE 的字段、示例与限制见同目录的 `model-spec-kinds.md`：

| kind | 必备 | 关键限制 |
|---|---|---|
| dde | `delays` + `dde_mode` | 只支持 expression 速率；delay 单位 = `time.unit`；中性型用 `delay_deriv` |
| bvp | `domain` + `bc` | `bc` 条数 = 变量数；只支持 expression 速率；`time` 可省 |
| dae | `dae.residuals` | 残差条数 = 变量数；导数写 `<id>dot`；`reactions` 可省 |
| pde | `pde` 子树 | 1D MOL 与原生 2D/3D 二选一；原生不能直接 fit |

## 4. 速率定律

| kind | 字段 | 公式/单位要点 |
|---|---|---|
| `mass_action` | `parameters:{k}`, `species:{S:1,E:1}` | `k*S^1*E^1`；k 单位 = 1/(浓度^(级数-1)·时间) |
| `michaelis_menten` | `parameters:{vmax,km}`, `species:{substrate}`, 可选 `inhibitor:{species,ki,type}` | `vmax*S/(km+S)`；`type` 可为 `competitive` / `noncompetitive` / `uncompetitive` |
| `hill` | `mode:"activation"\|"repression"`, `parameters:{vmax,k,n}`, `species:{regulator}` | 激活 `Vmax*R^n/(k^n+R^n)`；抑制 `Vmax*k^n/(k^n+R^n)`；n 无量纲 |
| `constant` | `parameters:{k}` | 零级通量；k 单位 = 浓度/时间 |
| `expression` | `expression:"..."` | 只允许 `+ - * / ^ exp log sqrt min max`、已定义 id、括号、数字 |
| `matlab` | `function`, `file?`, `arguments`, `unit` | 声明单位（必填）；函数必须在路径上；生成 `my_rate(y(1),p(2))`；PDE(MOL) 不支持 |

- `matlab` 速率：`arguments` 按函数形参顺序写物种 id / 参数 id / 有限数值；`file` 相对规格目录或工作目录；不要写 `.m`/路径到 `function`。
- `stoichiometry` 用负号表示消耗；同一反应不要重复计通量。
- 反应级数 0 会告警；变量 id 与参数 id 不能重名。

## 5. 代数变量、signed、隔室、耦合池

```json
{"id": "Km", "kind": "algebraic", "unit": "uM", "expression": "(kr+kcat)/kf"}
```

- 代数变量只用于 `expression` 速率与 outputs，**不能**写进 stoichiometry 或 `mass_action` 的 `species`；`initial` 会被忽略并告警。
- 可正可负的量（ΔG、化学势、净通量）在变量上写 `"signed": true`，否则负值会触发负浓度告警。
- 隔室：顶层 `compartments:[{id,volume,unit}]`；变量用 `"compartment":"cell"` 引用；缺省单室 `cell`（1 L）。
- 热力学/功率/压强用 `kJ/mol`、`W/kg`、`mmHg`；质量摩尔浓度用 `mmol/kg`（≠ mM），并在 `assumptions` 说明 kg≈L 的近似。
- 由守恒池/快速平衡决定的物种（AMP、NADH、ΔG_ATP 等）不要当独立状态变量；用代数变量 + `metadata.coupled_species` 登记：

```json
{"metadata": {
  "coupled_species": [
    {"id": "AMP", "definition": "KAK*ADP^2/(ATPtot-ADP)", "unit": "mM",
     "basis": "fast_equilibrium", "identifiability_scope": "combination_only",
     "appears_in": ["glycolysis"], "notes": "AK 快速平衡；只能报告组合量"}
  ]
}}
```

盲建模的 strict 池物种未登记会 `BMA_COUPLED_MISSING`；普通 `bma_model_validate` 只给 `BMA_SPEC_WARN_COUPLED_UNREGISTERED`。细节见 `blind-literature-modeling` skill 的 `references/bl-gates.md`。

## 6. 证据、数据集、metadata

- 证据类型：`measured`（文献实测）/ `estimated`（文献估计）/ `assumed`（无文献值，写依据）/ `fitted`（本工作拟合，值只是起点，CI 在报告）。
- `quote` 必须逐字；`section_id`/`sentence_id`/`source`/`note` 可选但强烈建议。`bma_model_validate` 只查 quote 非空，**不查真伪**；写完 spec 用 `bma_evidence_check(spec_path, run_dir)` 复核，`missing>0` 时回 `text.txt` 逐字复制或改为 `assumed`/`fitted`。
- 估计参数没有 evidence 会告警 `BMA_SPEC_WARN_NO_EVIDENCE`；固定参数给 `bounds` 会告警 `BMA_SPEC_WARN_BOUNDS_UNUSED`（bounds 仍用于敏感性，可保留）。
- `datasets` 可选：`[{id,time_unit,time:[...],columns:{P_obs:[...]},source}]`；只校验/留档，`bma_model_fit` 仍用 `data_csv`。
- `metadata` 可放 `source_docs`、`agent_notes`、`coupled_species`；原生 PDE 的 `metadata.pde` 由工具写，不要手改。

## 7. 常见错误与修复

| 错误码 | 常见原因 | 修法 |
|---|---|---|
| `BMA_SPEC_MISSING_FIELD` | 缺 `schema_version/name/kind/time/variables/parameters/reactions` 或单位/初值 | 按 `errors[].path` 与 hint 补；BVP 有 `domain` 可省 `time`，DAE 可省 `reactions` |
| `BMA_SPEC_INVALID_ID` | id 不是 `[A-Za-z][A-Za-z0-9_]*` | 改 id；变量/参数/隔室 id 全局唯一 |
| `BMA_SPEC_DUPLICATE_ID` | 重复 id | 重命名 |
| `BMA_SPEC_UNKNOWN_ID` | stoichiometry/rate/output 引用未定义 id | 先定义 variables/parameters/compartments |
| `BMA_UNIT_UNKNOWN` | 单位不在词表 | 用 `uM`/`nM`/`mM`、`s`/`min`/`h`、`1/s`、`1/(uM*s)`、`uM/s`、`um^2/s` 等 |
| `BMA_UNIT_MISMATCH`（警告） | 速率/参数/边界量纲不一致 | 按反应级数/公式推 k、vmax、km、De 的单位 |
| `BMA_RATE_INVALID` | rate 字段缺失/kind 不支持/expression 用了禁用函数 | 按 §4 补字段；expression 只用白名单函数 |
| `BMA_STOICH_INVALID` | 缺 stoichiometry、系数为 0/非数值 | 产物正、反应物负，系数非零 |
| `BMA_BOUNDS_INVALID` | bounds 不是 `[lb,ub]`、lb>=ub、初值不在范围内 | 修 bounds 或初值，拟合起点必须可行 |
| `BMA_EVIDENCE_INVALID` | type 不合法、quote 为空 | type 取四类之一；quote 逐字 |
| `BMA_OUTPUT_INVALID` | output expression 为空/用了未定义 id/禁用函数 | 只用 variables/parameters/compartments 与白名单函数 |
| `BMA_PDE_INVALID` | pde 子树缺失/geometry/mesh/bc 不合法 | 1D 用 slab/cylinder/sphere + 两条 bc；2D 用 rectangle/circle/polygon；3D 用 box/stl |
| `BMA_PDE_TOOLBOX_UNAVAILABLE` | PDE Toolbox 未授权 | 改 1D MOL 或让用户处理授权 |
| `BMA_DDE_INVALID` | 缺 delays、mode 不合法、用了非 expression 速率、delay 单位与 time.unit 不同 | 按 §3.2；中性型用 `delay_deriv` |
| `BMA_BVP_INVALID` | domain/bc 数量或 side 不合法、用了非 expression 速率 | bc 条数 = 变量数；side 只 left/right |
| `BMA_DAE_INVALID` | residuals 数量 ≠ 变量数、`xdot` 写错、初值不满足约束 | 每条残差 = 0；导数用 `<id>dot` |
| `BMA_SPEC_WARN_NO_ASSUMPTIONS` / `NO_OUTPUTS` / `NO_BOUNDS` / `NO_INITIAL` | 质量信号 | 补 assumptions/outputs/bounds/initial，或在报告中说明 |

## 8. 提交前自检

- [ ] `schema_version`、`name`、`kind` 正确；id 合法且全局唯一。
- [ ] 每个变量有 `unit` 与 `initial`；每个参数有 `unit`、数值、证据或 `assumed` 依据。
- [ ]  stoichiometry 正负号正确；每个 rate 的参数/物种 id 已定义；k/vmax/km/De 单位可由公式推出。
- [ ] `outputs[].unit` 与数据列单位一致；`time.unit` 与数据时间列一致（`bma_model_fit` 传 `time_unit` 才换算，不给按同一单位）。
- [ ] `evidence.quote` 已通过 `bma_evidence_check`（`missing=0`）；`assumed` 没有被写成 `measured`。
- [ ] DDE：`delays` 单位 = `time.unit`；只用 expression 速率；中性型用 `delay_deriv`；`time.start` > 最大延迟。
- [ ] BVP：`bc` 条数 = 变量数；`side` 只 left/right；只用 expression 速率。
- [ ] DAE：`dae.residuals` 条数 = 变量数；导数写 `<id>dot`；初值与约束自洽。
- [ ] PDE：1D 与原生 2D/3D 路径没有混用；原生 PDE 没有直接喂 fit/identifiability。
- [ ] 代数变量没有进 stoichiometry；池物种已写 `metadata.coupled_species`。
- [ ] `bma_model_validate` 返回 `valid=true`，且 warnings 已逐条处理。
