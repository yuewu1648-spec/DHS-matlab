% test_fit_time_unit.m — verify data time-unit conversion for fitting
% Script test: throws on failure; uses projectRoot, never pwd.
here = fileparts(mfilename('fullpath'));
if isempty(here)
    root = pwd;
else
    root = fileparts(fileparts(here));
end
assert(isfolder(fullfile(root, 'matlab')), '无法定位项目根目录');
addpath(fullfile(root, 'matlab'));

% ---------------------------------------------------------------------
% 1) timeFactor: common conversions + unknown unit rejection
% ---------------------------------------------------------------------
assert(abs(bma.fit.timeFactor('min', 's') - 60) < 1e-12, 'min→s 应为 60');
assert(abs(bma.fit.timeFactor('h', 'min') - 60) < 1e-12, 'h→min 应为 60');
assert(abs(bma.fit.timeFactor('ms', 's') - 0.001) < 1e-12, 'ms→s 应为 0.001');
assert(abs(bma.fit.timeFactor('day', 'h') - 24) < 1e-12, 'day→h 应为 24');
assert(abs(bma.fit.timeFactor('s', 's') - 1) < 1e-12, 's→s 应为 1');
threw = false;
try
    bma.fit.timeFactor('fortnight', 's');
catch err
    threw = strcmp(err.identifier, 'bma:fit:badTimeUnit');
end
assert(threw, '未知时间单位应抛 bma:fit:badTimeUnit');

% ---------------------------------------------------------------------
% 2) normalizeData: min -> s conversion + provenance fields
% ---------------------------------------------------------------------
tmpRoot = fullfile(root, '.bma', 'test_tmp', 'fit_time_unit');
if isfolder(tmpRoot)
    rmdir(tmpRoot, 's');
end
bma.util.ensureDir(tmpRoot);
csvPath = fullfile(tmpRoot, 'data_min.csv');
bma.util.writeTextAtomic(csvPath, ['time,P_obs' char(10) '0,0' char(10) '1,10' char(10) '2,20' char(10)]);

m = struct();
m.outputs = struct('id', 'P_obs');
m.spec = struct('time', struct('unit', 's'), 'outputs', struct('id', 'P_obs'));

d = bma.fit.normalizeData(csvPath, m, struct('time_unit', 'min'));
assert(isequal(d.t(:), [0; 60; 120]), 'min→s 后时间应为 [0;60;120]');
assert(strcmp(d.time_unit_source, 'min'), 'time_unit_source 应为 min');
assert(strcmp(d.time_unit_target, 's'), 'time_unit_target 应为 s');
assert(abs(d.time_factor - 60) < 1e-12, 'time_factor 应为 60');
assert(d.time_unit_assumed == false, '显式 time_unit 不应标 assumed');
assert(any(contains(d.warnings, '换算')), '换算应写入 warnings');

% ---------------------------------------------------------------------
% 3) no time_unit: assume spec unit, do not scale
% ---------------------------------------------------------------------
d2 = bma.fit.normalizeData(csvPath, m, struct());
assert(isequal(d2.t(:), [0; 1; 2]), '未传 time_unit 时不应缩放');
assert(strcmp(d2.time_unit_source, 's') && strcmp(d2.time_unit_target, 's'), ...
    '未传 time_unit 时 source/target 都应为 spec 单位');
assert(d2.time_unit_assumed == true, '未传 time_unit 应标 assumed');
assert(abs(d2.time_factor - 1) < 1e-12, '未换算时 factor 应为 1');

% ---------------------------------------------------------------------
% 4) explicit same unit: no scaling, not assumed
% ---------------------------------------------------------------------
d3 = bma.fit.normalizeData(csvPath, m, struct('time_unit', 's'));
assert(isequal(d3.t(:), [0; 1; 2]), '同单位不应缩放');
assert(d3.time_unit_assumed == false, '显式同单位不应标 assumed');
assert(abs(d3.time_factor - 1) < 1e-12, '同单位 factor 应为 1');

% ---------------------------------------------------------------------
% 5) unknown spec time unit + explicit data unit -> clear error
% ---------------------------------------------------------------------
mNoUnit = m;
mNoUnit.spec.time.unit = '';
threw = false;
try
    bma.fit.normalizeData(csvPath, mNoUnit, struct('time_unit', 'min'));
catch err
    threw = strcmp(err.identifier, 'bma:fit:noSpecTimeUnit');
end
assert(threw, 'spec.time.unit 为空时应报 bma:fit:noSpecTimeUnit');

% ---------------------------------------------------------------------
% 6) end-to-end fit: CSV in min, spec in s, recover k
% ---------------------------------------------------------------------
spec = struct();
spec.schema_version = 'bma.modelSpec.v1';
spec.name = 'time_unit_fit';
spec.kind = 'ode';
spec.time = struct('unit', 's', 'start', 0, 'end', 20, 'n', 21);
spec.variables = struct('id', 'S', 'name', 'S', 'unit', 'uM', ...
    'initial', struct('value', 10));
spec.parameters = struct('id', 'k', 'name', 'k', 'unit', '1/s', ...
    'value', struct('value', 0.05), 'estimate', true, 'bounds', [0.001, 1]);
spec.reactions = struct('id', 'decay', 'name', 'decay', ...
    'stoichiometry', struct('S', -1), ...
    'rate', struct('kind', 'mass_action', 'parameters', struct('k', 'k'), ...
                   'species', struct('S', 1)));
spec.outputs = struct('id', 'S_obs', 'name', 'S', 'unit', 'uM', 'expression', 'S');

tS = (0:2:20).';
S = 10 * exp(-0.1 * tS);
fitCsv = fullfile(tmpRoot, 'fit_min.csv');
fid = fopen(fitCsv, 'w', 'n', 'UTF-8');
fprintf(fid, 'time,S_obs\n');
for i = 1:numel(tS)
    fprintf(fid, '%.10g,%.10g\n', tS(i) / 60, S(i));
end
fclose(fid);

opts = struct('time_unit', 'min', 'params_to_fit', {{'k'}}, ...
    'multistart', 2, 'max_iter', 50, 'save_artifacts', false, 'seed', 42);
% Pass the spec directly: resolveModel must resolve bma.model.build via which().
fr = bma.fit.estimate(spec, fitCsv, opts);
assert(abs(fr.data.time_factor - 60) < 1e-12, '端到端 fit 应记录 ×60 换算');
assert(strcmp(fr.data.time_unit_source, 'min') && strcmp(fr.data.time_unit_target, 's'), ...
    '端到端 fit 的 source/target 应为 min→s');
kIdx = find(strcmp({fr.params.id}, 'k'), 1);
assert(~isempty(kIdx), 'fit 结果应包含参数 k');
assert(abs(fr.params(kIdx).value - 0.1) < 0.02, ...
    sprintf('k 应恢复到 0.1 附近，实际 %g', fr.params(kIdx).value));

if isfolder(tmpRoot)
    rmdir(tmpRoot, 's');
end
fprintf('test_fit_time_unit: PASS\n');
