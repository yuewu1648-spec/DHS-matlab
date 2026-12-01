function out = validateCoupledSpeciesRegistry(text, entries, vocab)
%VALIDATECOUPLEDSPECIESREGISTRY Validate BL-2 algebraic-coupled species list.
%   out = bma.blind.internal.validateCoupledSpeciesRegistry(text, entries, vocab)
%
%   `text` is abstract + question + success criteria. The configurable
%   vocabulary detects pool species; strict entries (core phosphate pools by
%   default) block when missing, advisory entries are reported only.
%
%   Returns: detected, entries (normalized), missing, missing_strict, errors.
out = struct('detected', {{}}, 'entries', {{}}, 'missing', {{}}, ...
    'missing_strict', {{}}, 'errors', {{}});
if nargin < 3
    vocab = bma.blind.internal.blindVocabulary();
end
detected = bma.blind.internal.scanCoupledSpecies(text, vocab);
out.detected = detected;
entries = bma.blind.internal.asStructList(entries);
valid = {};
ids = {};
for k = 1:numel(entries)
    e = entries{k};
    tag = sprintf('coupled_species[%d]', k - 1);
    if ~isstruct(e)
        out.errors{end + 1} = [tag ': 必须是对象']; %#ok<AGROW>
        continue
    end
    id = strtrim(char(getStr(e, 'id', '')));
    if isempty(id)
        out.errors{end + 1} = [tag ': 缺少 id']; %#ok<AGROW>
        continue
    end
    if any(strcmp(ids, id))
        out.errors{end + 1} = [tag ': id 重复 ' id]; %#ok<AGROW>
        continue
    end
    ids{end + 1} = id; %#ok<AGROW>
    definition = strtrim(char(getStr(e, 'definition', '')));
    if numel(definition) < 5
        out.errors{end + 1} = sprintf('%s: definition 必须 ≥5 字符', tag); %#ok<AGROW>
        continue
    end
    unit = strtrim(char(getStr(e, 'unit', '')));
    if isempty(unit)
        out.errors{end + 1} = sprintf('%s: unit 不能为空', tag); %#ok<AGROW>
        continue
    end
    basis = lower(strtrim(char(getStr(e, 'basis', ''))));
    if ~any(strcmp(basis, {'conservation', 'fast_equilibrium', 'pool', 'other'}))
        out.errors{end + 1} = sprintf('%s: basis 必须是 conservation/fast_equilibrium/pool/other', tag); %#ok<AGROW>
        continue
    end
    scope = lower(strtrim(char(getStr(e, 'identifiability_scope', ''))));
    if ~any(strcmp(scope, {'combination_only', 'identifiable'}))
        out.errors{end + 1} = sprintf('%s: identifiability_scope 必须是 combination_only/identifiable', tag); %#ok<AGROW>
        continue
    end
    item = e;
    item.id = id;
    item.definition = definition;
    item.unit = unit;
    item.basis = basis;
    item.identifiability_scope = scope;
    item.appears_in = asCellstr(getField(e, 'appears_in', {}));
    item.notes = strtrim(char(getStr(e, 'notes', '')));
    item.recorded_at = bma.util.nowIso();
    valid{end + 1} = item; %#ok<AGROW>
end
missing = {};
missingStrict = {};
for k = 1:numel(detected)
    did = char(getStr(detected{k}, 'id', ''));
    if ~any(strcmp(ids, did))
        missing{end + 1} = did; %#ok<AGROW>
        if getBool(detected{k}, 'strict', false)
            missingStrict{end + 1} = did; %#ok<AGROW>
        end
    end
end
out.entries = valid;
out.missing = missing;
out.missing_strict = missingStrict;
end

% ---------------------------------------------------------------------------
function c = asCellstr(v)
if isempty(v)
    c = {};
elseif iscell(v)
    c = cellfun(@char, v(:)', 'UniformOutput', false);
elseif ischar(v)
    c = {char(v)};
else
    c = {char(string(v))};
end
end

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
