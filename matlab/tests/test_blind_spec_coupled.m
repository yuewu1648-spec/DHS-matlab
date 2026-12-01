% test_blind_spec_coupled.m — BL-2：algebraic 耦合物种必须登记且标 combination_only
%
% 覆盖：
%   1) 有 algebraic 池物种（AMP）但无 metadata.coupled_species → BMA_COUPLED_MISSING
%   2) 正常 spec（无 algebraic 池物种）不受影响
%   3) 登记定义/单位/basis/combination_only 后 valid
%   4) 缺 definition → BMA_COUPLED_INVALID
here = fileparts(mfilename('fullpath'));
root = fileparts(fileparts(here));
addpath(fullfile(root, 'matlab'));

json = ['{"schema_version":"bma.modelSpec.v1","name":"coupled_test","kind":"ode",' ...
    '"time":{"unit":"s","start":0,"end":1,"n":3},' ...
    '"variables":[{"id":"S","name":"S","unit":"uM","initial":{"value":1}},' ...
    '{"id":"AMP","name":"AMP","unit":"uM","kind":"algebraic","expression":"S*1.0"}],' ...
    '"parameters":[{"id":"k","name":"k","unit":"1/s","value":{"value":0.1},"estimate":false}],' ...
    '"reactions":[{"id":"r1","stoichiometry":{"S":-1},' ...
    '"rate":{"kind":"mass_action","parameters":{"k":"k"},"species":{"S":1}}}],' ...
    '"outputs":[{"id":"S_obs","name":"S","unit":"uM","expression":"S"},' ...
    '{"id":"AMP_obs","name":"AMP","unit":"uM","expression":"AMP"}],' ...
    '"assumptions":["test"]}'];
spec = jsondecode(json);
r0 = bma.spec.validate(spec);
assert(r0.valid && any(strcmp(r0.warning_codes, 'BMA_SPEC_WARN_COUPLED_UNREGISTERED')), ...
    '普通校验应在 algebraic 池物种未登记时只给 warning');
r0s = bma.spec.validate(spec, pwd, struct('strict_coupled_pool', true, ...
    'coupled_pool_ids', {{'AMP'}}));
assert(~r0s.valid && any(strcmp(r0s.error_codes, 'BMA_COUPLED_MISSING')), ...
    'strict 模式下未登记的 algebraic 池物种应报 BMA_COUPLED_MISSING');

% 无 algebraic 池物种的普通 spec 不受影响
specPlain = spec;
specPlain.variables = specPlain.variables(1);
specPlain.outputs = specPlain.outputs(1);
r1 = bma.spec.validate(specPlain);
assert(r1.valid, '普通 spec 不应受 BL-2 影响：%s', strjoin(r1.error_codes, ','));

entry = struct('id', 'AMP', 'definition', 'S*1.0', 'unit', 'uM', ...
    'basis', 'pool', 'identifiability_scope', 'combination_only');
specRegistered = spec;
specRegistered.metadata = struct('coupled_species', {{entry}});
r2 = bma.spec.validate(specRegistered);
assert(r2.valid, '登记后的耦合物种 spec 应 valid：%s', strjoin(r2.error_codes, ','));

bad = entry;
bad.definition = '';
specBad = spec;
specBad.metadata = struct('coupled_species', {{bad}});
r3 = bma.spec.validate(specBad);
assert(~r3.valid && any(strcmp(r3.error_codes, 'BMA_COUPLED_INVALID')), ...
    '缺 definition 的耦合物种应报 BMA_COUPLED_INVALID');

fprintf('[PASS] BL-2 coupled species spec validation\n');
