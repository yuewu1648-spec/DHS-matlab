function [dt, info] = cfl(diffusivities, dx, dim, safety)
%CFL Stability-limited explicit step for a d-dimensional 2d+1 point stencil (1.6.0).
%
%   [dt, info] = bma.compute.cfl(D, dx, dim, safety)
%
%   D       vector of diffusion coefficients (same unit as dx^2/time)
%   dx      grid spacing(s); scalar or vector (per dimension)
%   dim     1 | 2 | 3
%   safety  fraction of the theoretical limit (default 0.9)
%
% For u_t = D*lap(u) with an explicit Euler step the von Neumann limit is
%   D*dt/dx^2 * 2*dim <= 2   ->   dt <= dx^2 / (2*dim*D)
% 1.6.3 起默认 safety=0.9：撤销 1.6.0 的 0.45（当时按"dt 收紧"取上限的 45%）。
% 0.9 是这类显式格式的常用取值，反应项实测只占稳定步长的一小部分；
% 需要更保守时显式传 safety。
%
% 1.5.0 had no explicit field engine at all (everything went through the
% implicit PDE Toolbox). 1.6.0 introduces one, so this is the default step
% policy for it: deliberately conservative (small dt).

if nargin < 4 || isempty(safety)
    safety = 0.9;
end
if nargin < 3 || isempty(dim)
    dim = numel(dx);
end
D = double(diffusivities(:));
D = D(isfinite(D) & D > 0);
info = struct('dim', dim, 'safety', safety, 'dx_min', NaN, ...
    'max_diffusivity', 0, 'dt_limit', Inf, 'dt', Inf);
if isempty(D)
    dt = Inf;
    info.dt = Inf;
    return
end
dx = double(dx(:));
dx = dx(dx > 0 & isfinite(dx));
if isempty(dx)
    dt = Inf;
    info.dt = Inf;
    return
end
dxMin = min(dx);
Dmax = max(D);
lim = dxMin^2 / (2 * dim * Dmax);
info.dx_min = dxMin;
info.max_diffusivity = Dmax;
info.dt_limit = lim;
info.dt = safety * lim;
dt = info.dt;
end
