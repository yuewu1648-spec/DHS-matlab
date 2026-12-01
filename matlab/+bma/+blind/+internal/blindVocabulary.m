function v = blindVocabulary(override)
%BLINDVOCABULARY Configurable BL-1/BL-2 trigger and coupled-species vocabulary.
%   v = bma.blind.internal.blindVocabulary()
%   v = bma.blind.internal.blindVocabulary(overrideStruct)
%
%   Defaults are generic (not tied to one paper); override lets a run add
%   domain-specific phrases without changing code. A resolved vocabulary is
%   stored in blind/protocol.json so a run is reproducible.
%
%   override fields:
%     ambiguity_terms: [{id, label, phrases:[...] | pattern, impact, strict}]
%     coupled_species: [{id, label, phrases:[...] | pattern, unit, impact, strict}]
%     disable: [ids...]
v = struct('schema', 'bma.blindVocabulary.v1', ...
    'ambiguity', {{}}, 'coupled_species', {{}});
if nargin < 1 || isempty(override)
    override = struct();
end
% Already-resolved vocabulary stored in a protocol: return as-is.
if isstruct(override) && isfield(override, 'schema') && ...
        strcmp(char(override.schema), 'bma.blindVocabulary.v1') && ...
        isfield(override, 'ambiguity') && isfield(override, 'coupled_species')
    v = override;
    v.ambiguity = bma.blind.internal.asStructList(v.ambiguity);
    v.coupled_species = bma.blind.internal.asStructList(v.coupled_species);
    return
end

v.ambiguity = mergeList(defaultAmbiguity(), getList(override, 'ambiguity_terms'), ...
    getList(override, 'disable'), 'ambiguity');
v.coupled_species = mergeList(defaultCoupledSpecies(), getList(override, 'coupled_species'), ...
    getList(override, 'disable'), 'coupled');
end

% ---------------------------------------------------------------------------
function items = mergeList(defaults, extra, disabled, kind)
items = defaults;
for k = 1:numel(extra)
    e = extra{k};
    if ~isstruct(e)
        continue
    end
    id = strtrim(char(getStr(e, 'id', '')));
    if isempty(id)
        id = sprintf('custom_%s_%d', kind, k);
    end
    item = struct();
    item.id = id;
    item.label = strtrim(char(getStr(e, 'label', id)));
    pattern = strtrim(char(getStr(e, 'pattern', '')));
    if isempty(pattern)
        phrases = asCellstr(getField(e, 'phrases', {}));
        if isempty(phrases)
            phrases = {id};
        end
        pattern = phrasesPattern(phrases);
    else
        validatePattern(pattern, id);
    end
    item.pattern = pattern;
    item.impact = lower(strtrim(char(getStr(e, 'impact', 'medium'))));
    if ~any(strcmp(item.impact, {'high', 'medium', 'low'}))
        item.impact = 'medium';
    end
    item.strict = getBool(e, 'strict', strcmp(item.impact, 'high'));
    if strcmp(kind, 'coupled')
        item.unit = strtrim(char(getStr(e, 'unit', '')));
        item.basis_hint = strtrim(char(getStr(e, 'basis_hint', '')));
    end
    idx = -1;
    for j = 1:numel(items)
        if strcmp(char(getStr(items{j}, 'id', '')), id)
            idx = j;
            break
        end
    end
    if idx > 0
        items{idx} = item;
    else
        items{end + 1} = item;
    end
end
disabled = asCellstr(disabled);
if ~isempty(disabled)
    keep = true(1, numel(items));
    for k = 1:numel(items)
        if any(strcmp(disabled, char(getStr(items{k}, 'id', ''))))
            keep(k) = false;
        end
    end
    items = items(keep);
end
end

% ---------------------------------------------------------------------------
function items = defaultAmbiguity()
% Generic under-specification triggers. High-impact phrases block on missing
% registration; medium/low are advisory unless the run makes them strict.
rows = {
    'function_of', '多驱动/函数关系', '(?i)(?:as\s+a\s+function\s+of|function\s+of|\<depends?\s+on\>|\<dependent\s+on\>|\<dependence\s+on\>)', 'high', true
    'delay', '时间延迟/滞后', '(?i)\<(?:time[-\s]?delay|delay(?:ed|s)?|lag(?:ged)?|latency)\>', 'high', true
    'threshold', '阈值/协同/超敏', '(?i)\<(?:thresholds?|cooperativ\w*|sigmoid\w*|hill|ultrasensitiv\w*|bistab\w*|switch[-\s]?like)\>', 'medium', false
    'saturation', '饱和/平台', '(?i)\<(?:saturat\w*|michaelis|plateau(?:s|ed)?)\>', 'medium', false
    'compartment', '房室/池/交换', '(?i)\<(?:two[-\s]?compartment\w*|compartment\w*|two[-\s]?pool|exchange|distribution)\>', 'medium', false
    'feedback', '反馈/适应', '(?i)\<(?:feedback|feed[-\s]?forward|adaptive|adaptation)\>', 'high', true
    'hysteresis', '滞后/记忆', '(?i)\<(?:hysteresis|history[-\s]?dependent|memory)\>', 'medium', false
    'biphasic', '双相/非单调', '(?i)\<(?:biphasic|non[-\s]?monotonic|u[-\s]?shaped)\>', 'medium', false
    };
items = {};
for k = 1:size(rows, 1)
    items{end + 1} = struct('id', rows{k, 1}, 'label', rows{k, 2}, ...
        'pattern', rows{k, 3}, 'impact', rows{k, 4}, 'strict', rows{k, 5}); %#ok<AGROW>
end
end

function items = defaultCoupledSpecies()
% Bioenergetics/redox pools are common blind-modeling traps. Core phosphate
% pools are strict; redox/ion pools are advisory by default, and a run can add
% its own species via vocabulary_json.
rows = {
    'AMP', 'AMP（腺苷一磷酸池）', '(?i)(?:^|[^A-Za-z0-9_])AMP(?:$|[^A-Za-z0-9_])', 'mM', 'high', true
    'PCr', 'PCr（磷酸肌酸池）', '(?i)(?:^|[^A-Za-z0-9_])PCr(?:$|[^A-Za-z0-9_])', 'mM', 'high', true
    'Cr', 'Cr（肌酸池）', '(?i)(?:^|[^A-Za-z0-9_])Cr(?:$|[^A-Za-z0-9_])', 'mM', 'medium', false
    'Pi', 'Pi（无机磷酸池）', '(?i)(?:^|[^A-Za-z0-9_])Pi(?:$|[^A-Za-z0-9_])', 'mM', 'high', true
    'dGATP', 'ATP 水解自由能 ΔG_ATP', '(?i)(?:ΔG[_\s]*ATP|DG[_\s]*\(?\s*ATP|dG[_\s]*ATP|DGATP)', 'kJ/mol', 'high', true
    'PhiDG', '第二驱动力 ΦΔG', '(?i)(?:Φ\s*ΔG|Phi[_\s]*DG|PhiDG|FDG)', 'kJ/mol', 'high', true
    'NADH', 'NADH/NAD+ 氧化还原池', '(?i)(?:NADH(?:\s*/\s*NAD\+?)?|NAD\+)', 'mM', 'medium', false
    'NADPH', 'NADPH/NADP+ 氧化还原池', '(?i)(?:NADPH(?:\s*/\s*NADP\+?)?|NADP\+)', 'mM', 'medium', false
    'GSH', 'GSH/GSSG 氧化还原池', '(?i)(?:GSH(?:\s*/\s*GSSG)?|GSSG)', 'mM', 'medium', false
    'Ca', 'Ca2+ 信号池', '(?i)(?:Ca2\+|Ca\^2\+|calcium)', 'uM', 'low', false
    'Mg', 'Mg2+ 池', '(?i)(?:Mg2\+|Mg\^2\+|magnesium)', 'mM', 'low', false
    };
items = {};
for k = 1:size(rows, 1)
    items{end + 1} = struct('id', rows{k, 1}, 'label', rows{k, 2}, ...
        'pattern', rows{k, 3}, 'impact', rows{k, 5}, ...
        'strict', rows{k, 6}, 'unit', rows{k, 4}, 'basis_hint', ''); %#ok<AGROW>
end
end

% ---------------------------------------------------------------------------
function p = phrasesPattern(phrases)
parts = {};
for k = 1:numel(phrases)
    s = strtrim(char(phrases{k}));
    if isempty(s)
        continue
    end
    e = regexptranslate('escape', s);
    e = strrep(e, ' ', '\s+');
    parts{end + 1} = e; %#ok<AGROW>
end
if isempty(parts)
    p = '(?!)';
else
    p = ['(?i)(?:^|[^A-Za-z0-9_])(' strjoin(parts, '|') ...
        ')(?:$|[^A-Za-z0-9_])'];
end
end

function validatePattern(pattern, id)
try
    regexp('', pattern, 'once');
catch err
    error('bma:blind:vocabulary_invalid', ...
        'vocabulary 项 %s 的正则无法编译：%s', id, err.message);
end
end

% ---------------------------------------------------------------------------
function items = getList(s, f)
items = bma.blind.internal.asStructList(getField(s, f, {}));
end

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
