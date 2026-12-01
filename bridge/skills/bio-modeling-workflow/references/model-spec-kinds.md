# DDE / BVP / DAE / PDE 规格写法

本文件是 `model-spec.md` 的姊妹参考：ODE 见 `model-spec.md` §2；下面是另外四种 kind 的字段、最小示例与限制。

## DDE
- 顶层 `delays:[{id,lag,unit}]`（常量延迟）或 `{id,expression,unit}`（状态/时间依赖）。
- `dde_mode`: `constant` / `state_dependent` / `neutral`；也可用 `"neutral": true`。
- **只支持 `expression` 速率**；延迟项写 `delay(S,tau)`；中性型必须写 `delay_deriv(S,tau)`，不能写 `delay`。
- `delays[].unit` 必须与 `time.unit` 相同（v1 不换算）。
- `history.value` 可选，长度 = 变量数；缺省用 variables 的 `initial`。
- 中性型要求 `time.start` 大于最大延迟；输出只能用当前时刻表达式（不支持延迟输出）。

```json
{
  "schema_version": "bma.modelSpec.v1",
  "name": "delayed_decay",
  "kind": "dde",
  "time": {"unit": "h", "start": 0, "end": 48, "n": 481},
  "delays": [{"id": "tau", "lag": 2, "unit": "h"}],
  "variables": [{"id": "X", "unit": "uM", "initial": {"value": 1}}],
  "parameters": [
    {"id": "k", "unit": "uM/h", "value": {"value": 0.1}},
    {"id": "d", "unit": "1/h", "value": {"value": 0.2}},
    {"id": "g", "unit": "1/h", "value": {"value": 0.3}}
  ],
  "reactions": [
    {"id": "in", "stoichiometry": {"X": 1}, "rate": {"kind": "expression", "expression": "k"}},
    {"id": "out", "stoichiometry": {"X": -1}, "rate": {"kind": "expression", "expression": "d*X"}},
    {"id": "delayed", "stoichiometry": {"X": -1}, "rate": {"kind": "expression", "expression": "g*delay(X,tau)"}}
  ],
  "outputs": [{"id": "X_obs", "unit": "uM", "expression": "X"}],
  "history": {"value": [1]}
}
```

## BVP
- `domain:{x0,x1,n}`；`bc:[{side:"left"|"right",expression:"..."}]`，条数必须等于变量数。
- `time` 可省略（用 `domain`）；变量 `initial` 作为 bvp4c 初始猜测。
- **只支持 `expression` 速率**；自变量 `x` 可用于速率/输出表达式，边值表达式只用本侧物种与参数。

```json
{
  "schema_version": "bma.modelSpec.v1",
  "name": "bvp_wave",
  "kind": "bvp",
  "domain": {"x0": 0, "x1": 1, "n": 101},
  "variables": [
    {"id": "u", "unit": "1", "initial": {"value": 0}},
    {"id": "v", "unit": "1", "initial": {"value": 0}}
  ],
  "parameters": [{"id": "k", "unit": "1", "value": {"value": 1}}],
  "reactions": [
    {"id": "du", "stoichiometry": {"u": 1}, "rate": {"kind": "expression", "expression": "v"}},
    {"id": "dv", "stoichiometry": {"v": 1}, "rate": {"kind": "expression", "expression": "-k*u"}}
  ],
  "bc": [
    {"side": "left", "expression": "u"},
    {"side": "right", "expression": "v-1"}
  ],
  "outputs": [{"id": "u_obs", "unit": "1", "expression": "u"}]
}
```

## DAE
- 顶层 `dae.residuals:[...]`，每条是一个 `F(t,y,y')=0` 表达式；**条数必须等于变量数**。
- 导数写 `<id>dot`（如 `xdot`），状态写 `<id>`，参数写 id，时间写 `t`。
- `dae.initial_derivative` 可选（decic 初猜）。
- `reactions` 可省略；`time` 必需；v1 是 index-1 实用范围的全隐式 DAE。

```json
{
  "schema_version": "bma.modelSpec.v1",
  "name": "dae_decay",
  "kind": "dae",
  "time": {"unit": "s", "start": 0, "end": 10, "n": 101},
  "variables": [
    {"id": "x", "unit": "uM", "initial": {"value": 1}},
    {"id": "y", "unit": "uM^2", "initial": {"value": 1}}
  ],
  "parameters": [{"id": "k", "unit": "1/s", "value": {"value": 0.1}}],
  "dae": {"residuals": ["xdot + k*x", "y - x^2"]},
  "outputs": [{"id": "x_obs", "unit": "uM", "expression": "x"}]
}
```

## PDE
**先判断路径**：1D slab/cylinder/sphere、需要 fit/identifiability/analyze → 1D MOL（`bma_model_simulate`）；真正 2D/3D/非规则几何、需要场分布且 PDE Toolbox 已授权 → 原生 `bma_pde_simulate`（`pde.dim>=2` 或 `pde.solver:"toolbox"`）。两者不要混用。

#### 1D MOL

- `pde.domain.geometry`: `slab` / `cylinder` / `sphere`；`extent:{value,unit}`；`grid:{type:"uniform",n}`。
- `pde.diffusion:[{species,coeff}]`，`coeff` 必须是参数 id，单位 `length^2/time`。
- `pde.bc` 恰好两条：`{face:"x0"|"x1", type:"dirichlet"|"neumann", value|flux}`；v1 的 neumann 只支持 `flux:0`。
- 反应按节点复制；`zones` 可给 `pde.domain.zones[].params` 做空间参数（如 `rho_i`）。
- 输出可用 `C[i]`、`max(C)`、`min(C)`、`mean(C)`、`mean_over_domain(C)`、`integral(C)`。

```json
{
  "schema_version": "bma.modelSpec.v1",
  "name": "pde1d_decay",
  "kind": "pde",
  "time": {"unit": "s", "start": 0, "end": 600, "n": 601},
  "variables": [{"id": "C", "unit": "uM", "initial": {"value": 0}}],
  "parameters": [
    {"id": "De", "unit": "um^2/s", "value": {"value": 10}},
    {"id": "k", "unit": "1/s", "value": {"value": 0.1}},
    {"id": "Co", "unit": "uM", "value": {"value": 1}}
  ],
  "reactions": [
    {"id": "decay", "stoichiometry": {"C": -1},
     "rate": {"kind": "mass_action", "parameters": {"k": "k"}, "species": {"C": 1}}}
  ],
  "pde": {
    "dim": 1,
    "domain": {"geometry": "slab", "extent": {"value": 100, "unit": "um"}, "grid": {"type": "uniform", "n": 41}},
    "diffusion": [{"species": "C", "coeff": "De"}],
    "bc": [
      {"face": "x0", "type": "dirichlet", "value": "Co"},
      {"face": "x1", "type": "neumann", "flux": 0}
    ]
  },
  "outputs": [{"id": "C_mean", "unit": "uM", "expression": "mean(C)"}]
}
```

#### 原生 2D/3D（PDE Toolbox）

- `pde.dim`: `2` 或 `3`；`pde.solver:"toolbox"`；`pde.domain.geometry`: `rectangle`/`circle`/`polygon`/`box`/`stl`。
- `rectangle` 用 `size:[w,h]`；`circle` 用 `radius`；`polygon` 用 `points`（N×2）；`box` 用 `size:[Lx,Ly,Lz]`；`stl` 用 `file`。
- `pde.domain.mesh:{hmax,hgrad}` 可选；`pde.diffusion:[{species,coeff}]`，coeff 为参数 id；`pde.bc:[{edge|face,type,value|flux}]`（2D 用 `edge`，3D 用 `face`）。
- `pde.probes:[{id,species,x,y,z?}]` 给观测点；预算用 `options_json:{max_dof,max_seconds}`。
- 原生 PDE 不能直接喂 `bma_model_fit`/`identifiability`；需要估计时降维成 1D MOL。

```json
{
  "schema_version": "bma.modelSpec.v1",
  "name": "pde2d_decay",
  "kind": "pde",
  "time": {"unit": "s", "start": 0, "end": 10, "n": 101},
  "variables": [{"id": "C", "unit": "uM", "initial": {"value": 0}}],
  "parameters": [
    {"id": "De", "unit": "um^2/s", "value": {"value": 10}},
    {"id": "k", "unit": "1/s", "value": {"value": 0.1}},
    {"id": "Co", "unit": "uM", "value": {"value": 1}}
  ],
  "reactions": [
    {"id": "decay", "stoichiometry": {"C": -1},
     "rate": {"kind": "mass_action", "parameters": {"k": "k"}, "species": {"C": 1}}}
  ],
  "pde": {
    "dim": 2,
    "solver": "toolbox",
    "domain": {"geometry": "rectangle", "size": [100, 100], "mesh": {"hmax": 10}},
    "diffusion": [{"species": "C", "coeff": "De"}],
    "bc": [{"edge": "all", "type": "dirichlet", "value": "Co"}],
    "probes": [{"id": "C_center", "species": "C", "x": 50, "y": 50}]
  }
}
```
