function detected = scanCoupledSpecies(text, vocab)
%SCANCOUPLEDSPECIES Detect pool/fast-equilibrium species mentions (BL-2).
%   detected = bma.blind.internal.scanCoupledSpecies(text)
%   detected = bma.blind.internal.scanCoupledSpecies(text, vocab)
%
%   Species such as AMP, PCr, Pi and phosphorylation free energy are often
%   determined by conservation pools or fast equilibria rather than independent
%   state variables. The vocabulary is configurable (blindVocabulary); strict
%   entries block when unregistered, advisory entries are reported only.
%
%   Returns cell array of {id,label,quote,token,impact,strict,unit,basis_hint}.
detected = {};
if nargin < 1 || isempty(text)
    return
end
if nargin < 2 || isempty(vocab)
    vocab = bma.blind.internal.blindVocabulary();
end
text = char(text);
items = bma.blind.internal.asStructList(getField(vocab, 'coupled_species', {}));
for k = 1:numel(items)
    itemIn = items{k};
    pattern = char(getStr(itemIn, 'pattern', ''));
    if isempty(pattern)
        continue
    end
    [startPos, endPos] = regexp(text, pattern, 'start', 'end', 'once');
    if isempty(startPos)
        continue
    end
    item = struct();
    item.id = char(getStr(itemIn, 'id', sprintf('C%d', k)));
    item.label = char(getStr(itemIn, 'label', item.id));
    item.impact = lower(strtrim(char(getStr(itemIn, 'impact', 'medium'))));
    item.strict = getBool(itemIn, 'strict', strcmp(item.impact, 'high'));
    item.unit = char(getStr(itemIn, 'unit', ''));
    item.basis_hint = char(getStr(itemIn, 'basis_hint', ''));
    item.token = regexprep(strtrim(text(startPos:endPos)), ...
        '^[^A-Za-z0-9ΔΦ]+|[^A-Za-z0-9ΔΦ]+$', '');
    item.quote = sentenceAround(text, startPos, endPos);
    detected{end + 1} = item; %#ok<AGROW>
end
end

% ---------------------------------------------------------------------------
function q = sentenceAround(text, startPos, endPos)
left = max(1, startPos - 140);
right = min(numel(text), endPos + 200);
window = text(left:right);
startRel = endPos - left + 1;
boundsStart = regexp(window, '[.!?]\s+', 'start');
boundsEnd = regexp(window, '[.!?]\s+', 'end');
bestStart = 1;
bestEnd = numel(window);
for k = 1:numel(boundsEnd)
    if boundsEnd(k) < startRel
        bestStart = boundsEnd(k) + 1;
    end
    if boundsStart(k) > startRel
        bestEnd = boundsStart(k);
        break
    end
end
q = strtrim(window(bestStart:bestEnd));
q = regexprep(q, '\s+', ' ');
if numel(q) > 300
    q = [q(1:297) '...'];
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
