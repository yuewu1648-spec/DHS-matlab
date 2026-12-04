function [rel, layout] = exportFig(fig, opts)
%EXPORTFIG 导出 PNG，并在导出前做包围盒检查/记录。
%   [rel, layout] = bma.plot.internal.exportFig(fig, opts)
%   layout 是 checkLayout 的结果；同时写 <png>.layout.json，供 agent/report
%   在导出后读取并打印 axes 包围盒。越界/重叠不会静默通过：会在 MATLAB
%   日志里打印 issue（report/tool 也可读 sidecar）。
if nargin < 2 || isempty(opts)
    opts = struct();
end
doCheck = true;
if isfield(opts, 'layout_check') && ~isempty(opts.layout_check)
    doCheck = logical(opts.layout_check);
end
layout = struct();
if doCheck
    printLayout = false;
    if isfield(opts, 'layout_print') && ~isempty(opts.layout_print)
        printLayout = logical(opts.layout_print);
    end
    try
        layout = bma.plot.internal.checkLayout(fig, struct('print', printLayout));
        if isfield(opts, 'absPath') && ~isempty(opts.absPath)
            sidecar = [char(opts.absPath) '.layout.json'];
            try
                bma.util.writeJsonAtomic(sidecar, layout);
            catch
            end
            layout.sidecar = sidecar;
        end
        if isfield(layout, 'issues') && ~isempty(layout.issues)
            % Always print the concrete issue even when routine bbox printing
            % is disabled; this is the smoke-test signal.
            fprintf('[plot-layout] %d issue(s) before export:\n', numel(layout.issues));
            for k = 1:numel(layout.issues)
                fprintf('  %s\n', layout.issues{k});
            end
        end
    catch err
        layout = struct('issues', {{sprintf('layout check failed: %s', err.message)}});
    end
end
try
    exportgraphics(fig, opts.absPath, 'Resolution', opts.dpi);
catch err
    % 极端情况下退化为 print（仍无显示器依赖）
    print(fig, opts.absPath, '-dpng', sprintf('-r%d', opts.dpi));
    if exist(opts.absPath, 'file') ~= 2
        rethrow(err);
    end
end
if opts.relative
    rel = bma.util.relPath(opts.workDir, opts.absPath);
else
    rel = opts.absPath;
end
end
