function r = paddedRange(v, pad)
%PADDEDRANGE  Finite min/max of v expanded by pad*span on both sides.
%   r = bma.plot.internal.paddedRange(v, pad)
%
%   Used by the phase-portrait axis guard: axis limits must contain every
%   plotted point, otherwise a limit cycle is drawn as two open arcs.
%   A degenerate span (constant series) falls back to 5% of the value scale.
if nargin < 2 || isempty(pad)
    pad = 0.04;
end
pad = max(0, min(0.5, double(pad)));
v = double(v(:));
v = v(isfinite(v));
if isempty(v)
    r = [0, 1];
    return
end
lo = min(v);
hi = max(v);
span = hi - lo;
if ~isfinite(span) || span <= 0
    scale = max(1, max(abs([lo, hi])));
    r = [lo - 0.05 * scale, hi + 0.05 * scale];
else
    r = [lo - pad * span, hi + pad * span];
end
end
