function layout = checkLayout(fig, opts)
%CHECKLAYOUT 计算图内所有 axes/legend 的实际包围盒，并检测越界/互相重叠。
%   layout = bma.plot.internal.checkLayout(fig, opts)
%
% opts.print（默认 true）打印每个 axes 的归一化/像素包围盒；opts.tol（默认
% 0.01）为越界容差。返回 struct：figure_size_px、axes(struct array)、
% legends、overlaps、issues、out_of_bounds。
%
% 这是“先打印包围盒”的冒烟测试入口：长 CJK 标签/图例超出画布或相邻子图互相
% 压印时，不依赖人眼即可发现。TightInset 包含坐标轴标签/标题/刻度，legend
% 单独计算。
if nargin < 2 || isempty(opts), opts = struct(); end
if ~ishghandle(fig, 'figure')
    error('bma:plot:badFigure', 'checkLayout 需要 figure 句柄');
end
drawnow;
tol = getOpt(opts, 'tol', 0.01);
doPrint = getOpt(opts, 'print', true);
figPos = getpixelposition(fig);
figW = max(1, round(figPos(3)));
figH = max(1, round(figPos(4)));
layout = struct();
layout.figure_size_px = [figW figH];
layout.axes = struct('index', {}, 'tag', {}, 'bbox_norm', {}, ...
    'bbox_px', {}, 'out_of_bounds', {}, 'data_bbox', {});
layout.legends = struct('index', {}, 'bbox_norm', {}, 'bbox_px', {});
layout.overlaps = {};
layout.issues = {};
layout.out_of_bounds = false;
layout.data_clipped = false;

axList = findall(fig, 'Type', 'axes');
% Ignore the hidden legend/colorbar axes and degenerate axes.
keep = true(size(axList));
for k = 1:numel(axList)
    try
        tag = lower(char(axList(k).Tag));
        if any(strcmp(tag, {'legend', 'colorbar'}))
            keep(k) = false;
        elseif any(axList(k).Position(3:4) <= 0)
            keep(k) = false;
        end
    catch
    end
end
axList = axList(keep);
for k = 1:numel(axList)
    ax = axList(k);
    pos = ax.Position;
    ti = [0 0 0 0];
    try, ti = ax.TightInset; catch, end
    if numel(ti) ~= 4 || any(~isfinite(ti)), ti = [0 0 0 0]; end
    bb = [pos(1) - ti(1), pos(2) - ti(2), ...
          pos(3) + ti(1) + ti(3), pos(4) + ti(2) + ti(4)];
    out = any(bb(1:2) < -tol) || any(bb(1:2) + bb(3:4) > 1 + tol) ...
        || any(~isfinite(bb));
    if out, layout.out_of_bounds = true; end
    tag = '';
    try, tag = char(ax.Tag); catch, end
    dataBB = dataBounds(ax);
    clipped = false;
    if ~isempty(dataBB)
        clipped = dataBB.x(1) < ax.XLim(1) - 1e-9 * max(1, diff(ax.XLim)) ...
            || dataBB.x(2) > ax.XLim(2) + 1e-9 * max(1, diff(ax.XLim)) ...
            || dataBB.y(1) < ax.YLim(1) - 1e-9 * max(1, diff(ax.YLim)) ...
            || dataBB.y(2) > ax.YLim(2) + 1e-9 * max(1, diff(ax.YLim));
        if clipped
            layout.data_clipped = true;
            layout.issues{end+1} = sprintf(['axes %d 数据超出坐标轴（曲线会被截断）：' ...
                'data x=[%g %g] y=[%g %g]，xlim=[%g %g] ylim=[%g %g]'], ...
                k, dataBB.x, dataBB.y, ax.XLim, ax.YLim); %#ok<AGROW>
        end
    end
    layout.axes(end+1) = struct('index', k, 'tag', tag, ...
        'bbox_norm', bb, 'bbox_px', [bb(1) * figW, bb(2) * figH, ...
        bb(3) * figW, bb(4) * figH], 'out_of_bounds', out, ...
        'data_bbox', dataBB);
    if out
        layout.issues{end+1} = sprintf('axes %d 包围盒越界：norm=[%s]', ...
            k, mat2str(bb, 3)); %#ok<AGROW>
    end
end

legList = findall(fig, 'Type', 'legend');
for k = 1:numel(legList)
    try, pos = legList(k).Position; catch, continue; end
    if numel(pos) ~= 4 || any(~isfinite(pos)), continue; end
    out = any(pos(1:2) < -tol) || any(pos(1:2) + pos(3:4) > 1 + tol);
    layout.legends(end+1) = struct('index', k, 'bbox_norm', pos, ...
        'bbox_px', [pos(1) * figW, pos(2) * figH, pos(3) * figW, pos(4) * figH]);
    if out
        layout.issues{end+1} = sprintf('legend %d 包围盒越界：norm=[%s]', ...
            k, mat2str(pos, 3)); %#ok<AGROW>
    end
end

% Pairwise overlap between adjacent axes' full (TightInset) boxes. A small
% overlap can be normal for shared borders; require > 0.1% area to report.
for i = 1:numel(layout.axes)
    for j = i + 1:numel(layout.axes)
        a = layout.axes(i).bbox_norm;
        b = layout.axes(j).bbox_norm;
        x0 = max(a(1), b(1)); y0 = max(a(2), b(2));
        x1 = min(a(1) + a(3), b(1) + b(3));
        y1 = min(a(2) + a(4), b(2) + b(4));
        if x1 > x0 && y1 > y0
            area = (x1 - x0) * (y1 - y0);
            if area > 1e-3
                layout.overlaps{end+1} = sprintf('axes %d/%d 包围盒重叠 area=%.4f', ...
                    i, j, area); %#ok<AGROW>
                layout.issues{end+1} = layout.overlaps{end}; %#ok<AGROW>
            end
        end
    end
end

if doPrint
    fprintf('[plot-layout] figure %s px=%dx%d axes=%d issues=%d\n', ...
        figureName(fig), figW, figH, numel(layout.axes), numel(layout.issues));
    for k = 1:numel(layout.axes)
        a = layout.axes(k);
        fprintf('  axes %d bbox_norm=[%.3f %.3f %.3f %.3f] bbox_px=[%.1f %.1f %.1f %.1f]%s\n', ...
            a.index, a.bbox_norm, a.bbox_px, ternary(a.out_of_bounds, ' OUT', ''));
        if ~isempty(a.data_bbox)
            fprintf('    data_bbox x=[%.6g %.6g] y=[%.6g %.6g]\n', ...
                a.data_bbox.x, a.data_bbox.y);
        end
    end
    for k = 1:numel(layout.legends)
        l = layout.legends(k);
        fprintf('  legend %d bbox_norm=[%.3f %.3f %.3f %.3f]\n', ...
            l.index, l.bbox_norm);
    end
    for k = 1:numel(layout.issues)
        fprintf('  issue: %s\n', layout.issues{k});
    end
end
end

function name = figureName(fig)
name = '';
try, name = char(fig.Name); catch, end
if isempty(name), name = '(unnamed)'; end
end

function bb = dataBounds(ax)
%DATABOUNDS Finite data bbox of line/scatter children (for clipping checks).
bb = [];
xall = [];
yall = [];
try
    children = ax.Children;
catch
    return
end
for k = 1:numel(children)
    h = children(k);
    try
        typ = lower(char(h.Type));
    catch
        continue
    end
    if ~any(strcmp(typ, {'line', 'scatter', 'stair', 'errorbar'}))
        continue
    end
    try
        x = double(h.XData(:));
        y = double(h.YData(:));
        good = isfinite(x) & isfinite(y);
        if any(good)
            xall = [xall; x(good)]; %#ok<AGROW>
            yall = [yall; y(good)]; %#ok<AGROW>
        end
    catch
    end
end
if ~isempty(xall)
    bb = struct('x', [min(xall), max(xall)], 'y', [min(yall), max(yall)], ...
        'n', numel(xall));
end
end

function v = getOpt(s, f, d)
if isstruct(s) && isfield(s, f), v = s.(f); else, v = d; end
end

function out = ternary(cond, a, b)
if cond, out = a; else, out = b; end
end
