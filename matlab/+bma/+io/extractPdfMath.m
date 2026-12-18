function out = extractPdfMath(pdfPath, outDir, varargin)
%EXTRACTPDFMATH 渲染 PDF 公式区域，供多模态转录（公式层不可信时的兜底）。
%   out = bma.io.extractPdfMath(pdfPath, outDir)
%   out = bma.io.extractPdfMath(pdfPath, outDir, 'Dpi', 500, 'Pages', '4-9')
%
%   为什么需要：生于数字排版的 PDF 常带坏掉的公式层——数学字体缺 ToUnicode
%   （符号变乱码/被丢弃）、上下标与分数线被打散、LaTeX \overbrace 抽成
%   "z }| {" 碎片、双栏交错、扫描件无文本层。文本层只能用来导航；
%   公式内容以渲染图为准。
%
%   本函数用 PyMuPDF 逐页分类（clean_text / math_text_layer /
%   two_column_math / formula_structure_loss / text_layer_mojibake /
%   scanned_no_text），把公式区域按 DPI 渲染成 PNG，并写出：
%       <outDir>/crops/*.png
%       <outDir>/math_report.json      逐页诊断
%       <outDir>/math_manifest.json    每张裁图（page/bbox/kind/text_guess）
%       <outDir>/equations.md          转录桩（每张图一个 $$ ? $$ 占位）
%
%   Name-Value:
%       MaxPages (0)        最多扫描的页数（0 = 全部）
%       Pages ('')          1 基页范围，如 '4-9' 或 '2,5,7'
%       Dpi (400)           渲染分辨率（小字号上标建议 500-600）
%       MaxCrops (24)       最多裁图数（防止整本论文生成上百张图）
%       ScanCrops (false)   无文本层页面是否按栏切块（配合视觉转录）
%       MinCropPoints (10)  小于该高度的公式块忽略
%       MaxBandPoints (420) 超高公式块按此高度分段渲染
%       Python ('')         指定可导入 PyMuPDF 的 Python
%
%   返回 struct：ok, broken, verdicts, crops, crop_count, pages_total,
%   pages_scanned, report_path, manifest_path, equations_path, out_dir,
%   warnings。缺 Python/PyMuPDF 时 ok=false 且 warnings 说明原因，不抛错，
%   以便 ingest 继续（公式降级为"不可读"，由报告标注）。
if nargin < 1 || isempty(pdfPath)
    error('bma:io:missingPath', 'bma.io.extractPdfMath 需要 PDF 路径。');
end
pdfPath = char(pdfPath);
if nargin < 2 || isempty(outDir)
    [d, base] = fileparts(pdfPath);
    outDir = fullfile(d, [base '_equations']);
end
outDir = char(outDir);

p = inputParser;
p.addParameter('MaxPages', 0, @(x)isnumeric(x) && isscalar(x));
p.addParameter('Pages', '', @(x)ischar(x) || isstring(x));
p.addParameter('Dpi', 400, @(x)isnumeric(x) && isscalar(x));
p.addParameter('MaxCrops', 24, @(x)isnumeric(x) && isscalar(x));
p.addParameter('ScanCrops', false, @(x)islogical(x) || isnumeric(x));
p.addParameter('MinCropPoints', 10, @(x)isnumeric(x) && isscalar(x));
p.addParameter('MaxBandPoints', 420, @(x)isnumeric(x) && isscalar(x));
p.addParameter('Python', '', @(x)ischar(x) || isstring(x));
p.addParameter('RunDir', '', @(x)ischar(x) || isstring(x));
p.parse(varargin{:});
opts = p.Results;

out = struct('ok', false, 'broken', false, 'verdicts', struct(), ...
    'crops', struct([]), 'crop_count', 0, 'pages_total', 0, ...
    'pages_scanned', 0, 'report_path', '', 'manifest_path', '', ...
    'equations_path', '', 'out_dir', outDir, 'warnings', {{}}, 'error', '');

if ~isfile(pdfPath)
    out.warnings{end+1} = sprintf('PDF 不存在：%s', pdfPath);
    out.error = 'file_not_found';
    return
end
% BLIND-LIT: rendering formula crops of the sealed primary would leak its
% contents just like ingest. Keep this check here (defense in depth) in
% addition to the tool dispatch boundary.
if ~isempty(opts.RunDir)
    bma.blind.enforceSeal(char(opts.RunDir), pdfPath);
end
bma.util.ensureDir(outDir);

exe = findPython(char(opts.Python));
if isempty(exe)
    out.warnings{end+1} = ['找不到可导入 PyMuPDF 的 Python；公式区域未渲染。' ...
        '设置 BMA_PYTHON/DSH_PYTHON 或安装 pymupdf。'];
    out.error = 'python_unavailable';
    return
end
script = fullfile(fileparts(mfilename('fullpath')), 'private', 'pdf_math_pymupdf.py');
if ~isfile(script)
    out.warnings{end+1} = sprintf('缺少公式渲染脚本：%s', script);
    out.error = 'script_missing';
    return
end

jsonPath = fullfile(outDir, 'math_stdout.json');
cmd = sprintf(['"%s" "%s" --pdf "%s" --out-dir "%s" --out-json "%s" ' ...
    '--dpi %d --max-crops %d --min-crop-points %g --max-band-points %g'], ...
    exe, script, pdfPath, outDir, jsonPath, ...
    round(opts.Dpi), round(opts.MaxCrops), opts.MinCropPoints, opts.MaxBandPoints);
if ~isempty(strtrim(char(opts.Pages)))
    cmd = sprintf('%s --pages "%s"', cmd, char(opts.Pages));
end
if opts.MaxPages > 0
    cmd = sprintf('%s --max-pages %d', cmd, round(opts.MaxPages));
end
if logical(opts.ScanCrops)
    cmd = [cmd ' --scan-crops'];
end

try
    [status, msg] = system(cmd);
catch err
    out.warnings{end+1} = sprintf('PyMuPDF 公式渲染调用失败：%s', err.message);
    out.error = 'python_call_failed';
    return
end
if status ~= 0 || ~isfile(jsonPath)
    out.warnings{end+1} = sprintf('PyMuPDF 公式渲染失败（exit=%d）：%s', ...
        status, strtrim(msg));
    out.error = 'python_failed';
    return
end
try
    report = bma.util.readJson(fullfile(outDir, 'math_report.json'));
catch err
    out.warnings{end+1} = sprintf('公式诊断报告读取失败：%s', err.message);
    out.error = 'report_unreadable';
    return
end

out.ok = true;
out.broken = logical(getField(report, 'broken', false));
out.pages_total = getField(report, 'pages_total', 0);
out.pages_scanned = getField(report, 'pages_scanned', 0);
out.verdicts = getField(report, 'verdicts', struct());
out.crop_count = getField(report, 'crops', 0);
out.report_path = fullfile(outDir, 'math_report.json');
out.manifest_path = fullfile(outDir, 'math_manifest.json');
out.equations_path = fullfile(outDir, 'equations.md');

manifestFile = fullfile(outDir, 'math_manifest.json');
if isfile(manifestFile)
    try
        manifest = bma.util.readJson(manifestFile);
        out.crops = getField(manifest, 'crops', struct([]));
        if isempty(out.crops) || ~isstruct(out.crops)
            out.crops = struct([]);
        end
    catch err
        out.warnings{end+1} = sprintf('公式裁图清单读取失败：%s', err.message);
    end
end

if out.broken
    out.warnings{end+1} = sprintf(['公式层不可信（%s）：已渲染 %d 张公式裁图到 %s。' ...
        '必须逐张 read_image 转成 LaTeX 并做量纲/极限校验；' ...
        '不要把 text.txt 里的公式文本当成公式内容。'], ...
        verdictSummary(out.verdicts), out.crop_count, out.equations_path);
elseif out.crop_count == 0
    out.warnings{end+1} = '未检测到公式区域；若正文确有公式，请用 Pages 指定页码重试。';
end
end

% ---------------------------------------------------------------------------
function s = verdictSummary(v)
parts = {};
if isstruct(v)
    f = fieldnames(v);
    for k = 1:numel(f)
        n = v.(f{k});
        if isnumeric(n) && n > 0
            parts{end+1} = sprintf('%s=%d', f{k}, n); %#ok<AGROW>
        end
    end
end
if isempty(parts)
    s = 'unknown';
else
    s = strjoin(parts, ', ');
end
end

function exe = findPython(pythonOpt)
%FINDPYTHON Find a Python that can import PyMuPDF. Prefer explicit option,
%then BMA_PYTHON/DSH_PYTHON, pyenv, the DSH runtime, then PATH.
cands = {};
if ~isempty(pythonOpt)
    cands{end+1} = pythonOpt;
end
for v = {'BMA_PYTHON', 'DSH_PYTHON'}
    p = getenv(v{1});
    if ~isempty(p), cands{end+1} = p; end %#ok<AGROW>
end
try
    pe = pyenv;
    if ~isempty(pe.Executable) && pe.Status ~= "NotLoaded"
        cands{end+1} = char(pe.Executable);
    end
catch
end
try
    base = fullfile(getenv('USERPROFILE'), '.dsh', 'dsh-runtimes');
    d = dir(fullfile(base, '*', 'dependencies', 'python', 'python.exe'));
    for k = 1:numel(d)
        cands{end+1} = fullfile(d(k).folder, d(k).name); %#ok<AGROW>
    end
catch
end
try
    [st, txt] = system('where python');
    if st == 0
        lines = regexp(txt, '\r?\n', 'split');
        for k = 1:numel(lines)
            if ~isempty(strtrim(lines{k})), cands{end+1} = strtrim(lines{k}); end %#ok<AGROW>
        end
    end
catch
end
cands = [cands, {'python', 'python3'}];
exe = '';
for k = 1:numel(cands)
    cand = char(cands{k});
    [st, ~] = system(sprintf('"%s" -c "import pymupdf"', cand));
    if st == 0
        exe = cand;
        return
    end
end
end

function v = getField(s, f, d)
if isstruct(s) && isfield(s, f), v = s.(f); else, v = d; end
end
