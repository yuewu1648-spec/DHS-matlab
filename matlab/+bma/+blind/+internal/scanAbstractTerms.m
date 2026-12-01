function detected = scanAbstractTerms(text, vocab)
%SCANABSTRACTTERMS Detect under-specified phrases in a primary abstract.
%   detected = bma.blind.internal.scanAbstractTerms(text)
%   detected = bma.blind.internal.scanAbstractTerms(text, vocab)
%
%   BL-1: every phrase that admits multiple mechanistic readings must be
%   registered with >=2 candidate interpretations and a discriminating
%   experiment. The vocabulary is configurable (see blindVocabulary); high-impact
%   / strict terms block when unregistered, others are advisory.
%
%   Returns a cell array of structs: {id,label,quote,impact,strict,pattern}.
detected = {};
if nargin < 1 || isempty(text)
    return
end
if nargin < 2 || isempty(vocab)
    vocab = bma.blind.internal.blindVocabulary();
end
text = char(text);
items = bma.blind.internal.asStructList(getField(vocab, 'ambiguity', {}));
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
    item.id = char(getStr(itemIn, 'id', sprintf('T%d', k)));
    item.label = char(getStr(itemIn, 'label', item.id));
    item.impact = lower(strtrim(char(getStr(itemIn, 'impact', 'medium'))));
    item.strict = getBool(itemIn, 'strict', strcmp(item.impact, 'high'));
    item.quote = sentenceAround(text, startPos, endPos);
    item.pattern = pattern;
    detected{end + 1} = item; %#ok<AGROW>
end
end

% ---------------------------------------------------------------------------
function q = sentenceAround(text, startPos, endPos)
left = max(1, startPos - 160);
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
if numel(q) > 320
    q = [q(1:317) '...'];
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
