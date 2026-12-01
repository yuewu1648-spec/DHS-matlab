function out = validateAmbiguities(abstractText, ambiguities, detected)
%VALIDATEAMBIGUITIES Validate BL-1 ambiguity registrations.
%   out = bma.blind.internal.validateAmbiguities(abstractText, ambiguities, detected)
%
%   Every detected ambiguous phrase needs >=2 candidate interpretations and a
%   discriminating experiment. The abstract_quote must literally occur in the
%   abstract (normalized) so the registration cannot be fabricated.
%
%   strict terms (detected{i}.strict) are blocking when missing; other detected
%   terms are advisory (missing list still shows them).
%
%   Returns: entries, missing, missing_strict, errors.
out = struct('entries', {{}}, 'missing', {{}}, 'missing_strict', {{}}, ...
    'errors', {{}});
detected = bma.blind.internal.asStructList(detected);
ambiguities = bma.blind.internal.asStructList(ambiguities);
detMap = struct();
for k = 1:numel(detected)
    detMap.(char(getStr(detected{k}, 'id', sprintf('T%d', k)))) = detected{k};
end
used = {};
entries = {};
for k = 1:numel(ambiguities)
    a = ambiguities{k};
    tag = sprintf('ambiguities[%d]', k - 1);
    if ~isstruct(a)
        out.errors{end + 1} = [tag ': 必须是对象']; %#ok<AGROW>
        continue
    end
    id = strtrim(char(getStr(a, 'id', '')));
    if isempty(id)
        id = sprintf('A%d', numel(used) + 1);
    end
    if any(strcmp(used, id))
        out.errors{end + 1} = [tag ': id 重复 ' id]; %#ok<AGROW>
        continue
    end
    used{end + 1} = id; %#ok<AGROW>
    source = strtrim(char(getStr(a, 'source_term', 'other')));
    if isempty(source)
        source = 'other';
    end
    if ~strcmp(source, 'other') && ~isfield(detMap, source)
        out.errors{end + 1} = sprintf('%s: source_term "%s" 不在扫描到的含糊项中（可用：%s）', ...
            tag, source, strjoin(fieldnames(detMap)', ', ')); %#ok<AGROW>
        continue
    end
    impact = lower(strtrim(char(getStr(a, 'impact', 'high'))));
    if ~any(strcmp(impact, {'high', 'medium', 'low'}))
        out.errors{end + 1} = [tag ': impact 必须是 high/medium/low']; %#ok<AGROW>
        continue
    end
    status = lower(strtrim(char(getStr(a, 'status', 'resolved'))));
    if ~any(strcmp(status, {'resolved', 'open'}))
        out.errors{end + 1} = [tag ': status 必须是 resolved/open']; %#ok<AGROW>
        continue
    end
    quote = strtrim(char(getStr(a, 'abstract_quote', '')));
    nq = bma.blind.internal.normalizeQuoteText(quote);
    if numel(nq) < 8 || isempty(strfind( ...
            bma.blind.internal.normalizeQuoteText(abstractText), nq))
        out.errors{end + 1} = sprintf('%s: abstract_quote 必须逐字出现在摘要中（≥8 字符）', tag); %#ok<AGROW>
        continue
    end
    cands = bma.blind.internal.asStructList(getField(a, 'candidates', {}));
    if numel(cands) < 2
        out.errors{end + 1} = sprintf('%s: 至少需要 2 个候选解释', tag); %#ok<AGROW>
        continue
    end
    candIds = {};
    badCand = '';
    for c = 1:numel(cands)
        cand = cands{c};
        if ~isstruct(cand)
            badCand = sprintf('candidates[%d] 必须是对象', c - 1);
            break
        end
        cid = strtrim(char(getStr(cand, 'id', sprintf('C%d', c))));
        if isempty(cid)
            cid = sprintf('C%d', c);
        end
        interp = strtrim(char(getStr(cand, 'interpretation', '')));
        disc = strtrim(char(getStr(cand, 'discriminating_experiment', '')));
        if numel(interp) < 10
            badCand = sprintf('candidates[%d].interpretation 必须 ≥10 字符', c - 1);
            break
        end
        if numel(disc) < 10
            badCand = sprintf('candidates[%d].discriminating_experiment 必须 ≥10 字符', c - 1);
            break
        end
        candIds{end + 1} = cid; %#ok<AGROW>
    end
    if ~isempty(badCand)
        out.errors{end + 1} = [tag ': ' badCand]; %#ok<AGROW>
        continue
    end
    chosen = strtrim(char(getStr(a, 'chosen', '')));
    if strcmp(status, 'resolved')
        if ~any(strcmp(candIds, chosen))
            out.errors{end + 1} = sprintf('%s: status=resolved 时 chosen 必须是候选 id（%s）', ...
                tag, strjoin(candIds, '/')); %#ok<AGROW>
            continue
        end
        reason = strtrim(char(getStr(a, 'choice_reason', '')));
        if numel(reason) < 20
            out.errors{end + 1} = [tag ': resolved 时必须给 choice_reason（≥20 字符）']; %#ok<AGROW>
            continue
        end
    else
        reason = strtrim(char(getStr(a, 'choice_reason', '')));
        if isempty(reason) && numel(strtrim(char(getStr(a, 'open_reason', '')))) < 20
            out.errors{end + 1} = [tag ': status=open 时必须给 open_reason/choice_reason（≥20 字符）']; %#ok<AGROW>
            continue
        end
    end
    item = a;
    item.id = id;
    item.source_term = source;
    item.impact = impact;
    item.status = status;
    item.abstract_quote = quote;
    item.candidates = cands;
    item.chosen = chosen;
    item.choice_reason = strtrim(char(getStr(a, 'choice_reason', '')));
    item.open_reason = strtrim(char(getStr(a, 'open_reason', '')));
    item.recorded_at = bma.util.nowIso();
    entries{end + 1} = item; %#ok<AGROW>
end
missing = {};
missingStrict = {};
for k = 1:numel(detected)
    did = char(getStr(detected{k}, 'id', ''));
    covered = false;
    for j = 1:numel(entries)
        if strcmpi(char(getStr(entries{j}, 'source_term', '')), did)
            covered = true;
            break
        end
    end
    if ~covered
        missing{end + 1} = did; %#ok<AGROW>
        if getBool(detected{k}, 'strict', false)
            missingStrict{end + 1} = did; %#ok<AGROW>
        end
    end
end
out.entries = entries;
out.missing = missing;
out.missing_strict = missingStrict;
end

% ---------------------------------------------------------------------------
function v = getStr(s, f, d)
if isstruct(s) && isfield(s, f) && ~isempty(s.(f))
    v = char(string(s.(f)));
else
    v = d;
end
end

function v = getBool(s, f, d)
if isstruct(s) && isfield(s, f) && ~isempty(s.(f))
    v = logical(s.(f));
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
