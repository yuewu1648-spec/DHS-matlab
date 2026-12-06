function p = plan(req)
%PLAN Choose the field-computation backend and the explicit step (1.6.0).
%
%   p = bma.compute.plan(req)
%
% req (all optional except dim; unknown fields ignored):
%   dim            1 | 2 | 3
%   geometry       'rectangle' | 'box' | 'circle' | 'polygon' | 'stl'
%   dof            estimated total grid/mesh points (summed over species)
%   n_species      number of transported species
%   steady         logical — steady state requested
%   need_fit       logical — the caller needs an ODE state vector
%                  (bma_model_fit / identifiability / sensitivity)
%   dx_min         smallest grid spacing (model length unit)
%   diffusivities  vector of diffusion coefficients (length unit^2 / time)
%   t_end          physical end time (same time unit as the diffusivities)
%   budget_seconds wall-clock budget for the field solve (default 120 s)
%   budget_steps   hard cap on explicit steps (default 2e5)
%   gpu            struct from bma.compute.gpuProbe (default: probe now)
%   prefer         '' | 'toolbox' | 'stencil' — force a family
%
% p.backend    'mol' | 'pde_toolbox' | 'stencil_gpu' | 'stencil_cpu'
% p.rules      cellstr — ordered reasons for the decision
% p.dt         explicit step (Inf when the backend is not explicit)
% p.est_steps  estimated explicit steps
% p.est_seconds estimated wall clock
% p.gpu_used   logical
% p.est_mem_gb estimated device memory
% p.warnings   cellstr
%
% ---- where the constants come from (measured on this workstation) --------
% RTX 4060 Laptop 8.59 GB, R2024a, Schnakenberg 7-point stencil, double:
%   CPU  1.8e-8 s per point per step   (192^3: 133 ms/7.08M; 128^3: 38 ms/2.10M)
%   GPU  2.4e-9 s per point per step   (192^3: 17.2 ms; 128^3: 4.2 ms)
%   GPU launch floor ~0.8 ms per step  (256^2: 0.81 ms/step regardless of size)
%   device memory  ~2.5e7 points per GB (320^3 32.8M -> 1.32 GB;
%                                        512^3 134M -> 5.38 GB)
% The GPU only wins above ~2.5e5 points in 2D (512^2) and ~6.5e4 in 3D (64^3);
% below that it loses to the CPU (2D 256^2 measured 0.48x) because the kernel
% launch and host transfer cost more than the stencil itself.
% Above ~3.3e7 points (320^3) the 8 GB pool starts thrashing: 384^3 runs but
% costs 1150 ms/step instead of 105 ms/step (11x cliff), so we refuse it.
%
% The explicit branch is additionally gated on CFL cost: u_t = D*lap(u) needs
% dt <= dx^2/(2*dim*D), so a diffusion-dominated 2D/3D problem on a fine grid
% can need millions of steps. When the estimated step count or wall clock blows
% the budget we keep the implicit PDE Toolbox, which is slower per step but
% takes far larger steps.

if nargin < 1 || isempty(req)
    req = struct();
end
g = @(f, d) getf(req, f, d);

dim = g('dim', 1);
if ~isnumeric(dim) || ~isscalar(dim) || ~any(dim == [1 2 3])
    error('bma:compute:badDim', 'dim 必须是 1/2/3');
end
geometry = lower(char(g('geometry', 'rectangle')));
dof = double(g('dof', 0));
steady = logical(g('steady', false));
needFit = logical(g('need_fit', false));
dxMin = double(g('dx_min', NaN));
D = double(g('diffusivities', []));
tEnd = double(g('t_end', NaN));
budgetS = double(g('budget_seconds', 120));
budgetN = double(g('budget_steps', 2e5));
prefer = lower(char(g('prefer', '')));

p = struct();
p.backend = '';
p.rules = {};
p.dt = Inf;
p.est_steps = NaN;
p.est_seconds = NaN;
p.gpu_used = false;
p.est_mem_gb = NaN;
p.warnings = {};

% ---- 1. 1D is always MOL: the state vector is the discretisation --------
if dim == 1
    p = settle(p, 'mol', '1D 用 MOL：状态向量就是离散解，可直接 fit/analyze');
    return
end

% ---- 2. fit / identifiability: NEVER downgrade the dimension -------------
% 硬规则（用户 2026-12-06 指定）：禁止擅自把多维问题转成一维。
% dim==1 已经在上面返回 mol；走到这里说明 dim>=2，此时即便调用方要拟合，
% 也只能按原维数求解，由调用方另建观测模型/降阶模型，planner 不做任何降维。
if needFit
    p.warnings{end+1} = ['多维（dim>=2）不做自动降维：需要参数估计请显式提供观测模型' ...
        '或降阶模型，禁止擅自转 1D'];
    p = settle(p, 'pde_toolbox', '多维场不能直接拟合：按原维数求解，拟合另建观测/降阶模型');
    return
end

% ---- 3. irregular geometry: only the Toolbox meshes it -------------------
if any(strcmp(geometry, {'circle', 'polygon', 'stl'}))
    p = settle(p, 'pde_toolbox', sprintf('%s 几何需要非结构网格，stencil 只支持 box/rectangle', geometry));
    return
end

% ---- 4. steady state: elliptic direct solve beats marching --------------
% An explicit request (prefer='stencil') outranks this: the CFL gate below
% still refuses it when the step count blows the budget.
if steady && ~strcmp(prefer, 'stencil')
    p = settle(p, 'pde_toolbox', '稳态用椭圆直接解（solvepde），显式推进到稳态严格更差');
    return
end

% ---- 5. explicit cost estimate -----------------------------------------
[dt, cflInfo] = bma.compute.cfl(D, dxMin, dim);
nSteps = NaN;
if isfinite(dt) && dt > 0 && isfinite(tEnd) && tEnd > 0
    nSteps = ceil(tEnd / dt);
end
cpuPerStep = 1.8e-8 * max(dof, 1);
gpuPerStep = max(2.4e-9 * max(dof, 1), 8e-4);
estCpu = nSteps * cpuPerStep;
estGpu = nSteps * gpuPerStep;
memGB = dof / 2.5e7;

p.dt = dt;
p.est_steps = nSteps;
p.est_mem_gb = memGB;

if true
    tooManySteps = isfinite(nSteps) && nSteps > budgetN;
    tooSlow = min(estCpu, estGpu) > budgetS;
    forced = strcmp(prefer, 'stencil');
    if tooManySteps
        p.warnings{end+1} = sprintf(['显式格式受 CFL 限制：dt=%.3g 需要 %d 步（上限 %d）'], ...
            dt, nSteps, budgetN);
        if forced
            p.warnings{end+1} = '显式请求被 CFL 预算否决：截断的场解没有意义，改用隐式 PDE Toolbox';
        end
        p = settle(p, 'pde_toolbox', sprintf(['CFL 步数 %d 超过预算 %d：扩散主导，' ...
            '隐式大步长更划算'], nSteps, budgetN));
        return
    end
    if tooSlow
        p = settle(p, 'pde_toolbox', sprintf(['显式预计 %.0f s 超过预算 %.0f s，' ...
            '改用隐式 PDE Toolbox'], min(estCpu, estGpu), budgetS));
        return
    end
    if ~isfinite(nSteps)
        p.warnings{end+1} = '缺少 dx/D/t_end，无法估算 CFL 成本；按小规模处理';
    end
end

% ---- 6. GPU vs CPU vs Toolbox ------------------------------------------
if isempty(fieldnames_safe(g('gpu', struct())))
    gpu = bma.compute.gpuProbe();
else
    gpu = g('gpu', struct());
end
gpuOk = isfield(gpu, 'available') && logical(gpu.available);
gpuFree = 0;
if isfield(gpu, 'free_gb'), gpuFree = double(gpu.free_gb); end

if dim == 2
    gpuMinDof = 2.5e5;      % 512^2 — below this the GPU loses (256^2 = 0.48x)
    vramCliff = 1.2e8;      % 2D is bounded by the field size, not the pool
else
    gpuMinDof = 6.5e4;      % 64^3
    vramCliff = 3.3e7;      % 320^3 — above this the 8 GB pool thrashes
end

useStencil = strcmp(prefer, 'stencil') || (isfinite(dof) && dof > 0 && dof >= gpuMinDof);
if ~useStencil
    p = settle(p, 'pde_toolbox', sprintf(['规模小（dof=%d < %d）：隐式 Toolbox 的自适应步长' ...
        '比显式小步长更省'], dof, gpuMinDof));
    return
end

if dof > vramCliff
    p.warnings{end+1} = sprintf(['dof=%.3g 超过显存安全上限 %.3g：8 GB 卡上会出现' ...
        '显存池抖动（384^3 实测慢 11 倍），退回 Toolbox'], dof, vramCliff);
    p = settle(p, 'pde_toolbox', '超过显存安全上限，显式 GPU 会抖动');
    return
end

if gpuOk && gpuFree > memGB * 1.2 && ~strcmp(prefer, 'cpu')
    p.gpu_used = true;
    p.est_seconds = estGpu;
    p = settle(p, 'stencil_gpu', sprintf(['dof=%.3g >= %d 且 GPU 可用（%.1f GB free），' ...
        '实测 stencil 在双精度下快 6-16x'], dof, gpuMinDof, gpuFree));
else
    p.est_seconds = estCpu;
    why = 'CPU 纯数值';
    if ~gpuOk
        why = ['GPU 不可用（' char(getf(gpu, 'reason', '未知')) '）'];
    elseif gpuFree <= memGB * 1.2
        why = sprintf('显存不足（需要 %.2f GB，可用 %.2f GB）', memGB * 1.2, gpuFree);
    end
    p = settle(p, 'stencil_cpu', sprintf('dof=%.3g，GPU 不适用：%s', dof, why));
end
end

% =========================================================================
function p = settle(p, backend, why)
p.backend = backend;
p.rules{end+1} = why;
if ~any(strcmp(backend, {'stencil_gpu', 'stencil_cpu'}))
    p.dt = Inf;   % est_steps / est_seconds stay as diagnostics
end
if strcmp(backend, 'stencil_cpu') && ~isfinite(p.est_seconds)
    % keep the estimate computed earlier if any
end
end

function v = getf(s, f, d)
if isstruct(s) && isfield(s, f) && ~isempty(s.(f))
    v = s.(f);
else
    v = d;
end
end

function s = fieldnames_safe(x)
if isstruct(x)
    s = fieldnames(x);
else
    s = {};
end
end
