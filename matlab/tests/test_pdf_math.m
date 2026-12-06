% test_pdf_math.m — PDF 公式层诊断与高 DPI 裁图（1.7.0）
root = bma.util.projectRoot();
pdf = fullfile(root, 'tests', 'fixtures', 'upgrade', 'pdf', 's00421-002-0676-3.pdf');
assert(isfile(pdf), 'fixture PDF missing: %s', pdf);

outDir = fullfile(root, '.bma', 'test_tmp', 'pdf_math');
if isfolder(outDir), rmdir(outDir, 's'); end

% ---- 1. full diagnosis on a known-broken two-column paper ----------------
out = bma.io.extractPdfMath(pdf, outDir, 'Dpi', 300, 'MaxCrops', 12);
assert(out.ok, 'extractPdfMath failed: %s', out.error);
assert(out.pages_total > 0 && out.pages_scanned > 0, 'page counters not set');
assert(out.broken, 'mojibake formulas must be flagged as broken');
assert(isfield(out.verdicts, 'text_layer_mojibake') || ...
    isfield(out.verdicts, 'formula_structure_loss') || ...
    isfield(out.verdicts, 'two_column_math'), ...
    'verdicts must mention the formula layer problem');
assert(out.crop_count >= 3, 'expected at least 3 equation crops, got %d', out.crop_count);
assert(numel(out.crops) == out.crop_count, 'crop manifest count mismatch');
for k = 1:numel(out.crops)
    c = out.crops(k);
    fp = fullfile(outDir, strrep(c.file, '/', filesep));
    assert(isfile(fp), 'crop file missing: %s', fp);
    info = imfinfo(fp);
    assert(info.Width == c.pixels(1) && info.Height == c.pixels(2), ...
        'crop size mismatch: %s', c.file);
    assert(info.Width > 100 && info.Height > 20, 'crop too small: %s', c.file);
    assert(c.page >= 1 && c.page <= out.pages_total, 'crop page out of range');
end
for f = {out.report_path, out.manifest_path, out.equations_path}
    assert(isfile(f{1}), 'missing artifact: %s', f{1});
end
report = bma.util.readJson(out.report_path);
assert(strcmp(report.schema, 'bma.pdfMath.v1'), 'unexpected report schema');
assert(report.crops == out.crop_count, 'report/manifest crop count mismatch');
stub = bma.util.readText(out.equations_path);
assert(contains(stub, 'crops/') && contains(stub, '$$ ? $$'), ...
    'equations.md is not a usable transcription stub');
assert(~isempty(out.warnings), 'broken formula layer must produce a warning');
fprintf('[PASS] extractPdfMath: broken=%d, %d crop(s), verdicts=%s\n', ...
    out.broken, out.crop_count, strjoin(fieldnames(out.verdicts)', ','));

% ---- 2. page filter ------------------------------------------------------
part = bma.io.extractPdfMath(pdf, fullfile(outDir, 'pages67'), 'Pages', '6-7', ...
    'Dpi', 300, 'MaxCrops', 4);
assert(part.ok && part.pages_scanned == 2, 'Pages filter must scan exactly 2 pages');
assert(part.crop_count >= 2, 'Pages 6-7 must produce equation crops');
fprintf('[PASS] Pages filter: scanned=%d, crops=%d\n', part.pages_scanned, part.crop_count);

% ---- 3. ingest integration (auto diagnosis + warning + fields) -----------
runDir = fullfile(root, '.bma', 'test_tmp', 'pdf_math_ingest');
if isfolder(runDir), rmdir(runDir, 's'); end
doc = bma.io.ingest(pdf, runDir, struct('WorkDir', root, 'MaxEquationCrops', 6));
assert(isfield(doc, 'math_broken') && isfield(doc, 'math_verdicts'), ...
    'ingest must expose math_* fields');
assert(doc.math_broken, 'ingest must flag the broken formula layer');
assert(doc.math_crop_count >= 1, 'ingest must persist equation crops');
assert(~isempty(doc.math_equations_path) && ...
    isfile(fullfile(root, doc.math_equations_path)), 'ingest equations.md missing');
assert(~isempty(doc.math_report_path) && ...
    isfile(fullfile(root, doc.math_report_path)), 'ingest math_report.json missing');
assert(any(contains(doc.warnings, '公式层')), 'ingest must warn about the formula layer');
fprintf('[PASS] ingest: math_broken=%d, crops=%d, stub=%s\n', ...
    doc.math_broken, doc.math_crop_count, doc.math_equations_path);

% ---- 4. clean synthetic PDF must not be flagged --------------------------
cleanPdf = fullfile(root, 'tests', 'fixtures', 'literature', 'enzyme_kinetics', 'paper.pdf');
clean = bma.io.extractPdfMath(cleanPdf, fullfile(outDir, 'clean'), 'MaxCrops', 6);
assert(clean.ok, 'clean PDF diagnosis failed: %s', clean.error);
assert(~clean.broken, 'clean synthetic PDF must not be flagged as broken');
fprintf('[PASS] clean PDF: broken=0, crops=%d\n', clean.crop_count);
