% test_compute_plan.m — 1.6.0 field-backend planner + explicit stencil engine
%
% 覆盖：bma.compute.cfl 解析解、bma.compute.plan 的每条选择规则、
% bma.compute.gpuProbe 结构、bma.pde.stencil 的 CPU/GPU 一致性与守恒行为。
% 不依赖 PDE Toolbox 求解（planner 是纯函数）。

%% ---------- 1) cfl 解析解 ----------------------------------------------
[dt, info] = bma.compute.cfl(1.0, 0.1, 2);
assert(abs(info.dt_limit - 0.01 / 4) < 1e-15, 'cfl 极限值错误');
assert(abs(dt - 0.9 * info.dt_limit) < 1e-15, 'cfl safety 未生效');
[dt0, ~] = bma.compute.cfl(0, 0.1, 2);
assert(isinf(dt0), '零扩散应返回 Inf 步长');
fprintf('[PASS] cfl: limit=%.6g dt=%.6g\n', info.dt_limit, dt);

%% ---------- 2) plan 的每条规则 ------------------------------------------
p = bma.compute.plan(struct('dim', 1, 'dof', 1e6));
assert(strcmp(p.backend, 'mol'), '1D 必须是 MOL');

p = bma.compute.plan(struct('dim', 2, 'dof', 1e6, 'need_fit', true));
assert(strcmp(p.backend, 'pde_toolbox'), '多维 + fit 不得降维，必须按原维数走 Toolbox');
assert(~isempty(p.warnings), '多维 + fit 必须给出"禁止擅自降维"的 warning');

p = bma.compute.plan(struct('dim', 2, 'dof', 1e6, 'geometry', 'circle'));
assert(strcmp(p.backend, 'pde_toolbox'), 'circle 几何必须走 Toolbox');

p = bma.compute.plan(struct('dim', 2, 'dof', 1e6, 'steady', true));
assert(strcmp(p.backend, 'pde_toolbox'), '稳态必须走椭圆直接解');

p = bma.compute.plan(struct('dim', 2, 'dof', 3200, 'dx_min', 0.02, ...
    'diffusivities', 0.1, 't_end', 1));
assert(strcmp(p.backend, 'pde_toolbox'), '小规模必须走 Toolbox（GPU 会亏）');

fakeGPU = struct('available', true, 'free_gb', 7.0, 'reason', '');
p = bma.compute.plan(struct('dim', 2, 'dof', 1e6, 'dx_min', 0.002, ...
    'diffusivities', 0.1, 't_end', 0.2, 'gpu', fakeGPU));
assert(strcmp(p.backend, 'stencil_gpu'), '大规模 + GPU 应选 stencil_gpu');
assert(isfinite(p.dt) && p.dt > 0, 'stencil 必须给出有限步长');
dtExpect = 0.9 * 0.002^2 / (2 * 2 * 0.1);
assert(abs(p.dt - dtExpect) / dtExpect < 1e-12, 'stencil 步长未按 CFL 计算');

p = bma.compute.plan(struct('dim', 2, 'dof', 1e6, 'dx_min', 0.002, ...
    'diffusivities', 0.1, 't_end', 0.2, ...
    'gpu', struct('available', false, 'reason', 'no device')));
assert(strcmp(p.backend, 'stencil_cpu'), '无 GPU 时应回退 CPU stencil');

% CFL 代价门：扩散主导 + 细网格 -> 步数爆掉 -> 回到隐式
p = bma.compute.plan(struct('dim', 2, 'dof', 1e6, 'dx_min', 1e-3, ...
    'diffusivities', 10, 't_end', 100, 'gpu', fakeGPU));
assert(strcmp(p.backend, 'pde_toolbox'), 'CFL 步数爆表时必须回退 Toolbox');
assert(isfinite(p.est_steps) && p.est_steps > 1e5, 'est_steps 应被估算出来');

% 显存悬崖：超过 320^3 必须拒绝 GPU
p = bma.compute.plan(struct('dim', 3, 'dof', 6e7, 'dx_min', 1, ...
    'diffusivities', 1, 't_end', 1e-3, 'gpu', fakeGPU));
assert(strcmp(p.backend, 'pde_toolbox'), '超过显存安全上限必须回退');
assert(~isempty(p.warnings), '越过显存悬崖应给 warning');
fprintf('[PASS] plan: 9 条规则全部命中\n');

%% ---------- 3) gpuProbe 结构 --------------------------------------------
gi = bma.compute.gpuProbe(true);
assert(isstruct(gi) && isfield(gi, 'available'), 'gpuProbe 结构错误');
if gi.available
    fprintf('[INFO] gpu available: %s (%.1f GB, free %.1f GB)\n', gi.name, gi.total_gb, gi.free_gb);
else
    fprintf('[INFO] gpu unavailable: %s\n', gi.reason);
end
fprintf('[PASS] gpuProbe\n');

%% ---------- 4) stencil 引擎：纯扩散 + Dirichlet 0 ------------------------
N = 1; sx = 32; sy = 32;
cfg = struct('species', {{'A'}}, 'u0', ones(1, sx * sy), ...
    'src', @(u) zeros(size(u)), 'D', 1, 'L', [1 1], 'n', [sx sy], 'dim', 2, ...
    'tspan', [0 0.02], 'nout', 5, 'dt', 0.9 * (1/sx)^2 / (2*2*1), ...
    'bc', {{struct('type', 'dirichlet', 'value', 0)}}, 'useGPU', false);
out = bma.pde.stencil(cfg);
assert(strcmp(out.backend, 'stencil_cpu'), 'stencil backend 标记错误');
assert(numel(out.t) == 5, 'stencil 输出时间点数量错误');
assert(all(isfinite(out.field_stats(1).mean)), 'stencil 出现 NaN');
m = out.field_stats(1).mean;
assert(m(1) > m(end), 'Dirichlet 0 边界下总量应衰减');
assert(out.field_stats(1).mean(end) > 0, '总量不应为 0');
fprintf('[PASS] stencil 2D cpu: steps=%d mean %.4f -> %.4f\n', ...
    out.steps, m(1), m(end));

%% ---------- 5) CPU / GPU 逐点一致 ---------------------------------------
gi = bma.compute.gpuProbe();
if gi.available
    cfgG = cfg; cfgG.useGPU = true;
    outG = bma.pde.stencil(cfgG);
    assert(strcmp(outG.backend, 'stencil_gpu'), 'GPU 路径未启用');
    d = abs(outG.field_stats(1).mean - m);
    assert(max(d) < 1e-12, 'CPU/GPU 结果不一致');
    fprintf('[PASS] stencil gpu double: max|mean diff| = %.2e\n', max(d));
else
    fprintf('[SKIP] GPU 不可用，跳过 CPU/GPU 一致性\n');
end

%% ---------- 6) 3D 引擎可跑 ----------------------------------------------
cfg3 = struct('species', {{'A'}}, 'u0', ones(1, 8 * 8 * 8), ...
    'src', @(u) zeros(size(u)), 'D', 1, 'L', [1 1 1], 'n', [8 8 8], 'dim', 3, ...
    'tspan', [0 0.01], 'nout', 3, 'dt', 0.9 * (1/8)^2 / (2*3*1), ...
    'bc', {{struct('type', 'neumann', 'flux', 0)}}, 'useGPU', false);
o3 = bma.pde.stencil(cfg3);
assert(numel(o3.grid) == 3 && o3.npts == 512, '3D stencil 网格错误');
assert(all(isfinite(o3.field_stats(1).mean)), '3D stencil 出现 NaN');
fprintf('[PASS] stencil 3D: npts=%d steps=%d\n', o3.npts, o3.steps);

fprintf('[test_compute_plan] 全部通过\n');
