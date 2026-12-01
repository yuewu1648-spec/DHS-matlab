function f = timeFactor(from, to)
%TIMEFACTOR Multiplicative factor converting a time value from one unit to another.
%   f = bma.fit.timeFactor('min', 's')   % 60
%   f = bma.fit.timeFactor('ms', 's')    % 0.001
%
% Supported units and aliases: ms, s/sec/second(s), min/minute(s),
% h/hr/hour(s), day(s)/d, wk/week(s), year(s)/yr. A month is ambiguous and is
% rejected rather than silently approximated. Use this helper whenever a data
% column's time unit differs from spec.time.unit; bma.fit.normalizeData uses
% it for the fit time axis.
if isempty(from) || isempty(to)
    error('bma:fit:badTimeUnit', '时间单位不能为空（from="%s", to="%s"）。', ...
        char(string(from)), char(string(to)));
end
f = timeSeconds(from) / timeSeconds(to);
end

% ---------------------------------------------------------------------------
function s = timeSeconds(u)
u = lower(strtrim(char(string(u))));
switch u
    case 'ms'
        s = 1e-3;
    case {'s', 'sec', 'secs', 'second', 'seconds'}
        s = 1;
    case {'min', 'mins', 'minute', 'minutes'}
        s = 60;
    case {'h', 'hr', 'hrs', 'hour', 'hours'}
        s = 3600;
    case {'day', 'days', 'd'}
        s = 86400;
    case {'wk', 'week', 'weeks'}
        s = 604800;
    case {'year', 'years', 'yr'}
        s = 31536000;
    otherwise
        error('bma:fit:badTimeUnit', ...
            ['无法换算时间单位 "%s"；支持 ms/s/min/h/day/week/year ' ...
             '（以及 sec/second/minute/hour/day/... 常见别名）。month 有歧义，请先换算。'], u);
end
end
