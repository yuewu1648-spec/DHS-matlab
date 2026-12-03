function lim = phaseLimits(x, y, opts)
%PHASELIMITS  Compute phase-portrait axis limits that never clip the trajectory.
%   lim = bma.plot.phaseLimits(x, y, opts)
%
%   A limit cycle drawn outside the axis frame looks like two open arcs; this
%   helper makes the data bounding box the source of truth. By default the
%   limits cover every finite (x,y) point plus a small margin. If requested
%   limits (e.g. copied from a literature figure) would cut the trajectory,
%   they are widened to the data box and lim.expanded is true; pass
%   opts.allow_clip=true only for an intentional zoom panel.
%
%   Returns a struct:
%     xlim, ylim   1x2 axis limits (padded when not requested)
%     axis         [xlim ylim], ready for axis()
%     data_bbox    struct with x=[min max], y=[min max], n
%     requested    requested limits (empty fields when not supplied)
%     expanded     true when a requested limit was widened to avoid clipping
%     clipped      true when the final limits still cut the trajectory
%                  (only possible with opts.allow_clip=true)
%     pad          padding fraction used
%     note         Chinese summary suitable for artifacts/reports
%
%   Options (camelCase aliases accepted):
%     pad          padding fraction of each span, default 0.04
%     xlim, ylim   requested limits; widened unless allow_clip
%     allow_clip   default false; true keeps requested limits verbatim
if nargin < 3 || isempty(opts)
    opts = struct();
end
x = double(x(:));
y = double(y(:));
if numel(x) ~= numel(y)
    error('bma:plot:phaseLimitsSize', '相图轴范围需要等长的 x/y，当前为 %d vs %d。', numel(x), numel(y));
end
good = isfinite(x) & isfinite(y);
if nnz(good) < 2
    error('bma:plot:phaseLimitsEmpty', '相图轴范围至少需要两个有限的 (x,y) 点。');
end
x = x(good);
y = y(good);

pad = getAny(opts, {'pad', 'padding'}, 0.04);
if ~isnumeric(pad) || ~isscalar(pad) || ~isfinite(pad)
    pad = 0.04;
end
pad = max(0, min(0.5, double(pad)));
allowClip = getAny(opts, {'allow_clip', 'allowClip'}, false);
if isempty(allowClip)
    allowClip = false;
else
    allowClip = all(logical(allowClip(:)));
end

xData = [min(x), max(x)];
yData = [min(y), max(y)];
lim = struct();
lim.pad = pad;
lim.data_bbox = struct('x', xData, 'y', yData, 'n', numel(x));
lim.requested = struct();
lim.expanded = false;
lim.xlim = bma.plot.internal.paddedRange(x, pad);
lim.ylim = bma.plot.internal.paddedRange(y, pad);

xreq = readLimit(opts, {'xlim', 'x_lim', 'xLim'}, 'xlim');
yreq = readLimit(opts, {'ylim', 'y_lim', 'yLim'}, 'ylim');
if ~isempty(xreq)
    lim.requested.xlim = xreq;
    [lim.xlim, didExpand] = applyRequest(lim.xlim, xreq, xData, allowClip);
    lim.expanded = lim.expanded || didExpand;
end
if ~isempty(yreq)
    lim.requested.ylim = yreq;
    [lim.ylim, didExpand] = applyRequest(lim.ylim, yreq, yData, allowClip);
    lim.expanded = lim.expanded || didExpand;
end
lim.axis = [lim.xlim, lim.ylim];
tolx = 1e-9 * max(1, xData(2) - xData(1));
toly = 1e-9 * max(1, yData(2) - yData(1));
lim.clipped = lim.xlim(1) > xData(1) + tolx || lim.xlim(2) < xData(2) - tolx || ...
    lim.ylim(1) > yData(1) + toly || lim.ylim(2) < yData(2) - toly;
lim.note = buildNote(lim);
end

% ======================================================================
function r = readLimit(opts, names, label)
r = getAny(opts, names, []);
if isempty(r)
    return
end
r = double(r(:).');
if numel(r) ~= 2 || any(~isfinite(r))
    error('bma:plot:phaseLimitsRange', '%s 必须是两个有限数值，当前为 %s。', ...
        label, mat2str(r));
end
if r(1) > r(2)
    r = fliplr(r);
end
if r(1) == r(2)
    scale = max(1, abs(r(1)));
    r = [r(1) - 0.05 * scale, r(2) + 0.05 * scale];
end
end

function [lim, expanded] = applyRequest(padded, requested, data, allowClip)
%APPLYREQUEST Keep an exact requested range when it covers the data; otherwise
% widen to the padded data box (this is the anti-clipping rule).
expanded = false;
if allowClip
    lim = requested;
    return
end
tol = 1e-9 * max(1, data(2) - data(1));
if requested(1) <= data(1) + tol && requested(2) >= data(2) - tol
    lim = requested;              % covers the data: respect exact reproduction
    return
end
lim = [min(padded(1), requested(1)), max(padded(2), requested(2))];
expanded = true;
end

function s = buildNote(lim)
if lim.clipped
    s = sprintf(['opts.allow_clip=true：保留请求轴范围，部分轨迹/极限环会被切掉。' ...
        'x=[%.6g, %.6g]，y=[%.6g, %.6g]（数据 x=[%.6g, %.6g]，y=[%.6g, %.6g]）。'], ...
        lim.xlim(1), lim.xlim(2), lim.ylim(1), lim.ylim(2), ...
        lim.data_bbox.x(1), lim.data_bbox.x(2), ...
        lim.data_bbox.y(1), lim.data_bbox.y(2));
elseif lim.expanded
    s = sprintf(['请求的轴范围会切掉轨迹/极限环，已按数据包围盒扩展：' ...
        'x=[%.6g, %.6g]，y=[%.6g, %.6g]（数据 x=[%.6g, %.6g]，y=[%.6g, %.6g]）。'], ...
        lim.xlim(1), lim.xlim(2), lim.ylim(1), lim.ylim(2), ...
        lim.data_bbox.x(1), lim.data_bbox.x(2), ...
        lim.data_bbox.y(1), lim.data_bbox.y(2));
else
    s = sprintf(['轴范围覆盖全部轨迹：x=[%.6g, %.6g]，y=[%.6g, %.6g]' ...
        '（数据 x=[%.6g, %.6g]，y=[%.6g, %.6g]）。'], ...
        lim.xlim(1), lim.xlim(2), lim.ylim(1), lim.ylim(2), ...
        lim.data_bbox.x(1), lim.data_bbox.x(2), ...
        lim.data_bbox.y(1), lim.data_bbox.y(2));
end
end

function v = getAny(s, names, default)
v = default;
for k = 1:numel(names)
    if isfield(s, names{k}) && ~isempty(s.(names{k}))
        v = s.(names{k});
        return
    end
end
end
