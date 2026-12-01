function r = check(spec, workDir, runDir)
%CHECK Verify model evidence quotes against the run's ingested literature text.
%   r = bma.evidence.check(spec, workDir, runDir)
%
%   spec can be a bma.modelSpec.v1 struct or a JSON path. The run directory is
%   searched for:
%       <run_dir>/literature/<doc_id>/text.txt   (bma_literature_ingest)
%       <run_dir>/blind/refs/<ref_id>/text.txt   (BLIND-LIT reference cache)
%
%   Only evidence entries of type measured/estimated are verified; assumed and
%   fitted entries are reported as skipped. Matching is whitespace/quote/dash
%   normalized and reuses the BLIND-LIT quote checker, so a quote copied from
%   the same text passes while a paraphrase fails.
%
%   Returns:
%     ok, reason, checked, verified, missing, skipped, invalid, n_texts,
%     text_files, entries{location,parameter_id,type,quote,status,doc_id,text_path,suggestion},
%     warnings
%   status: verified | not_found | too_short | invalid | skipped
%
%   This function never throws for a normal "not found"; it reports. It does
%   throw for an unreadable spec/path.

if ischar(spec) || isstring(spec)
    spec = bma.spec.load(char(spec));
end
workDir = char(workDir);
runDir = char(runDir);

r = struct( ...
    'schema', 'bma.evidenceCheck.v1', ...
    'ok', false, ...
    'reason', '', ...
    'checked', 0, ...
    'verified', 0, ...
    'missing', 0, ...
    'skipped', 0, ...
    'invalid', 0, ...
    'n_texts', 0, ...
    'text_files', {{}}, ...
    'entries', {{}}, ...
    'warnings', {{}});

files = discoverTexts(runDir, workDir);
if isempty(files)
    r.reason = 'run_dir 下没有 literature/*/text.txt 或 blind/refs/*/text.txt；先 bma_literature_ingest 或 bma_blind_start';
    r.warnings{end + 1} = r.reason;
    return
end

texts = cell(1, numel(files));
keep = false(1, numel(files));
for k = 1:numel(files)
    try
        texts{k} = bma.util.readText(files(k).path);
        keep(k) = ~isempty(strtrim(texts{k}));
    catch err
        r.warnings{end + 1} = sprintf('读取 %s 失败：%s', files(k).rel, err.message); %#ok<AGROW>
    end
end
files = files(keep);
texts = texts(keep);
r.n_texts = numel(files);
r.text_files = {files.rel};

if isempty(files)
    r.reason = 'literature/.../text.txt 均为空或不可读';
    r.warnings{end + 1} = r.reason;
    return
end

entries = collectEntries(spec);
if isempty(entries)
    r.ok = true;
    r.reason = 'spec 中没有 evidence 条目';
    r.warnings{end + 1} = r.reason;
    return
end

out = cell(1, numel(entries));
for i = 1:numel(entries)
    e = entries{i};
    typ = lower(strtrim(e.type));
    rec = struct('location', e.location, 'parameter_id', e.parameter_id, ...
        'type', typ, 'quote', e.quote, 'status', '', 'doc_id', '', ...
        'text_path', '', 'suggestion', '');

    if ~any(strcmp(typ, {'measured', 'estimated'}))
        rec.status = 'skipped';
        rec.suggestion = sprintf('type=%s 不做文献核验（assumed 需写依据，fitted 需在报告给 CI）', typ);
        r.skipped = r.skipped + 1;
    elseif isempty(strtrim(e.quote))
        rec.status = 'invalid';
        rec.suggestion = 'quote 为空；补逐字引文，或改为 assumed 并写依据';
        r.invalid = r.invalid + 1;
    else
        r.checked = r.checked + 1;
        qn = bma.blind.internal.normalizeQuoteText(e.quote);
        if numel(qn) < 6
            rec.status = 'too_short';
            rec.suggestion = 'quote 太短（<6 字符），请包含足够上下文以便逐字核验';
            r.missing = r.missing + 1;
        else
            found = false;
            for k = 1:numel(files)
                chk = bma.blind.internal.checkQuotes(texts{k}, struct('quote', e.quote));
                if chk.found > 0
                    found = true;
                    rec.status = 'verified';
                    rec.doc_id = files(k).doc_id;
                    rec.text_path = files(k).rel;
                    break
                end
            end
            if found
                r.verified = r.verified + 1;
            else
                rec.status = 'not_found';
                rec.suggestion = '在 run 的 text.txt 中未找到；从原文逐字复制，检查转述/空白/连字符/上下标；找不到就改为 assumed';
                r.missing = r.missing + 1;
            end
        end
    end
    out{i} = rec;
end

r.entries = out;
r.ok = (r.missing == 0 && r.invalid == 0);
if r.checked == 0
    r.warnings{end + 1} = '没有 measured/estimated 证据需要核验（assumed/fitted 被跳过）';
end
if r.missing > 0
    r.warnings{end + 1} = sprintf('%d 条证据未通过核验；报告前必须修正或改为 assumed', r.missing);
end
end

% ---------------------------------------------------------------------------
function files = discoverTexts(runDir, workDir)
files = struct('path', {}, 'rel', {}, 'doc_id', {});
patterns = { ...
    fullfile(runDir, 'literature', '*', 'text.txt'), ...
    fullfile(runDir, 'blind', 'refs', '*', 'text.txt')};
seen = containers.Map('KeyType', 'char', 'ValueType', 'logical');
for p = 1:numel(patterns)
    entries = dir(patterns{p});
    for k = 1:numel(entries)
        path = fullfile(entries(k).folder, entries(k).name);
        if isKey(seen, path)
            continue
        end
        seen(path) = true;
        [~, docId] = fileparts(entries(k).folder);
        files(end + 1) = struct( ...
            'path', path, ...
            'rel', bma.util.relPath(workDir, path), ...
            'doc_id', docId); %#ok<AGROW>
    end
end
end

% ---------------------------------------------------------------------------
function entries = collectEntries(spec)
entries = {};
params = asList(getField(spec, 'parameters', []));
for i = 1:numel(params)
    ev = asList(getField(params{i}, 'evidence', []));
    pid = charIf(getField(params{i}, 'id', ''), '');
    for j = 1:numel(ev)
        entries{end + 1} = makeEntry(ev{j}, ...
            sprintf('parameters[%d].evidence[%d]', i - 1, j - 1), pid); %#ok<AGROW>
    end
end
top = asList(getField(spec, 'evidence', []));
for j = 1:numel(top)
    entries{end + 1} = makeEntry(top{j}, sprintf('evidence[%d]', j - 1), ''); %#ok<AGROW>
end
end

% ---------------------------------------------------------------------------
function e = makeEntry(x, location, pid)
e = struct('location', location, 'parameter_id', pid, 'type', '', 'quote', '');
if isstruct(x)
    e.type = charIf(getField(x, 'type', ''), '');
    e.quote = charIf(getField(x, 'quote', ''), '');
end
end

% ---------------------------------------------------------------------------
function items = asList(x)
if isstruct(x)
    items = num2cell(x(:).');
elseif iscell(x)
    items = x(:).';
elseif isempty(x)
    items = {};
else
    items = {x};
end
end

function v = getField(s, f, d)
if isstruct(s) && isfield(s, f) && ~isempty(s.(f))
    v = s.(f);
else
    v = d;
end
end

function v = charIf(x, d)
if ischar(x)
    v = x;
elseif isstring(x) && isscalar(x)
    v = char(x);
else
    v = d;
end
end
