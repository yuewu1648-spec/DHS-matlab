function out = stencil(cfg)
%STENCIL Explicit 2D/3D field engine on a uniform box (1.6.0).
%
%   out = bma.pde.stencil(cfg)
%
% GPU/CPU counterpart of the native PDE Toolbox path: same spec semantics
% (species, reactions, diffusion, Dirichlet/zero-flux BC, probes, field
% statistics), but instead of createpde/mesh/solvepde it advances a structured
% grid with an explicit Euler step limited by bma.compute.cfl.
%
% cfg fields
%   species   cellstr, N species ids
%   u0        N x npts initial values
%   src       function handle, u(N x npts) -> f(N x npts)
%   D         N x 1 diffusion coefficients (length^2/time)
%   L         1x2 or 1x3 domain size
%   n         1x2 or 1x3 grid counts
%   dim       2 | 3
%   tspan     [t0 tEnd]
%   nout      number of output times
%   dt        explicit step (from bma.compute.cfl)
%   bc        struct array {type:'dirichlet'|'neumann', value:double, species?}
%   useGPU    logical
%   probes    k x 1 struct array {id, species, x, y, z}
%   maxSteps  hard cap on substeps (default 2e5)
%
% out: t, probes{k}.values, field_stats(N), snapshots, steps, dt, backend,
%      warnings, npts, grid, dx.
%
% Statistics + probe traces instead of every field: a 3D 128^3 field is 16 MB
% per species per frame, so 200 frames would cost gigabytes nobody plots.

warnings = {};
cfg = applyDefaults(cfg);
sx = cfg.n(1); sy = cfg.n(2); sz = cfg.n(3);
npts = sx * sy * sz;
N = numel(cfg.species);
dim = cfg.dim;

useGPU = logical(cfg.useGPU) && license('test', 'Distrib_Computing_Toolbox') == 1;
% u0 may arrive as N x 1 (one value per species) or already as N x npts
u0 = cfg.u0;
if numel(u0) == N
    u0 = repmat(u0(:), 1, npts);
elseif numel(u0) ~= N * npts
    error('bma:pde:stencil:badInitial', 'u0 必须是 N 个初值或 N x %d 的场', npts);
end
if useGPU
    try
        U = gpuArray(reshape(u0, N, npts));
        backend = 'stencil_gpu';
    catch err
        warnings{end+1} = sprintf('GPU 分配失败（%s），回退 CPU', err.message);
        useGPU = false;
        U = reshape(u0, N, npts);
        backend = 'stencil_cpu';
    end
else
    U = reshape(u0, N, npts);
    backend = 'stencil_cpu';
end

dt = double(cfg.dt);
if ~(isfinite(dt) && dt > 0)
    error('bma:pde:stencil:badDt', 'stencil 需要有限正步长 dt（先用 bma.compute.cfl）');
end
t0 = cfg.tspan(1);
tEnd = cfg.tspan(2);
nout = max(2, round(cfg.nout));
tvec = linspace(t0, tEnd, nout);

[bctypes, bcval] = bcArrays(cfg.bc, cfg.species);
hasDirichlet = any(strcmp(bctypes, 'dirichlet'));

pr = probeIndices(cfg.probes, cfg.L, cfg.n, dim, cfg.species);
probeVals = cell(1, numel(pr));
for k = 1:numel(pr)
    probeVals{k} = zeros(nout, 1);
end
stats = struct('id', {}, 'max', {}, 'min', {}, 'mean', {}, 'integral', {});
snapshots = struct('t', {}, 'fields', {}, 'index', {});

t = t0;
steps = 0;
capped = false;
io = 1;
for io = 1:nout
    target = tvec(io);
    while t < target - 1e-12 * max(1, abs(target))
        h = min(dt, target - t);
        if h <= 0, break; end
        U = eulerStep(U, h, cfg, N, npts, sx, sy, sz, dim);
        if hasDirichlet
            U = applyDirichlet(U, bcval, bctypes, sx, sy, sz, dim, N);
        end
        t = t + h;
        steps = steps + 1;
        if steps >= cfg.maxSteps
            capped = true;
            warnings{end+1} = sprintf(['显式推进达到 maxSteps=%d，在 t=%.4g 提前终止' ...
                '（CFL 步数过多时请改用隐式 PDE Toolbox）'], cfg.maxSteps, t);
            break
        end
    end
    for k = 1:numel(pr)
        probeVals{k}(io) = double(gather(U(pr(k).index, pr(k).node)));
    end
    % field statistics every frame: reductions stay on the device, so only
    % scalars cross the bus (a full gather per frame would dominate the run)
    vol = prod(cfg.L(1:dim));
    for si = 1:N
        row = U(si, :);
        if io == 1
            stats(si) = struct('id', cfg.species{si}, 'max', nan(nout,1), ...
                'min', nan(nout,1), 'mean', nan(nout,1), 'integral', nan(nout,1));
        end
        stats(si).max(io) = double(gather(max(row)));
        stats(si).min(io) = double(gather(min(row)));
        stats(si).mean(io) = double(gather(mean(row)));
        stats(si).integral(io) = stats(si).mean(io) * vol;
    end
    if io == 1 || io == nout || capped
        Uc = double(gather(U));
        snapshots(end+1) = struct('t', t, 'index', io, ...
            'fields', reshape(Uc, [sx sy sz N])); %#ok<AGROW>
    end
    if capped, break; end
end

out = struct();
out.backend = backend;
out.t = tvec(1:io);
% a capped run must not pad unwritten frames with zeros
for k = 1:numel(probeVals)
    probeVals{k} = probeVals{k}(1:io);
end
for si = 1:numel(stats)
    stats(si).max = stats(si).max(1:io);
    stats(si).min = stats(si).min(1:io);
    stats(si).mean = stats(si).mean(1:io);
    stats(si).integral = stats(si).integral(1:io);
end
out.t = tvec(1:io);
out.dt = dt;
out.steps = steps;
out.probes = probeVals;
out.probe_index = pr;
out.field_stats = stats;
out.snapshots = snapshots;
out.warnings = warnings;
out.npts = npts;
out.grid = cfg.n(1:dim);
out.dx = cfg.L(1:dim) ./ cfg.n(1:dim);
out.capped = capped;
end

% =========================================================================
function U = eulerStep(U, h, cfg, N, npts, sx, sy, sz, dim)
dU = zeros(size(U), 'like', U);
for k = 1:N
    A = reshape(U(k, :), sx, sy, sz);
    dU(k, :) = reshape(lapND(A, dim), 1, npts);
end
f = cfg.src(U);
U = U + h * (cfg.D(:) .* dU + f);
end

function L = lapND(A, dim)
sz = size(A);
L = zeros(sz, 'like', A);
idx = repmat({':'}, 1, ndims(A));
for d = 1:dim
    v = sz(d);
    idx{d} = [1 1:v-1];  L = L + A(idx{:});
    idx{d} = [2:v v];    L = L + A(idx{:});
end
L = L - 2 * dim * A;
end

function U = applyDirichlet(U, bcval, bctypes, sx, sy, sz, dim, N)
% bcval is N x 1 of face values (NaN = leave Neumann alone)
U = reshape(U, sx, sy, sz, N);
faceVal = reshape(bcval, 1, 1, 1, N);
for k = 1:N
    if isnan(bcval(k)), continue; end
    v = faceVal(1, 1, 1, k);
    switch dim
        case 2
            U(1, :, 1, k)  = v;  U(sx, :, 1, k) = v;
            U(:, 1, 1, k)  = v;  U(:, sy, 1, k) = v;
        case 3
            U(1, :, :, k)  = v;  U(sx, :, :, k) = v;
            U(:, 1, :, k)  = v;  U(:, sy, :, k) = v;
            U(:, :, 1, k)  = v;  U(:, :, sz, k) = v;
    end
end
U = reshape(U, N, []);
end

function [types, vals] = bcArrays(bcIn, species)
N = numel(species);
types = {};
vals = nan(N, 1);
if isempty(bcIn), return; end
if isstruct(bcIn), bcIn = num2cell(bcIn); end
for k = 1:numel(bcIn)
    b = bcIn{k};
    if ~isstruct(b), continue; end
    typ = lower(char(getFieldDef(b, 'type', 'neumann')));
    if ~any(strcmp(typ, {'dirichlet', 'neumann'}))
        typ = 'neumann';
    end
    types{k} = typ; %#ok<AGROW>
    if ~strcmp(typ, 'dirichlet'), continue; end
    sid = char(getFieldDef(b, 'species', ''));
    raw = getFieldDef(b, 'value', 0);
    if ischar(raw), raw = 0; end
    if isempty(sid)
        vals(:) = double(raw);
    else
        idx = find(strcmp(species, sid), 1);
        if ~isempty(idx), vals(idx) = double(raw); end
    end
end
end

function pr = probeIndices(probes, L, n, dim, species)
pr = struct('id', {}, 'index', {}, 'node', {});
if isempty(probes), return; end
if ~iscell(probes), probes = num2cell(probes); end
for k = 1:numel(probes)
    pb = probes{k};
    if ~isstruct(pb), continue; end
    sid = char(getFieldDef(pb, 'species', ''));
    si = find(strcmp(species, sid), 1);
    if isempty(si), continue; end
    x = double(getFieldDef(pb, 'x', 0));
    y = double(getFieldDef(pb, 'y', 0));
    z = double(getFieldDef(pb, 'z', 0));
    ix = min(max(round(x / (L(1)/n(1))), 0), n(1)-1) + 1;
    iy = min(max(round(y / (L(2)/n(2))), 0), n(2)-1) + 1;
    if dim == 3
        iz = min(max(round(z / (L(3)/n(3))), 0), n(3)-1) + 1;
    else
        iz = 1;
    end
    pr(end+1) = struct('id', char(getFieldDef(pb, 'id', sid)), 'index', si, ...
        'node', sub2ind([n(1) n(2) n(3)], ix, iy, iz)); %#ok<AGROW>
end
end

function cfg = applyDefaults(cfg)
def = struct('bc', {{}}, 'useGPU', false, 'probes', {{}}, 'maxSteps', 2e5, 'nout', 51);
fn = fieldnames(def);
for k = 1:numel(fn)
    if ~isfield(cfg, fn{k}) || isempty(cfg.(fn{k}))
        cfg.(fn{k}) = def.(fn{k});
    end
end
if numel(cfg.L) == 2, cfg.L = [cfg.L 1]; end
if numel(cfg.n) == 2, cfg.n = [cfg.n 1]; end
end

function v = getFieldDef(s, f, d)
if isstruct(s) && isfield(s, f) && ~isempty(s.(f))
    v = s.(f);
else
    v = d;
end
end
