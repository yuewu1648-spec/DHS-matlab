function out = validateEquivalence(entries)
%VALIDATEEQUIVALENCE Validate BL-3 observationally-equivalent rate forms.
%   out = bma.blind.internal.validateEquivalence(entries)
%
%   Each entry compares >=2 algebraic writings of one rate module in the same
%   observed range, with a numeric equivalence error, parameter counts and a
%   parsimony decision. delta_aicc >= 8 must choose the fewest-parameter form.
%
%   Returns: entries (normalized), errors.
out = struct('entries', {{}}, 'errors', {{}});
entries = bma.blind.internal.asStructList(entries);
valid = {};
modules = {};
for k = 1:numel(entries)
    e = entries{k};
    tag = sprintf('equivalence[%d]', k - 1);
    if ~isstruct(e)
        out.errors{end + 1} = [tag ': 必须是对象']; %#ok<AGROW>
        continue
    end
    module = strtrim(char(getStr(e, 'module', '')));
    if length(module) < 3
        out.errors{end + 1} = [tag ': module 必须 ≥3 字符（速率模块/反应 id）']; %#ok<AGROW>
        continue
    end
    if any(strcmpi(modules, module))
        out.errors{end + 1} = sprintf('%s: module 重复 "%s"', tag, module); %#ok<AGROW>
        continue
    end
    variants = bma.blind.internal.asStructList(getField(e, 'variants', {}));
    if numel(variants) < 2
        out.errors{end + 1} = sprintf('%s: 至少需要 2 个观测等价写法', tag); %#ok<AGROW>
        continue
    end
    varIds = {};
    params = [];
    bad = '';
    for v = 1:numel(variants)
        vr = variants{v};
        if ~isstruct(vr)
            bad = sprintf('variants[%d] 必须是对象', v - 1);
            break
        end
        vid = strtrim(char(getStr(vr, 'id', sprintf('V%d', v))));
        expr = strtrim(char(getStr(vr, 'expression', getStr(vr, 'form', ''))));
        np = getNum(vr, 'parameters', NaN);
        if numel(expr) < 10
            bad = sprintf('variants[%d].expression 必须 ≥10 字符', v - 1);
            break
        end
        if ~isfinite(np) || np < 0 || np ~= round(np)
            bad = sprintf('variants[%d].parameters 必须是非负整数', v - 1);
            break
        end
        varIds{end + 1} = vid; %#ok<AGROW>
        params(end + 1) = np; %#ok<AGROW>
    end
    if ~isempty(bad)
        out.errors{end + 1} = [tag ': ' bad]; %#ok<AGROW>
        continue
    end
    eq = getField(e, 'equivalence', struct());
    if ~isstruct(eq)
        out.errors{end + 1} = [tag ': equivalence 必须是对象 {max_rel_error,n_states,range}']; %#ok<AGROW>
        continue
    end
    err = getNum(eq, 'max_rel_error', NaN);
    if ~isfinite(err) || err < 0 || err > 1e-8
        out.errors{end + 1} = sprintf('%s: equivalence.max_rel_error 必须在 [0,1e-8]（实际 %g）', ...
            tag, err); %#ok<AGROW>
        continue
    end
    nstates = getNum(eq, 'n_states', 0);
    if nstates < 1
        out.errors{end + 1} = sprintf('%s: equivalence.n_states 必须 ≥1', tag); %#ok<AGROW>
        continue
    end
    rng = strtrim(char(getStr(eq, 'range', '')));
    if numel(rng) < 3
        out.errors{end + 1} = sprintf('%s: equivalence.range 必须写明比较的观测/状态范围', tag); %#ok<AGROW>
        continue
    end
    selected = strtrim(char(getStr(e, 'selected', '')));
    if ~any(strcmp(varIds, selected))
        out.errors{end + 1} = sprintf('%s: selected 必须是 variants 的 id（%s）', ...
            tag, strjoin(varIds, '/')); %#ok<AGROW>
        continue
    end
    delta = getNum(e, 'delta_aicc', NaN);
    if ~isfinite(delta) || delta < 0
        out.errors{end + 1} = sprintf('%s: delta_aicc 必须是非负数（同优度下的 AICc 差）', tag); %#ok<AGROW>
        continue
    end
    selIdx = find(strcmp(varIds, selected), 1);
    minParams = min(params);
    reason = strtrim(char(getStr(e, 'choice_reason', getStr(e, 'reason', ''))));
    if delta >= 8
        if params(selIdx) > minParams
            out.errors{end + 1} = sprintf( ...
                '%s: delta_aicc=%.1f≥8 时必须选参数最少的写法（最少 %d 个）', ...
                tag, delta, minParams); %#ok<AGROW>
            continue
        end
    elseif numel(reason) < 30
        out.errors{end + 1} = sprintf('%s: delta_aicc<8 时必须给 choice_reason（≥30 字符）', tag); %#ok<AGROW>
        continue
    end
    item = e;
    item.module = module;
    item.variants = variants;
    item.selected = selected;
    item.delta_aicc = delta;
    item.choice_reason = reason;
    item.param_counts = params;
    item.min_parameters = minParams;
    item.recorded_at = bma.util.nowIso();
    valid{end + 1} = item; %#ok<AGROW>
    modules{end + 1} = module; %#ok<AGROW>
end
out.entries = valid;
end

% ---------------------------------------------------------------------------
function v = getNum(s, f, d)
if isstruct(s) && isfield(s, f) && ~isempty(s.(f)) && isnumeric(s.(f))
    v = double(s.(f));
elseif isstruct(s) && isfield(s, f) && ~isempty(s.(f))
    v = str2double(char(string(s.(f))));
    if ~isfinite(v)
        v = d;
    end
else
    v = d;
end
end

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
