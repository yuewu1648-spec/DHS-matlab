function p = fillProtocolDefaults(p)
%FILLPROTOCOLDEFAULTS Normalize a decoded protocol document.
%   Guarantees the fields consumed by check/note/reveal exist and that every
%   JSON array is a cell array (appendable) even when jsondecode produced a
%   struct array or [].
if ~isstruct(p)
    p = struct();
end
if ~isfield(p, 'schema') || isempty(p.schema)
    p.schema = 'bma.blindProtocol.v1';
end
if ~isfield(p, 'rules_version') || isempty(p.rules_version)
    % Protocols written before 0.16.0 lack the stricter BL-1..BL-6 fields;
    % keep them loadable and do not retroactively block historical runs.
    p.rules_version = '0.15.0';
end
if ~isfield(p, 'vocabulary') || ~isstruct(p.vocabulary)
    p.vocabulary = bma.blind.internal.blindVocabulary();
else
    p.vocabulary = bma.blind.internal.blindVocabulary(p.vocabulary);
end
if ~isfield(p, 'status') || isempty(p.status)
    p.status = 'sealed';
end
if ~isfield(p, 'created_at') || isempty(p.created_at)
    p.created_at = bma.util.nowIso();
end
if ~isfield(p, 'warnings')
    p.warnings = {};
end
p.warnings = asCellstr(p.warnings);

if ~isfield(p, 'primary') || ~isstruct(p.primary)
    p.primary = struct();
end
if ~isfield(p.primary, 'abstract') || ~isstruct(p.primary.abstract)
    p.primary.abstract = struct('text', '', 'source', '', 'section_id', '', ...
        'confidence', '', 'chars', 0);
end
if ~isfield(p.primary, 'sha256')
    p.primary.sha256 = '';
end
if ~isfield(p.primary, 'source_path')
    p.primary.source_path = '';
end

if ~isfield(p, 'guard') || ~isstruct(p.guard)
    p.guard = struct();
end
if ~isfield(p.guard, 'sealed')
    p.guard.sealed = strcmpi(char(p.status), 'sealed');
end
if ~isfield(p.guard, 'ingest_blocked')
    p.guard.ingest_blocked = logical(p.guard.sealed);
end

if ~isfield(p, 'options') || ~isstruct(p.options)
    p.options = struct();
end
if ~isfield(p.options, 'min_rounds') || isempty(p.options.min_rounds)
    p.options.min_rounds = 3;
end
newRules = bma.blind.internal.rulesAtLeast(p, '0.18.0');
if newRules
    if ~isfield(p.options, 'min_small_rounds') || isempty(p.options.min_small_rounds)
        p.options.min_small_rounds = max(5, double(p.options.min_rounds));
    end
    if ~isfield(p.options, 'min_large_rounds') || isempty(p.options.min_large_rounds)
        p.options.min_large_rounds = 4;
    end
else
    if ~isfield(p.options, 'min_small_rounds') || isempty(p.options.min_small_rounds)
        p.options.min_small_rounds = double(p.options.min_rounds);
    end
    if ~isfield(p.options, 'min_large_rounds') || isempty(p.options.min_large_rounds)
        p.options.min_large_rounds = 0;
    end
end
if ~isfield(p.options, 'budget_seconds') || isempty(p.options.budget_seconds)
    p.options.budget_seconds = 0;
end
if ~isfield(p.options, 'min_equivalence_modules') || isempty(p.options.min_equivalence_modules)
    p.options.min_equivalence_modules = 1;
end

if ~isfield(p, 'question') || ~isstruct(p.question)
    p.question = struct('question', '', 'objective', '', ...
        'success_criteria', {{}}, 'out_of_scope', {{}}, 'recorded_at', '');
end
if ~isfield(p.question, 'success_criteria')
    p.question.success_criteria = {};
end
p.question.success_criteria = asCellstr(p.question.success_criteria);
if ~isfield(p.question, 'out_of_scope')
    p.question.out_of_scope = {};
end
p.question.out_of_scope = asCellstr(p.question.out_of_scope);
if ~isfield(p.question, 'ambiguities')
    p.question.ambiguities = {};
end
p.question.ambiguities = bma.blind.internal.asStructList(p.question.ambiguities);
if ~isfield(p.question, 'ambiguity_scan') || ~isstruct(p.question.ambiguity_scan)
    p.question.ambiguity_scan = struct('detected', {{}}, 'missing', {{}}, ...
        'scanned_at', '');
end
p.question.ambiguity_scan.detected = bma.blind.internal.asStructList( ...
    getFieldOr(p.question.ambiguity_scan, 'detected', {}));
p.question.ambiguity_scan.missing = asCellstr( ...
    getFieldOr(p.question.ambiguity_scan, 'missing', {}));
if ~isfield(p.question.ambiguity_scan, 'missing_strict')
    % 0.16 protocols blocked on every missing term; preserve that behavior.
    p.question.ambiguity_scan.missing_strict = p.question.ambiguity_scan.missing;
end
p.question.ambiguity_scan.missing_strict = asCellstr( ...
    getFieldOr(p.question.ambiguity_scan, 'missing_strict', {}));

if ~isfield(p, 'coupled_species') || ~isstruct(p.coupled_species)
    p.coupled_species = struct('entries', {{}}, 'detected', {{}}, ...
        'missing', {{}}, 'scanned_at', '');
end
p.coupled_species.entries = bma.blind.internal.asStructList( ...
    getFieldOr(p.coupled_species, 'entries', {}));
p.coupled_species.detected = bma.blind.internal.asStructList( ...
    getFieldOr(p.coupled_species, 'detected', {}));
p.coupled_species.missing = asCellstr( ...
    getFieldOr(p.coupled_species, 'missing', {}));
if ~isfield(p.coupled_species, 'missing_strict')
    p.coupled_species.missing_strict = p.coupled_species.missing;
end
p.coupled_species.missing_strict = asCellstr( ...
    getFieldOr(p.coupled_species, 'missing_strict', {}));

if ~isfield(p, 'equivalence')
    p.equivalence = {};
end
p.equivalence = bma.blind.internal.asStructList(p.equivalence);

if ~isfield(p, 'identifiability') || ~isstruct(p.identifiability)
    p.identifiability = struct('actions_path', '', 'open', 0, 'total', 0, ...
        'checked_at', '');
end

if ~isfield(p, 'references')
    p.references = {};
end
p.references = bma.blind.internal.asStructList(p.references);

if ~isfield(p, 'coverage') || ~isstruct(p.coverage)
    p.coverage = struct();
end

if ~isfield(p, 'model') || ~isstruct(p.model)
    p.model = struct();
end
if ~isfield(p.model, 'frozen')
    p.model.frozen = false;
end
if ~isfield(p.model, 'versions')
    p.model.versions = {};
end
p.model.versions = bma.blind.internal.asStructList(p.model.versions);
if ~isfield(p.model, 'current') || isempty(p.model.current)
    p.model.current = 0;
end

if ~isfield(p, 'selfcheck') || ~isstruct(p.selfcheck)
    p.selfcheck = struct();
end
if ~isfield(p.selfcheck, 'rounds')
    p.selfcheck.rounds = {};
end
p.selfcheck.rounds = bma.blind.internal.asStructList(p.selfcheck.rounds);
for f = {'small_rounds', 'large_rounds', 'attempts'}
    if ~isfield(p.selfcheck, f{1})
        p.selfcheck.(f{1}) = {};
    end
    p.selfcheck.(f{1}) = bma.blind.internal.asStructList(p.selfcheck.(f{1}));
end
if ~isfield(p.selfcheck, 'issues')
    p.selfcheck.issues = {};
end
p.selfcheck.issues = bma.blind.internal.asStructList(p.selfcheck.issues);
for k = 1:numel(p.selfcheck.issues)
    if ~isfield(p.selfcheck.issues{k}, 'level') || isempty(p.selfcheck.issues{k}.level)
        st = lower(strtrim(char(getFieldOr(p.selfcheck.issues{k}, 'status', 'open'))));
        if any(strcmp(st, {'impossible', 'over_budget'}))
            p.selfcheck.issues{k}.level = 'impossible';
        else
            p.selfcheck.issues{k}.level = 'error';
        end
    end
    if ~isfield(p.selfcheck.issues{k}, 'rebuild_attempts') || ...
            isempty(p.selfcheck.issues{k}.rebuild_attempts)
        p.selfcheck.issues{k}.rebuild_attempts = 0;
    end
    if ~isfield(p.selfcheck.issues{k}, 'found_scope')
        p.selfcheck.issues{k}.found_scope = 'small';
    end
    if ~isfield(p.selfcheck.issues{k}, 'closed_scope')
        p.selfcheck.issues{k}.closed_scope = '';
    end
    if ~isfield(p.selfcheck.issues{k}, 'found_model_hashes')
        p.selfcheck.issues{k}.found_model_hashes = {};
    end
end
if ~isfield(p.selfcheck, 'stop') || ~isstruct(p.selfcheck.stop)
    p.selfcheck.stop = struct();
end
if ~isfield(p.selfcheck.stop, 'met')
    p.selfcheck.stop.met = false;
end
if ~isfield(p.selfcheck.stop, 'reasons')
    p.selfcheck.stop.reasons = {};
end
p.selfcheck.stop.reasons = asCellstr(p.selfcheck.stop.reasons);
if ~isfield(p.selfcheck, 'started_at') || isempty(p.selfcheck.started_at)
    p.selfcheck.started_at = bma.util.nowIso();
end
if ~isfield(p.selfcheck, 'rounds_completed')
    p.selfcheck.rounds_completed = numel(p.selfcheck.rounds);
end
if ~isfield(p.selfcheck, 'small_completed')
    p.selfcheck.small_completed = numel(p.selfcheck.small_rounds);
end
if ~isfield(p.selfcheck, 'large_completed')
    p.selfcheck.large_completed = numel(p.selfcheck.large_rounds);
end
if ~isfield(p.selfcheck, 'model_rebuilds')
    p.selfcheck.model_rebuilds = 0;
end

if ~isfield(p, 'reveal')
    p.reveal = [];
end
end

% ---------------------------------------------------------------------------
function v = getFieldOr(s, f, d)
if isstruct(s) && isfield(s, f) && ~isempty(s.(f))
    v = s.(f);
else
    v = d;
end
end

% ---------------------------------------------------------------------------
function c = asCellstr(v)
if isempty(v)
    c = {};
elseif iscell(v)
    c = cellfun(@char, v(:)', 'UniformOutput', false);
elseif isstring(v)
    c = cellstr(v(:)');
elseif ischar(v)
    c = {char(v)};
else
    c = {char(string(v))};
end
end
