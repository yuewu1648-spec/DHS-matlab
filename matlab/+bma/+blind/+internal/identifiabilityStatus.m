function s = identifiabilityStatus(runDir)
%IDENTIFIABILITYSTATUS Read BL-4 identifiability_actions.json summary.
%   s = bma.blind.internal.identifiabilityStatus(runDir)
%
%   Returns: exists, path, total, open, resolved, status, actions (raw).
s = struct('exists', false, 'path', '', 'total', 0, 'open', 0, ...
    'resolved', 0, 'status', 'missing', 'actions', {{}});
file = fullfile(char(runDir), 'artifacts', 'identifiability_actions.json');
s.path = file;
if ~isfile(file)
    return
end
s.exists = true;
try
    doc = bma.util.readJson(file);
catch
    s.status = 'corrupt';
    return
end
actions = {};
if isstruct(doc) && isfield(doc, 'actions')
    actions = bma.blind.internal.asStructList(doc.actions);
end
s.actions = actions;
s.total = numel(actions);
for k = 1:numel(actions)
    st = lower(strtrim(char(getStr(actions{k}, 'status', 'open'))));
    if strcmp(st, 'open')
        s.open = s.open + 1;
    else
        s.resolved = s.resolved + 1;
    end
end
if s.total == 0
    s.status = 'clear';
elseif s.open == 0
    s.status = 'resolved';
else
    s.status = 'open';
end
end

% ---------------------------------------------------------------------------
function v = getStr(s, f, d)
if isstruct(s) && isfield(s, f) && ~isempty(s.(f))
    v = char(string(s.(f)));
else
    v = d;
end
end
