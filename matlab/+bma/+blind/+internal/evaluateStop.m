function st = evaluateStop(p, runDir)
%EVALUATESTOP Decide whether the blind protocol may stop modeling.
%   st = bma.blind.internal.evaluateStop(p)
%   st = bma.blind.internal.evaluateStop(p, runDir)
%
%   Stop is allowed only when: the question/goal is recorded; every reference is
%   read or covered by a closed impossible/over_budget issue; the minimum number
%   of self-check rounds ran; no issue is open; every impossible/over_budget
%   closure carries the required justification; BL-1 ambiguities, BL-2 coupled
%   species, BL-3 equivalence classes and BL-4 identifiability actions are all
%   resolved; and the model is frozen.
if nargin < 2
    runDir = '';
end
refs = p.references;
cov = bma.blind.internal.computeCoverage(refs);
issues = bma.blind.internal.asStructList(p.selfcheck.issues);
rounds = numel(p.selfcheck.rounds);
minR = double(p.options.min_rounds);
newRules = bma.blind.internal.rulesAtLeast(p, '0.18.0');
if newRules
    roundsSmall = numel(p.selfcheck.small_rounds);
    roundsLarge = numel(p.selfcheck.large_rounds);
    smallSinceLarge = roundsSmall;
    if ~isempty(p.selfcheck.large_rounds)
        smallSinceLarge = roundsSmall - double(getField( ...
            p.selfcheck.large_rounds{end}, 'small_rounds_total', 0));
    end
    minSmall = double(p.options.min_small_rounds);
    minLarge = double(p.options.min_large_rounds);
else
    roundsSmall = rounds;
    roundsLarge = 0;
    smallSinceLarge = 0;
    minSmall = minR;
    minLarge = 0;
end
reasons = {};

q = '';
if isfield(p, 'question') && isstruct(p.question)
    q = strtrim(char(getStr(p.question, 'question', '')));
end
if isempty(q)
    reasons{end + 1} = '建模问题/目标尚未记录（bma_blind_check action:"goal"）'; %#ok<AGROW>
end

% ---- BL-1..BL-4 gates only apply to protocols created with rules_version>=0.16.0
strictNew = bma.blind.internal.rulesAtLeast(p, '0.16.0');
ambScan = struct('detected', {{}}, 'missing', {{}});
missingAmb = {};
missingAmbAdv = {};
openHigh = {};
missingCoupled = {};
missingCoupledAdv = {};
eqEntries = {};
minEq = 1;
ident = struct('exists', false, 'open', 0, 'total', 0, 'status', 'missing');

% ---- BL-1: abstract ambiguities -----------------------------------------
if strictNew
ambScan = struct('detected', {{}}, 'missing', {{}});
if isstruct(p.question) && isfield(p.question, 'ambiguity_scan') && ...
        isstruct(p.question.ambiguity_scan)
    ambScan = p.question.ambiguity_scan;
end
missingAmb = asCellstr(getField(ambScan, 'missing_strict', {}));
missingAmbAll = asCellstr(getField(ambScan, 'missing', {}));
missingAmbAdv = setdiff(missingAmbAll, missingAmb);
if ~isempty(missingAmb)
    reasons{end + 1} = sprintf( ...
        '摘要检测到 %d 个 strict 含糊表述尚未登记：%s（action:"goal" 的 ambiguities）', ...
        numel(missingAmb), strjoin(missingAmb, ', ')); %#ok<AGROW>
end
openHigh = {};
ambEntries = bma.blind.internal.asStructList(getField(p.question, 'ambiguities', {}));
for k = 1:numel(ambEntries)
    if strcmpi(char(getStr(ambEntries{k}, 'status', '')), 'open') && ...
            strcmpi(char(getStr(ambEntries{k}, 'impact', '')), 'high')
        openHigh{end + 1} = char(getStr(ambEntries{k}, 'id', '')); %#ok<AGROW>
    end
end
if ~isempty(openHigh)
    reasons{end + 1} = sprintf( ...
        '高影响含糊表述仍为 open：%s（需给出候选解释/判别实验，或显式接受限制）', ...
        strjoin(openHigh, ', ')); %#ok<AGROW>
end

% ---- BL-2: coupled species registry -------------------------------------
missingCoupled = asCellstr(getField(getField(p, 'coupled_species', struct()), ...
    'missing_strict', {}));
missingCoupledAll = asCellstr(getField(getField(p, 'coupled_species', struct()), ...
    'missing', {}));
missingCoupledAdv = setdiff(missingCoupledAll, missingCoupled);
if ~isempty(missingCoupled)
    reasons{end + 1} = sprintf( ...
        '代数耦合物种尚未登记：%s（action:"coupled_species"）', ...
        strjoin(missingCoupled, ', ')); %#ok<AGROW>
end

% ---- BL-3: equivalence classes / parsimony ------------------------------
eqEntries = bma.blind.internal.asStructList(getField(p, 'equivalence', {}));
minEq = 1;
if isstruct(p.options) && isfield(p.options, 'min_equivalence_modules') && ...
        ~isempty(p.options.min_equivalence_modules)
    minEq = double(p.options.min_equivalence_modules);
end
if numel(eqEntries) < minEq
    reasons{end + 1} = sprintf( ...
        '速率等价类/简约性证明不足：%d/%d 个模块（action:"equivalence"）', ...
        numel(eqEntries), minEq); %#ok<AGROW>
else
    eqCheck = bma.blind.internal.validateEquivalence(eqEntries);
    if ~isempty(eqCheck.errors)
        reasons{end + 1} = sprintf('等价类登记不合法：%s', ...
            strjoin(eqCheck.errors, '；')); %#ok<AGROW>
    end
end

% ---- BL-4: identifiability actions --------------------------------------
ident = struct('exists', false, 'open', 0, 'total', 0, 'status', 'missing');
if ~isempty(runDir)
    ident = bma.blind.internal.identifiabilityStatus(runDir);
    if ~ident.exists
        reasons{end + 1} = ['缺少 artifacts/identifiability_actions.json：' ...
            '先运行 bma_model_identifiability（BL-4 自动生成）']; %#ok<AGROW>
    elseif ident.open > 0
        reasons{end + 1} = sprintf( ...
            '可辨识性仍有 %d/%d 个 open 动作（action:"identifiability"）', ...
            ident.open, ident.total); %#ok<AGROW>
    end
end
end

if cov.total == 0
    reasons{end + 1} = '参考文献清单为空：全部参考文献必须逐篇登记并核验'; %#ok<AGROW>
elseif cov.read < cov.total
    covered = {};
    for k = 1:numel(issues)
        s = lower(strtrim(char(getStr(issues{k}, 'status', ''))));
        if any(strcmp(s, {'impossible', 'over_budget'}))
            covered = [covered, refsOf(issues{k})]; %#ok<AGROW>
        end
    end
    covered = unique(covered);
    blocking = setdiff(cov.blocking_ids, covered);
    if ~isempty(blocking)
        reasons{end + 1} = sprintf( ...
            '有 %d 篇参考文献未完成核验，且未被 impossible/over_budget 问题覆盖：%s', ...
            numel(blocking), strjoin(blocking, ', ')); %#ok<AGROW>
    end
end
% Anti-formalism: marking a large share of the references as irrelevant is
% usually "read a part and call it done". Allow at most 30% (or 2 entries).
if cov.total >= 4
    allowed = max(2, ceil(0.3 * cov.total));
    if cov.no_modeling > allowed
        reasons{end + 1} = sprintf( ...
            ['有 %d/%d 篇参考文献被标为 no_modeling_content（上限 %d）。' ...
             '这通常意味着只形式主义地翻了部分文献；请补读/补证据，或把它们作为证据缺口写成问题。'], ...
            cov.no_modeling, cov.total, allowed); %#ok<AGROW>
    end
elseif cov.total > 0 && cov.no_modeling == cov.total
    reasons{end + 1} = '全部参考文献都被标为无建模价值：不满足“每篇都要看并提取可用信息”的要求。'; %#ok<AGROW>
end

if newRules
    if bma.blind.internal.rulesAtLeast(p, '0.19.0')
        if roundsLarge < minLarge
            reasons{end + 1} = sprintf( ...
                '大自检干净轮次不足：%d/%d（每个大自检内需嵌套至少 %d 个干净小自检）', ...
                roundsLarge, minLarge, minSmall); %#ok<AGROW>
        end
        for k = 1:numel(p.selfcheck.large_rounds)
            nested = double(getField(p.selfcheck.large_rounds{k}, ...
                'nested_small_rounds', 0));
            if nested < minSmall
                reasons{end + 1} = sprintf( ...
                    '大自检 #%d 内嵌小自检不足：%d/%d（每个大自检自带多轮小自检）', ...
                    k, nested, minSmall); %#ok<AGROW>
            end
        end
    else
        if roundsSmall < minSmall
            reasons{end + 1} = sprintf( ...
                '小自检干净轮次不足：%d/%d（小自检修 error；失败/带 open error 的提交不算轮次）', ...
                roundsSmall, minSmall); %#ok<AGROW>
        end
        if roundsLarge < minLarge
            reasons{end + 1} = sprintf( ...
                '大自检干净轮次不足：%d/%d（大自检修 impossible，可推倒重建模型）', ...
                roundsLarge, minLarge); %#ok<AGROW>
        end
    end
elseif rounds < minR
    reasons{end + 1} = sprintf('自检轮次不足：%d/%d（每轮都要记录检查项与问题）', ...
        rounds, minR); %#ok<AGROW>
end

openIds = {};
badClosed = {};
for k = 1:numel(issues)
    s = lower(strtrim(char(getStr(issues{k}, 'status', 'open'))));
    id = char(getStr(issues{k}, 'id', sprintf('I%d', k)));
    if strcmp(s, 'open')
        openIds{end + 1} = id; %#ok<AGROW>
        continue
    end
    if strcmp(s, 'impossible')
        needData = bma.blind.internal.rulesAtLeast(p, '0.16.0');
        if numel(strtrim(char(getStr(issues{k}, 'reason', '')))) < 80 || ...
                numel(strtrim(char(getStr(issues{k}, 'why_general', '')))) < 60 || ...
                numel(strtrim(char(getStr(issues{k}, 'evidence', '')))) < 20 || ...
                (needData && numel(strtrim(char(getStr(issues{k}, 'data_needed', '')))) < 20) || ...
                (newRules && double(getNum(issues{k}, 'rebuild_attempts', 0)) < 1)
            badClosed{end + 1} = id; %#ok<AGROW>
        end
    elseif strcmp(s, 'over_budget')
        [okBudget, ~] = validBudget(getField(issues{k}, 'budget', struct()));
        if ~okBudget || numel(strtrim(char(getStr(issues{k}, 'reason', '')))) < 80 || ...
                numel(strtrim(char(getStr(issues{k}, 'evidence', '')))) < 20 || ...
                (newRules && double(getNum(issues{k}, 'rebuild_attempts', 0)) < 1)
            badClosed{end + 1} = id; %#ok<AGROW>
        end
    end
end
if ~isempty(openIds)
    reasons{end + 1} = sprintf('仍有 %d 个未封闭问题：%s', ...
        numel(openIds), strjoin(openIds, ', ')); %#ok<AGROW>
end
if ~isempty(badClosed)
    reasons{end + 1} = sprintf( ...
        ['以下问题以 impossible/over_budget 关闭但论证不足（impossible 需 reason≥80、' ...
         'why_general≥60、evidence≥20；over_budget 需预算 ≥2× 且 reason/evidence 齐全）：%s'], ...
        strjoin(badClosed, ', ')); %#ok<AGROW>
end

if ~p.model.frozen || numel(p.model.versions) == 0
    reasons{end + 1} = '模型尚未冻结（bma_blind_check action:"freeze"）'; %#ok<AGROW>
end

st = struct();
st.can_stop = isempty(reasons);
st.reasons = reasons;
st.coverage = cov;
st.rounds = rounds;
st.min_rounds = minR;
st.small_rounds = roundsSmall;
st.large_rounds = roundsLarge;
st.small_since_large = smallSinceLarge;
st.per_large_small = bma.blind.internal.rulesAtLeast(p, '0.19.0');
st.min_small_rounds = minSmall;
st.min_large_rounds = minLarge;
st.attempts = numel(p.selfcheck.attempts);
st.model_rebuilds = double(getField(p.selfcheck, 'model_rebuilds', 0));
st.issues = bma.blind.internal.issueStats(issues);
st.model = struct('frozen', logical(p.model.frozen), ...
    'current', double(p.model.current), 'versions', numel(p.model.versions));
st.ambiguities = struct('missing', {missingAmb}, 'open_high', {openHigh}, ...
    'missing_advisory', {missingAmbAdv}, ...
    'detected', numel(getField(ambScan, 'detected', {})));
st.coupled_species = struct('missing', {missingCoupled}, ...
    'missing_advisory', {missingCoupledAdv}, ...
    'entries', numel(bma.blind.internal.asStructList(getField( ...
    getField(p, 'coupled_species', struct()), 'entries', {}))));
st.equivalence = struct('modules', numel(eqEntries), 'min_modules', minEq);
st.identifiability = struct('exists', ident.exists, 'open', ident.open, ...
    'total', ident.total, 'status', ident.status);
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

% ---------------------------------------------------------------------------
function ids = refsOf(issue)
ids = {};
v = getField(issue, 'covers_references', {});
if isempty(v)
    return
end
if ischar(v) || isstring(v)
    ids = {char(v)};
elseif iscell(v)
    for k = 1:numel(v)
        ids{end + 1} = char(string(v{k})); %#ok<AGROW>
    end
end
end

function [ok, reason] = validBudget(b)
ok = false;
reason = '';
if ~isstruct(b) || ~isfield(b, 'spent_s') || ~isfield(b, 'limit_s')
    reason = 'missing_budget';
    return
end
spent = double(b.spent_s);
limit = double(b.limit_s);
if ~isfinite(spent) || ~isfinite(limit) || limit <= 0
    reason = 'invalid_budget';
    return
end
if spent < 2 * limit
    reason = 'not_grossly_over_budget';
    return
end
ok = true;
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

function v = getNum(s, f, d)
v = getField(s, f, d);
if isempty(v) || ~isnumeric(v)
    v = d;
else
    v = double(v);
end
end
