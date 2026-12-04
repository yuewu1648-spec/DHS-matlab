function layout = checkFigure(fig, opts)
%CHECKFIGURE 打印/返回当前 figure 的 axes/legend 包围盒，供自定义绘图使用。
%   layout = bma.plot.checkFigure(fig, opts)
%
% 习惯用法（PNAS 相图这类自写脚本）：
%   1) 先算数据 bbox，并用 xlim/ylim 覆盖；
%   2) exportgraphics 前调用 bma.plot.checkFigure(fig)；
%   3) 若 issue 非空，调 margin 后再导出，不要凭肉眼判断。
if nargin < 2 || isempty(opts), opts = struct(); end
if ~isfield(opts, 'print') || isempty(opts.print), opts.print = true; end
layout = bma.plot.internal.checkLayout(fig, opts);
if nargout == 0 && isfield(layout, 'issues') && ~isempty(layout.issues)
    warning('bma:plot:layoutIssues', '%d 个布局问题，见上方包围盒输出', numel(layout.issues));
end
end
