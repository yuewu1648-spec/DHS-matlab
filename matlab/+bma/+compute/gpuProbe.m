function info = gpuProbe(refresh)
%GPUPROBE Cached GPU capability probe for backend planning (1.6.0).
%
%   info = bma.compute.gpuProbe()          % cached (60 s TTL)
%   info = bma.compute.gpuProbe(true)      % force re-probe
%
%   info.available  logical — Parallel Computing Toolbox licensed AND a device is usable
%   info.name       device name
%   info.total_gb   total device memory (GB)
%   info.free_gb    free device memory at probe time (GB)
%   info.cc         compute capability string
%   info.sm         multiprocessor count
%   info.reason     why unavailable ('' when available)
%
% Initialising a CUDA context costs ~1-2 s, so the result is memoised. The
% planner only needs the capability, not a live context; callers that really
% need gpuArray should still let MATLAB allocate lazily.

persistent cache
if nargin < 1 || isempty(refresh)
    refresh = false;
end
nowStamp = now;
if ~refresh && ~isempty(cache) && (nowStamp - cache.stamp) * 86400 < 60
    info = cache.info;
    return
end

info = struct('available', false, 'name', '', 'total_gb', 0, 'free_gb', 0, ...
    'cc', '', 'sm', 0, 'reason', '');

if license('test', 'Distrib_Computing_Toolbox') ~= 1
    info.reason = 'Parallel Computing Toolbox 未授权';
else
    try
        n = gpuDeviceCount('available');
    catch
        try
            n = gpuDeviceCount();
        catch
            n = 0;
        end
    end
    if n < 1
        info.reason = '没有可用的 CUDA 设备';
    else
        try
            g = gpuDevice(1);
            info.available = true;
            info.name = g.Name;
            info.total_gb = double(g.TotalMemory) / 1e9;
            info.free_gb = double(g.AvailableMemory) / 1e9;
            info.cc = char(g.ComputeCapability);
            info.sm = double(g.MultiprocessorCount);
        catch err
            info.reason = sprintf('GPU 初始化失败：%s', err.message);
        end
    end
end
cache = struct('stamp', nowStamp, 'info', info);
end
