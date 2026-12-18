function file = writeSummary(workDir, runDir, p, st)
%WRITESUMMARY Write the blind-protocol section for the final report.
%   file = bma.blind.internal.writeSummary(workDir, runDir, p, st)
%   Returns the absolute path; the caller stores its work-relative form.
file = fullfile(runDir, 'blind', 'blind_summary.md');
cov = st.coverage;
issues = bma.blind.internal.asStructList(p.selfcheck.issues);
q = p.question;
lines = {};
lines{end + 1} = '# 盲建模协议与自检记录（BLIND-LIT）';
lines{end + 1} = '';
lines{end + 1} = ['- 主文献：' char(string(p.primary.title))];
lines{end + 1} = ['- 主文献文件：`' char(string(p.primary.source_rel)) '`'];
lines{end + 1} = ['- 主文献 SHA-256：`' char(string(p.primary.sha256)) '`'];
lines{end + 1} = sprintf('- 摘要来源：%s（置信度 %s，%d 字符）', ...
    char(string(p.primary.abstract.source)), ...
    char(string(p.primary.abstract.confidence)), ...
    round(double(p.primary.abstract.chars)));
lines{end + 1} = '- 封印状态：建模期间未读取主文献全文、图、表；仅使用摘要与参考文献。';
lines{end + 1} = '';
lines{end + 1} = '## 建模问题与成功判据';
lines{end + 1} = '';
if isstruct(q) && ~isempty(strtrim(char(getStr(q, 'question', ''))))
    lines{end + 1} = ['**问题/目标**：' char(string(getStr(q, 'question', '')))];
    obj = strtrim(char(getStr(q, 'objective', '')));
    if ~isempty(obj)
        lines{end + 1} = '';
        lines{end + 1} = ['**建模目标**：' char(string(obj))];
    end
    sc = asCellstr(getField(q, 'success_criteria', {}));
    if ~isempty(sc)
        lines{end + 1} = '';
        lines{end + 1} = '**成功判据**：';
        for k = 1:numel(sc)
            lines{end + 1} = ['- ' sc{k}];
        end
    end
else
    lines{end + 1} = '（未记录）';
end
lines{end + 1} = '';
lines{end + 1} = '## 参考文献覆盖';
lines{end + 1} = '';
lines{end + 1} = sprintf('- 总数 %d；已核验 %d；有限访问 %d；未处理 %d（%.0f%% 完成）', ...
    cov.total, cov.read, cov.limited, cov.pending, cov.percent);
lines{end + 1} = sprintf('- 深度分布：full_text=%d, abstract_only=%d, citation_only=%d, 未标注=%d', ...
    cov.depths.full_text, cov.depths.abstract_only, ...
    cov.depths.citation_only, cov.depths.none);
if cov.read < cov.total
    lines{end + 1} = ['- 未完成核验：' strjoin(cov.blocking_ids, ', ')];
end
lines{end + 1} = '';
lines{end + 1} = '## 摘要含糊表述（BL-1）';
lines{end + 1} = '';
amb = bma.blind.internal.asStructList(getField(q, 'ambiguities', {}));
if isempty(amb)
    lines{end + 1} = '- 未登记（若摘要检测到含糊表述，stop 会被阻塞）';
else
    lines{end + 1} = '| id | 摘要原句 | 候选数 | 选定 | 影响 | 状态 | 判别实验/理由 |';
    lines{end + 1} = '|---|---|---|---|---|---|---|';
    for k = 1:numel(amb)
        a = amb{k};
        cands = bma.blind.internal.asStructList(getField(a, 'candidates', {}));
        disc = '';
        chosen = char(getStr(a, 'chosen', ''));
        for c = 1:numel(cands)
            if strcmp(char(getStr(cands{c}, 'id', '')), chosen)
                disc = char(getStr(cands{c}, 'discriminating_experiment', ''));
                break
            end
        end
        if isempty(disc)
            disc = char(getStr(a, 'choice_reason', getStr(a, 'open_reason', '')));
        end
        lines{end + 1} = sprintf('| %s | %s | %d | %s | %s | %s | %s |', ...
            tableCell(getStr(a, 'id', '')), tableCell(getStr(a, 'abstract_quote', '')), ...
            numel(cands), tableCell(chosen), tableCell(getStr(a, 'impact', '')), ...
            tableCell(getStr(a, 'status', '')), tableCell(disc));
    end
end
lines{end + 1} = '';
lines{end + 1} = '## 代数耦合物种（BL-2）';
lines{end + 1} = '';
cs = getField(p, 'coupled_species', struct());
csEntries = bma.blind.internal.asStructList(getField(cs, 'entries', {}));
if isempty(csEntries)
    lines{end + 1} = '- 未登记（若摘要/问题提到 AMP/PCr/Pi/ΔG 等池，stop 会被阻塞）';
else
    lines{end + 1} = '| id | 定义 | 单位 | 依据 | 可辨识范围 |';
    lines{end + 1} = '|---|---|---|---|---|';
    for k = 1:numel(csEntries)
        e = csEntries{k};
        lines{end + 1} = sprintf('| %s | %s | %s | %s | %s |', ...
            tableCell(getStr(e, 'id', '')), tableCell(getStr(e, 'definition', '')), ...
            tableCell(getStr(e, 'unit', '')), tableCell(getStr(e, 'basis', '')), ...
            tableCell(getStr(e, 'identifiability_scope', '')));
    end
end
lines{end + 1} = '';
lines{end + 1} = '## 速率等价类与简约性（BL-3）';
lines{end + 1} = '';
eq = bma.blind.internal.asStructList(getField(p, 'equivalence', {}));
if isempty(eq)
    lines{end + 1} = '- 未登记（freeze/stop 会被阻塞）';
else
    lines{end + 1} = '| 模块 | 写法数 | 等价误差 | 选中 | ΔAICc | 参数数 | 理由 |';
    lines{end + 1} = '|---|---|---|---|---|---|---|';
    for k = 1:numel(eq)
        e = eq{k};
        variants = bma.blind.internal.asStructList(getField(e, 'variants', {}));
        np = '';
        for v = 1:numel(variants)
            if strcmp(char(getStr(variants{v}, 'id', '')), char(getStr(e, 'selected', '')))
                np = sprintf('%d', double(getNum(variants{v}, 'parameters', 0)));
            end
        end
        lines{end + 1} = sprintf('| %s | %d | %s | %s | %s | %s | %s |', ...
            tableCell(getStr(e, 'module', '')), numel(variants), ...
            tableCell(fmtNum(getField(getField(e, 'equivalence', struct()), 'max_rel_error', 0))), ...
            tableCell(getStr(e, 'selected', '')), ...
            tableCell(fmtNum(getNum(e, 'delta_aicc', 0))), ...
            tableCell(np), tableCell(getStr(e, 'choice_reason', '')));
    end
end
lines{end + 1} = '';
lines{end + 1} = '## 可辨识性 → 动作（BL-4）';
lines{end + 1} = '';
ident = getField(p, 'identifiability', struct());
lines{end + 1} = sprintf('- 清单：%s；open %d / total %d（%s）', ...
    char(getStr(ident, 'actions_path', '未生成')), ...
    double(getNum(ident, 'open', 0)), double(getNum(ident, 'total', 0)), ...
    char(getStr(ident, 'status', 'missing')));
lines{end + 1} = '';
lines{end + 1} = '## 自检轮次';
lines{end + 1} = '';
rounds = bma.blind.internal.asStructList(p.selfcheck.rounds);
for k = 1:numel(rounds)
    r = rounds{k};
    scope = lower(strtrim(char(getStr(r, 'scope', 'small'))));
    if strcmp(scope, 'large')
        scopeText = '大自检';
    else
        scopeText = '小自检';
    end
    extra = '';
    if strcmp(scope, 'large')
        extra = sprintf('，内嵌小自检 %d 轮', double(getNum(r, 'nested_small_rounds', 0)));
    end
    lines{end + 1} = sprintf('%d. 第 %d 轮 [%s%s]（%s）：%s', k, ...
        double(getNum(r, 'round', k)), scopeText, extra, char(getStr(r, 'at', '')), ...
        mdOneLine(char(getStr(r, 'summary', ''))));
    checks = bma.blind.internal.asStructList(getField(r, 'checks', {}));
    if ~isempty(checks)
        parts = {};
        for c = 1:numel(checks)
            parts{end + 1} = sprintf('%s=%s', ...
                char(getStr(checks{c}, 'name', '?')), ...
                char(getStr(checks{c}, 'result', '?'))); %#ok<AGROW>
        end
        lines{end + 1} = ['   - 检查：' strjoin(parts, '；')];
    end
end
if isempty(rounds)
    lines{end + 1} = '（未记录）';
end
lines{end + 1} = '';
lines{end + 1} = '## 问题台账与关闭理由';
lines{end + 1} = '';
if isempty(issues)
    lines{end + 1} = '（自检未发现问题）';
else
    lines{end + 1} = '| id | 层级 | 严重度 | 类别 | 状态 | 标题 | 关闭理由/修复 |';
    lines{end + 1} = '|---|---|---|---|---|---|---|';
    for k = 1:numel(issues)
        it = issues{k};
        status = char(getStr(it, 'status', 'open'));
        why = '';
        if strcmp(status, 'fixed')
            why = [char(getStr(it, 'fix', '')) '（' char(getStr(it, 'fix_kind', '')) '）'];
        elseif strcmp(status, 'impossible')
            why = ['一般不可解：' char(getStr(it, 'reason', ''))];
            dataNeeded = char(getStr(it, 'data_needed', ''));
            if ~isempty(dataNeeded)
                why = [why '；所需数据：' dataNeeded];
            end
        elseif strcmp(status, 'over_budget')
            why = ['超预算：' char(getStr(it, 'reason', ''))];
        end
        lines{end + 1} = sprintf('| %s | %s | %s | %s | %s | %s | %s |', ...
            tableCell(getStr(it, 'id', '')), ...
            tableCell(getStr(it, 'level', 'error')), ...
            tableCell(getStr(it, 'severity', '')), ...
            tableCell(getStr(it, 'category', '')), tableCell(status), ...
            tableCell(getStr(it, 'title', '')), tableCell(why));
    end
end
lines{end + 1} = '';
lines{end + 1} = '## 停止判定';
lines{end + 1} = '';
stop = p.selfcheck.stop;
lines{end + 1} = sprintf('- 判定：%s（%s）', char(getStr(stop, 'verdict', '')), ...
    char(getStr(stop, 'evaluated_at', '')));
if isfield(st, 'min_large_rounds') && st.min_large_rounds > 0
    if isfield(st, 'per_large_small') && st.per_large_small
        lines{end + 1} = sprintf( ...
            ['- 大自检：%d（要求 ≥%d），每个大自检内嵌 ≥%d 轮干净小自检；' ...
             '总干净小自检：%d；提交尝试：%d；模型重建：%d'], ...
            st.large_rounds, st.min_large_rounds, st.min_small_rounds, ...
            st.small_rounds, st.attempts, st.model_rebuilds);
    else
        lines{end + 1} = sprintf( ...
            '- 小自检：%d（要求 ≥%d）；大自检：%d（要求 ≥%d）；提交尝试：%d；模型重建：%d', ...
            st.small_rounds, st.min_small_rounds, st.large_rounds, st.min_large_rounds, ...
            st.attempts, st.model_rebuilds);
    end
else
    lines{end + 1} = sprintf('- 自检轮次：%d（要求 ≥%d）', st.rounds, st.min_rounds);
end
lines{end + 1} = sprintf('- 模型冻结版本：v%d', st.model.current);
lines{end + 1} = '';
lines{end + 1} = '> 说明：盲建模期间主文献全文未参与建模；解封后的模型对照见 `blind/model_comparison.md`（若已生成）。';
file = char(file);
bma.util.writeTextAtomic(file, strjoin(lines, char(10)));
end

% ---------------------------------------------------------------------------
function s = mdOneLine(s)
s = regexprep(char(s), '\s+', ' ');
end

function s = fmtNum(v)
if isnumeric(v) && isscalar(v) && isfinite(v)
    if v ~= 0 && abs(v) < 1e-3
        s = sprintf('%.2e', v);
    else
        s = sprintf('%.6g', v);
    end
else
    s = char(string(v));
end
end

function s = tableCell(v)
s = regexprep(char(string(v)), '\s+', ' ');
s = strrep(s, '|', '\|');
if numel(s) > 260
    s = [s(1:257) '...'];
end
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

function v = getNum(s, f, d)
if isstruct(s) && isfield(s, f) && ~isempty(s.(f)) && isnumeric(s.(f))
    v = double(s.(f));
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
