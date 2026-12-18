% test_blind_equations_seal.m — 1.7.2：公式裁图工具不得绕过 BLIND-LIT 封印
%
% 1.7.0 新增的 bma_literature_equations / bma.io.extractPdfMath 会渲染 PDF 页面；
% 如果对主文献调用，等同于把受封印的全文（含公式/图表）泄漏给模型。本测试验证：
%   1) 盲建启动后，extractPdfMath(..., 'RunDir', runDir) 被 BMA_SEALED 拒绝；
%   2) 服务层 literature.equations 同样被拒绝；
%   3) 拒绝发生在渲染之前（不产生 crops / equations.md）。
here = fileparts(mfilename('fullpath'));
root = fileparts(fileparts(here));
addpath(fullfile(root, 'matlab'));

base = tempname;
mkdir(base);
cleaner = onCleanup(@() rmdir(base, 's')); %#ok<NASGU>
work = fullfile(base, 'work');
bma.util.ensureDir(work);
runDir = fullfile(work, '.bma', 'runs', 'r-equations-seal');
bma.util.ensureDir(runDir);
pdf = fullfile(root, 'tests', 'fixtures', 'upgrade', 'pdf', 's00421-002-0676-3.pdf');
assert(isfile(pdf), '缺少测试 PDF：%s', pdf);
abstractPath = fullfile(work, 'abstract.txt');
writeText(abstractPath, ['Formula-layer seal test' newline newline ...
    'Abstract' newline ...
    'We study a transport model as a function of time and ask whether the ' ...
    'surface abundance is controlled by synthesis or degradation.' newline]);
refDir = fullfile(work, 'refs');
bma.util.ensureDir(refDir);
writeText(fullfile(refDir, 'ref1.txt'), ['Reference transport study' newline newline ...
    'Abstract' newline 'Transport decays with a measured time constant of 30 min.' newline]);

r = bma.blind.start(work, runDir, pdf, struct('abstract_path', abstractPath, ...
    'references_dir', refDir, 'min_rounds', 2));
assert(isfield(r, 'primary') && isfield(r.primary, 'abstract_text'), ...
    '盲建启动失败');

outDir = fullfile(runDir, 'literature', 'x', 'equations');
expectError(@() bma.io.extractPdfMath(pdf, outDir, 'Dpi', 72, 'MaxCrops', 1, ...
    'RunDir', runDir), 'sealed', 'extractPdfMath 未遵守盲建封印');
assert(~isfolder(outDir), '被封印的公式裁图仍创建了产物目录');

req = struct('schema', 'bma.rpc.v1', 'id', 'equations-seal', 'work_dir', work);
expectError(@() bma.server.dispatch('literature.equations', ...
    struct('path', pdf, 'run_dir', runDir, 'max_pages', 1, 'max_crops', 1), req), ...
    'sealed', 'literature.equations 未遵守盲建封印');

fprintf('[PASS] BLIND-LIT equations seal: extract + dispatch refused, no crops\n');

function writeText(path, text)
bma.util.ensureDir(fileparts(path));
fid = fopen(path, 'w', 'n', 'UTF-8');
assert(fid > 0, '无法写入 %s', path);
fwrite(fid, text, 'char');
fclose(fid);
end

function expectError(fn, needle, msg)
threw = false;
try
    fn();
catch err
    threw = true;
    assert(contains(lower(err.identifier), lower(needle)) || ...
        contains(lower(err.message), lower(needle)), ...
        '%s：错误码/消息不含 "%s"（实际 %s: %s）', msg, needle, ...
        err.identifier, err.message);
end
assert(threw, '%s：没有抛出错误', msg);
end
