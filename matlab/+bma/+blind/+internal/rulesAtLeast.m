function tf = rulesAtLeast(p, target)
%RULESATLEAST Compare a protocol's stored rule version with a target.
%   Old protocols (0.15.x) lack the stricter 0.16 fields, so gates that would
%   otherwise invalidate historical runs are only applied to newer protocols.
cur = '0.15.0';
if isstruct(p) && isfield(p, 'rules_version') && ~isempty(p.rules_version)
    cur = char(string(p.rules_version));
end
tf = compareVersion(cur, char(target)) >= 0;
end

% ---------------------------------------------------------------------------
function c = compareVersion(a, b)
va = parseVersion(a);
vb = parseVersion(b);
c = 0;
for k = 1:3
    if va(k) > vb(k)
        c = 1;
        return
    elseif va(k) < vb(k)
        c = -1;
        return
    end
end
end

function v = parseVersion(s)
v = [0 0 0];
tok = regexp(char(s), '^(\d+)\.(\d+)\.(\d+)', 'tokens', 'once');
if ~isempty(tok)
    v = [str2double(tok{1}), str2double(tok{2}), str2double(tok{3})];
end
end
