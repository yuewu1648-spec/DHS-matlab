function s = resolveIdentifiabilityActions(runDir, resolutions)
%RESOLVEIDENTIFIABILITYACTIONS Apply dispositions to BL-4 actions.
%   s = bma.blind.internal.resolveIdentifiabilityActions(runDir, resolutions)
%
%   resolutions: [{id, status, resolution (>=20 chars unless open), reason?}]
%   status: open|folded|reported_combination|accepted_limitation|not_applicable
%
%   `folded` means the model was rewritten so only the identifiable combination
%   appears; `reported_combination` reports the combination instead of individual
%   CIs; `accepted_limitation` records an impossible/over_budget evidence gap.
s = bma.blind.internal.identifiabilityStatus(runDir);
if ~s.exists
    error('bma:blind:identifiability_missing', ...
        '缺少 %s；先调用 bma_model_identifiability。', s.path);
end
file = s.path;
doc = bma.util.readJson(file);
actions = bma.blind.internal.asStructList(getField(doc, 'actions', {}));
resolutions = bma.blind.internal.asStructList(resolutions);
allowed = {'open', 'folded', 'reported_combination', 'accepted_limitation', 'not_applicable'};
for k = 1:numel(resolutions)
    r = resolutions{k};
    if ~isstruct(r)
        error('bma:blind:identifiability_invalid', 'resolutions(%d) 必须是对象。', k);
    end
    id = strtrim(char(getStr(r, 'id', '')));
    if isempty(id)
        error('bma:blind:identifiability_invalid', 'resolutions(%d) 缺少 action id。', k);
    end
    idx = -1;
    for j = 1:numel(actions)
        if strcmpi(char(getStr(actions{j}, 'id', '')), id)
            idx = j;
            break
        end
    end
    if idx < 0
        error('bma:blind:identifiability_invalid', ...
            '未知的可辨识性动作 id "%s"（共 %d 个）。', id, numel(actions));
    end
    status = lower(strtrim(char(getStr(r, 'status', 'open'))));
    if ~any(strcmp(status, allowed))
        error('bma:blind:identifiability_invalid', ...
            'resolutions(%d).status 必须是 %s。', k, strjoin(allowed, '/'));
    end
    resolution = strtrim(char(getStr(r, 'resolution', '')));
    if ~strcmp(status, 'open') && numel(resolution) < 20
        error('bma:blind:identifiability_invalid', ...
            '动作 %s 关闭时必须给 resolution（≥20 字符：怎么折叠/报告/接受限制）。', id);
    end
    actions{idx}.status = status;
    actions{idx}.resolution = resolution;
    actions{idx}.resolved_at = '';
    if ~strcmp(status, 'open')
        actions{idx}.resolved_at = bma.util.nowIso();
    end
    actions{idx}.reason = strtrim(char(getStr(r, 'reason', ...
        getStr(actions{idx}, 'reason', ''))));
end
doc.actions = actions;
open = 0;
for k = 1:numel(actions)
    if strcmpi(char(getStr(actions{k}, 'status', 'open')), 'open')
        open = open + 1;
    end
end
doc.n_actions = numel(actions);
if isempty(actions)
    doc.status = 'clear';
elseif open == 0
    doc.status = 'resolved';
else
    doc.status = 'open';
end
doc.updated_at = bma.util.nowIso();
bma.util.writeJsonAtomic(file, doc);
s = bma.blind.internal.identifiabilityStatus(runDir);
end

% ---------------------------------------------------------------------------
function v = getStr(s, f, d)
if isstruct(s) && isfield(s, f) && ~isempty(s.(f))
    v = char(string(s.(f)));
else
    v = d;
end
end

function v = getField(s, f, d)
if isstruct(s) && isfield(s, f)
    v = s.(f);
else
    v = d;
end
end
