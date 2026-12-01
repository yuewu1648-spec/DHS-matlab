function ab = fetchAbstractByDoi(doi, timeoutSeconds)
%FETCHABSTRACTBYDOI Retrieve an abstract from open metadata by DOI (BL-5).
%   ab = bma.blind.internal.fetchAbstractByDoi(doi, timeout)
%
%   Fallback chain: Europe PMC core record -> Crossref work record. Only the
%   abstract text is returned (JATS/HTML tags stripped); the primary PDF body is
%   never fetched. Used by bma_blind_start when local abstract extraction fails.
%
%   Returns: text, source ("doi_europepmc"|"doi_crossref"), section_id, confidence,
%   chars, warnings.
if nargin < 2 || isempty(timeoutSeconds)
    timeoutSeconds = 25;
end
doi = strtrim(char(doi));
if isempty(doi)
    error('bma:blind:doi_missing', 'DOI 为空。');
end
ab = struct('text', '', 'source', '', 'section_id', '', ...
    'confidence', 'high', 'chars', 0, 'warnings', {{}});
errors = {};
for attempt = 1:2
    try
        opts = weboptions('ContentType', 'json', 'Timeout', max(5, timeoutSeconds), ...
            'UserAgent', 'BioModel-MATLAB/0.16');
        j = webread('https://www.ebi.ac.uk/europepmc/webservices/rest/search', ...
            'query', ['DOI:' doi], 'resultType', 'core', 'format', 'json', opts);
        txt = firstResultField(j, 'abstractText');
        txt = cleanAbstractMarkup(txt);
        if numel(txt) >= 80
            ab.text = txt;
            ab.source = 'doi_europepmc';
            ab.chars = numel(txt);
            return
        end
        errors{end + 1} = 'Europe PMC 命中但摘要为空或过短'; %#ok<AGROW>
        break
    catch err
        if attempt < 2
            pause(1.5);
        else
            errors{end + 1} = ['Europe PMC: ' err.message]; %#ok<AGROW>
        end
    end
end
try
    opts = weboptions('ContentType', 'json', 'Timeout', max(5, timeoutSeconds), ...
        'UserAgent', 'BioModel-MATLAB/0.16');
    j = webread(['https://api.crossref.org/works/' urlencode(doi)], opts);
    txt = '';
    if isfield(j, 'message') && isstruct(j.message) && isfield(j.message, 'abstract')
        txt = char(string(j.message.abstract));
    end
    txt = cleanAbstractMarkup(txt);
    if numel(txt) >= 80
        ab.text = txt;
        ab.source = 'doi_crossref';
        ab.chars = numel(txt);
        return
    end
    errors{end + 1} = 'Crossref 命中但摘要为空或过短'; %#ok<AGROW>
catch err
    errors{end + 1} = ['Crossref: ' err.message]; %#ok<AGROW>
end
error('bma:blind:abstract_not_found', ...
    'DOI=%s 的开放元数据回退失败：%s', doi, strjoin(errors, '；'));
end

% ---------------------------------------------------------------------------
function v = firstResultField(j, field)
v = '';
if ~isstruct(j) || ~isfield(j, 'resultList') || ~isstruct(j.resultList) || ...
        ~isfield(j.resultList, 'result') || isempty(j.resultList.result)
    return
end
res = j.resultList.result;
if isstruct(res) && numel(res) >= 1
    r1 = res(1);
    if isfield(r1, field) && ~isempty(r1.(field))
        v = char(string(r1.(field)));
    end
end
end

function t = cleanAbstractMarkup(t)
if isempty(t)
    t = '';
    return
end
t = char(string(t));
t = regexprep(t, '<[^>]+>', ' ');
t = strrep(t, '&lt;', '<');
t = strrep(t, '&gt;', '>');
t = strrep(t, '&amp;', '&');
t = strrep(t, '&quot;', '"');
t = strrep(t, '&#39;', '''');
t = strrep(t, '&nbsp;', ' ');
t = regexprep(t, '\s+', ' ');
t = strtrim(t);
end
