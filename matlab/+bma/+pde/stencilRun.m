function res = stencilRun(spec, cfg)
%STENCILRUN Package a stencil solve in the same result shape as bma.pde.simulate (1.6.0).
%
%   res = bma.pde.stencilRun(spec, cfg)
%
% cfg: species, units, u0 (N x npts), src, D, L, n, dim, tspan, nout, dt,
%      bc, useGPU, probes, plan, run_dir, work_dir, name, max_steps
%
% The result mirrors the Toolbox path (success / solver / pde / t / probes /
% field_stats / timeseries_path / figures / warnings / stats / budget /
% diagnostics / outputs) so callers and the report builder need no branch.

tStart = tic;
species = cfg.species;
units = cfg.units;
N = numel(species);
dim = cfg.dim;
L = cfg.L(:)';
n = cfg.n(:)';

out = bma.pde.stencil(struct('species', {species}, 'u0', cfg.u0, 'src', cfg.src, ...
    'D', cfg.D, 'L', L, 'n', n, 'dim', dim, 'tspan', cfg.tspan, 'nout', cfg.nout, ...
    'dt', cfg.dt, 'bc', {cfg.bc}, 'useGPU', cfg.useGPU, 'probes', {cfg.probes}, ...
    'maxSteps', cfg.max_steps));

tvec = out.t;
np = numel(out.probe_index);
probeOut = {};
for k = 1:np
    p = cfg.probes{k};
    sid = char(getF(p, 'species', ''));
    ci = find(strcmp(species, sid), 1);
    probeOut{end+1} = struct('id', char(getF(p, 'id', sprintf('%s_probe_%d', sid, k))), ...
        'species', sid, 'unit', units{ci}, ...
        'x', double(getF(p, 'x', 0)), 'y', double(getF(p, 'y', 0)), ...
        'z', double(getF(p, 'z', 0)), ...
        'nearest_node', out.probe_index(k).node, 't', tvec, ...
        'values', out.probes{k}(:) ); %#ok<AGROW>
end
fieldStats = struct('species', {}, 'max', {}, 'min', {}, 'mean', {}, 'integral', {}, 'unit', {});
for i = 1:N
    fieldStats(i) = struct('species', species{i}, 'unit', units{i}, ...
        'max', out.field_stats(i).max, 'min', out.field_stats(i).min, ...
        'mean', out.field_stats(i).mean, 'integral', out.field_stats(i).integral);
end

% ---- artifacts ----
runDir = cfg.run_dir;
workDir = cfg.work_dir;
bma.util.ensureDir(runDir);
name = cfg.name;
csvPath = fullfile(runDir, 'data', [name '_pde_timeseries.csv']);
bma.util.ensureDir(fileparts(csvPath));
writeCsv(csvPath, tvec, probeOut, fieldStats);

figs = {};
figDir = fullfile(runDir, 'figures');
bma.util.ensureDir(figDir);
snap = out.snapshots(end);
for i = 1:N
    try
        f = figure('Visible', 'off');
        F = snap.fields(:, :, :, i);
        if dim == 2
            imagesc(L(1) * (0:n(1)-1) / n(1), L(2) * (0:n(2)-1) / n(2), F');
            axis equal tight; colorbar;
            xlabel('x'); ylabel('y');
        else
            mid = max(1, round(n(3) / 2));
            imagesc(L(1) * (0:n(1)-1) / n(1), L(2) * (0:n(2)-1) / n(2), F(:, :, mid)');
            axis equal tight; colorbar;
            xlabel('x'); ylabel(sprintf('y (z=%.3g)', L(3) * (mid - 1) / n(3)));
        end
        title(sprintf('%s: %s (final, %s)', name, species{i}, out.backend), 'Interpreter', 'none');
        fpath = fullfile(figDir, sprintf('pde_%s_final.png', species{i}));
        exportgraphics(f, fpath, 'Resolution', 200);
        close(f);
        figs{end+1} = fpath; %#ok<AGROW>
    catch err
        out.warnings{end+1} = sprintf('场图输出失败（%s）：%s', species{i}, err.message); %#ok<AGROW>
        try, close(f); catch, end %#ok<TRYNC>
    end
end

elapsed = toc(tStart);
warnings = out.warnings;
res = struct();
res.success = true;
res.solver = out.backend;
res.kind = 'pde';
res.pde = struct('solver', out.backend, 'dim', dim, 'geometry', char(getF(cfg, 'geometry', 'box')), ...
    'grid', out.grid, 'dx', out.dx, 'dt', out.dt, 'steps', out.steps, ...
    'npts', out.npts, 'steady', false);
res.t = tvec;
res.probes = probeOut;
res.field_stats = fieldStats;
res.timeseries_path = csvPath;
res.figures = figs;
res.warnings = warnings;
res.stats = struct('nodes', out.npts, 'elements', out.npts, 'elapsed_s', elapsed, ...
    'max_dof', cfg.max_dof, 'steady', false);
res.budget = struct('advisory', true, 'max_seconds', cfg.max_seconds, ...
    'elapsed_s', elapsed, 'interruptible', true, ...
    'note', '显式 stencil 按步推进，可在 maxSteps 处终止');
res.diagnostics = struct('clamped_states', 0, 'nonfinite_source', 0);
res.plan = cfg.plan;
res.outputs = {};
for k = 1:numel(probeOut)
    p = probeOut{k};
    res.outputs{k} = struct('id', p.id, 'name', p.id, 'unit', p.unit, ...
        't', p.t, 'y', p.values, 'final', p.values(end), ...
        'min', min(p.values), 'max', max(p.values)); %#ok<AGROW>
end
if ~isempty(workDir)
    try
        res.timeseries_rel = bma.util.relPath(workDir, csvPath);
        res.figures_rel = cellfun(@(p) bma.util.relPath(workDir, p), figs, 'UniformOutput', false);
    catch
    end
end
end

% =========================================================================
function writeCsv(path, tvec, probes, stats)
fid = fopen(path, 'w');
if fid < 0, return; end
cleanup = onCleanup(@() fclose(fid));
hdr = {'t'};
for k = 1:numel(probes)
    hdr{end+1} = probes{k}.id; %#ok<AGROW>
end
for i = 1:numel(stats)
    hdr{end+1} = [stats(i).species '_max']; %#ok<AGROW>
    hdr{end+1} = [stats(i).species '_mean']; %#ok<AGROW>
end
fprintf(fid, '%s\n', strjoin(hdr, ','));
for r = 1:numel(tvec)
    vals = tvec(r);
    for k = 1:numel(probes)
        vals(end+1) = probes{k}.values(r); %#ok<AGROW>
    end
    for i = 1:numel(stats)
        vals(end+1) = stats(i).max(min(r, numel(stats(i).max))); %#ok<AGROW>
        vals(end+1) = stats(i).mean(min(r, numel(stats(i).mean))); %#ok<AGROW>
    end
    fprintf(fid, '%s\n', strjoin(arrayfun(@(v) sprintf('%.10g', v), vals, 'UniformOutput', false), ','));
end
end

function v = getF(s, f, d)
if isstruct(s) && isfield(s, f) && ~isempty(s.(f))
    v = s.(f);
else
    v = d;
end
end
