% test_plot_layout.m — 先打印包围盒 + 冒烟测试：图不得越界/互相压印
root = bma.util.projectRoot();
work = fullfile(root, '.bma', 'test_tmp', bma.util.newId('plot_layout'));
bma.util.ensureDir(work);

% 1) 故意越界的 axes 必须被检测出来（不是靠人眼）
f = figure('Visible', 'off', 'Position', [80 80 500 300]);
ax = axes('Parent', f, 'Position', [0.2 0.2 1.2 0.6]); %#ok<LAXES>
plot(ax, 1:10);
drawnow;
bad = bma.plot.internal.checkLayout(f, struct('print', true));
assert(bad.out_of_bounds && ~isempty(bad.issues), '越界 axes 未被检测');
assert(any(cellfun(@(s) contains(s, '越界'), bad.issues)), 'issue 文案应指出越界');
close(f);
fprintf('[PASS] layout guard detects out-of-bounds axes\n');

% 1b) axes 本身在画布内，但数据超出 xlim：等价于 PNAS 相图被截断
f = figure('Visible', 'off', 'Position', [80 80 400 300]);
plot(1:10, 1:10);
xlim([0 5]); ylim([0 5]);
drawnow;
clip = bma.plot.internal.checkLayout(f, struct('print', false));
assert(clip.data_clipped, '数据超出坐标轴未被检测');
assert(any(cellfun(@(s) contains(s, '数据超出坐标轴'), clip.issues)), ...
    '应报告数据被截断');
close(f);
fprintf('[PASS] layout guard detects clipped data\n');

% 2) bbox helper 不得把极限环切掉：请求一个过小的文献轴范围
x = linspace(0.3, 883, 2000);
y = linspace(200, 1560, 2000);
lim = bma.plot.phaseLimits(x, y, struct('xlim', [0 130], 'ylim', [0 400]));
assert(lim.expanded && ~lim.clipped, '过小请求轴应被扩展到数据 bbox');
assert(lim.xlim(2) >= 883, 'x 轴未覆盖完整极限环：%g', lim.xlim(2));
assert(lim.ylim(2) >= 1560, 'y 轴未覆盖完整极限环：%g', lim.ylim(2));
fprintf('[PASS] phase bbox: x=[%.1f %.1f] y=[%.1f %.1f]\n', ...
    lim.xlim, lim.ylim);

% 3) 多子图长中文标签：内置 timeseries 应生成 sidecar 且无 layout issue
spec = struct();
spec.schema_version = 'bma.modelSpec.v1';
spec.name = 'layout_many_outputs';
spec.kind = 'ode';
spec.time = struct('unit', 'h', 'start', 0, 'end', 5, 'n', 101);
spec.variables = {struct('id', 'X', 'unit', 'nM', 'initial', struct('value', 1))};
spec.parameters = {struct('id', 'k', 'unit', '1/h', 'value', struct('value', 1))};
spec.reactions = {struct('id', 'deg', 'stoichiometry', struct('X', -1), ...
    'rate', struct('kind', 'expression', 'expression', 'k*X'))};
outs = cell(1, 6);
for j = 1:6
    outs{j} = struct('id', sprintf('o%d', j), 'name', ...
        sprintf('第 %d 个很长的中文输出名称：用于检查多子图坐标轴标签', j), ...
        'unit', 'nM', 'expression', 'X');
end
spec.outputs = outs;
m = bma.model.build(spec);
r = bma.model.simulate(m, struct('n', 101));
p = bma.plot.timeseries(m, r, struct('out_dir', work, 'relative', false, ...
    'name', 'layout_many_outputs.png', 'layout_print', true));
assert(isfile(p), 'timeseries PNG 未生成');
sidecar = [p '.layout.json'];
assert(isfile(sidecar), 'layout sidecar 未生成：%s', sidecar);
L = bma.util.readJson(sidecar);
assert(isfield(L, 'axes') && numel(L.axes) == 6, '应有 6 个 axes bbox');
assert(isempty(L.issues), '多子图长标签不应越界/重叠');
for k = 1:numel(L.axes)
    bb = L.axes(k).bbox_norm;
    assert(all(isfinite(bb)) && bb(1) >= -0.01 && bb(2) >= -0.01 ...
        && bb(1) + bb(3) <= 1.01 && bb(2) + bb(4) <= 1.01, ...
        'axes %d 包围盒越界：%s', k, mat2str(bb));
end
fprintf('[PASS] timeseries layout sidecar: %d axes, no overflow\n', numel(L.axes));
fprintf('[test_plot_layout] 全部通过\n');
