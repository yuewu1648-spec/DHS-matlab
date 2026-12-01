% test_evidence_check.m — verify bma.evidence.check quote verification
% Script test: throws on failure; uses projectRoot, never pwd.
here = fileparts(mfilename('fullpath'));
if isempty(here)
    root = pwd;
else
    root = fileparts(fileparts(here));
end
assert(isfolder(fullfile(root, 'matlab')), '无法定位项目根目录');
addpath(fullfile(root, 'matlab'));

tmpRoot = fullfile(root, '.bma', 'test_tmp', 'evidence_check');
if isfolder(tmpRoot)
    rmdir(tmpRoot, 's');
end
bma.util.ensureDir(tmpRoot);
workDir = tmpRoot;
runDir = fullfile(workDir, 'run');
bma.util.ensureDir(fullfile(runDir, 'literature', 'doc1'));
bma.util.ensureDir(fullfile(runDir, 'literature', 'doc2'));

% Text deliberately contains a line break and typographic characters.
text1 = ['Title: enzyme study', char(10), ...
    'The fitted Km was 12.5 ' char(181) 'M (pH 7.4).' char(10), ...
    'A subsequent line reports kcat = 4.8 s' char(8722) '1.'];
text2 = ['Methods', char(10), ...
    'The Vmax = 0.24 ' char(181) 'M s' char(8722) '1 at 25 ' char(176) 'C.'];
bma.util.writeTextAtomic(fullfile(runDir, 'literature', 'doc1', 'text.txt'), text1);
bma.util.writeTextAtomic(fullfile(runDir, 'literature', 'doc2', 'text.txt'), text2);

% Spec: km found, kcat not found, kdeg assumed (skipped), top-level found.
p1 = struct('id', 'km', 'unit', 'uM', 'value', struct('value', 12.5), ...
    'estimate', true, 'evidence', {{struct('type', 'measured', ...
    'quote', 'Km was 12.5 µM', 'section_id', 'results')}});
p2 = struct('id', 'kcat', 'unit', '1/s', 'value', struct('value', 4.8), ...
    'estimate', true, 'evidence', {{struct('type', 'measured', ...
    'quote', 'kcat = 4.9 s−1', 'section_id', 'results')}});
p3 = struct('id', 'kdeg', 'unit', '1/s', 'value', struct('value', 0.02), ...
    'estimate', true, 'evidence', {{struct('type', 'assumed', ...
    'quote', 'not in the paper', 'note', 'typical protein half-life')}});
spec = struct();
spec.parameters = {p1, p2, p3};
spec.evidence = {struct('type', 'measured', 'quote', 'Vmax = 0.24 µM s−1', ...
    'section_id', 'results')};

r = bma.evidence.check(spec, workDir, runDir);
assert(r.ok == false, '有 not_found 时 ok 必须为 false');
assert(r.n_texts == 2, sprintf('应发现 2 个 text.txt，实际 %d', r.n_texts));
assert(r.checked == 3, sprintf('checked 应为 3，实际 %d', r.checked));
assert(r.verified == 2, sprintf('verified 应为 2，实际 %d', r.verified));
assert(r.missing == 1, sprintf('missing 应为 1，实际 %d', r.missing));
assert(r.skipped == 1, sprintf('skipped 应为 1，实际 %d', r.skipped));
assert(r.invalid == 0, 'invalid 应为 0');
assert(any(contains(r.text_files, 'doc1')) && any(contains(r.text_files, 'doc2')), ...
    'text_files 应包含两个文档');

km = findEntry(r.entries, 'km');
assert(strcmp(km.status, 'verified'), 'km 应 verified');
assert(strcmp(km.doc_id, 'doc1'), 'km 应匹配 doc1');
assert(contains(km.text_path, 'literature/doc1/text.txt'), 'km text_path 应指向 doc1');

kcat = findEntry(r.entries, 'kcat');
assert(strcmp(kcat.status, 'not_found'), 'kcat 应 not_found');
assert(contains(kcat.suggestion, '逐字'), 'not_found 应给出逐字复制建议');

kdeg = findEntry(r.entries, 'kdeg');
assert(strcmp(kdeg.status, 'skipped'), 'kdeg 应 skipped');

% Empty run: no text files -> ok=false with a reason, no throw.
emptyRun = fullfile(workDir, 'empty_run');
bma.util.ensureDir(emptyRun);
r2 = bma.evidence.check(spec, workDir, emptyRun);
assert(r2.ok == false, '没有 text.txt 时 ok 必须为 false');
assert(r2.checked == 0, '没有 text.txt 时 checked 应为 0');
assert(contains(r2.reason, '没有'), '应说明缺少 text.txt');

% Short quote: too_short, counted as missing.
p1.evidence{1}.quote = 'Km';
shortSpec = struct();
shortSpec.parameters = {p1};
r3 = bma.evidence.check(shortSpec, workDir, runDir);
assert(r3.checked == 1, 'short quote 应计入 checked');
assert(r3.missing == 1, 'short quote 应计入 missing');
assert(strcmp(findEntry(r3.entries, 'km').status, 'too_short'), '短 quote 应 too_short');

% Empty evidence list: ok=true with a warning (nothing to verify).
emptySpec = struct('parameters', {{}});
r4 = bma.evidence.check(emptySpec, workDir, runDir);
assert(r4.ok == true, '没有 evidence 时应 ok=true');
assert(~isempty(r4.warnings), '没有 evidence 时应给出 warning');

if isfolder(tmpRoot)
    rmdir(tmpRoot, 's');
end
fprintf('test_evidence_check: PASS\n');

% ---------------------------------------------------------------------------
function e = findEntry(entries, pid)
e = struct('status', '', 'doc_id', '', 'text_path', '', 'suggestion', '');
for k = 1:numel(entries)
    if strcmp(entries{k}.parameter_id, pid)
        e = entries{k};
        return
    end
end
error('bma:test:entryMissing', '未找到参数 %s 的证据条目', pid);
end
