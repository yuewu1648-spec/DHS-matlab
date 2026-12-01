% test_blind_generic_vocabulary.m — 0.17.0：BL-1/BL-2 词表可配置、非 Mader 领域也能工作
%
% 覆盖：
%   1) 默认词表能识别 "depends on" / "sigmoidal" / 两池 / NADH / Ca2+
%   2) 默认词表中非核心池（NADH/Ca）为 advisory，不阻塞
%   3) vocabulary 覆盖：新增自定义触发词、disable 去掉某词
%   4) spec 校验：普通模型对 algebraic NADH 只 warning；strict 模式才 error；
%      登记 metadata.coupled_species 后 valid
here = fileparts(mfilename('fullpath'));
root = fileparts(fileparts(here));
addpath(fullfile(root, 'matlab'));

% ---- 1) 默认词表：非 Mader 措辞 ------------------------------------------
text = ['ERK activity depends on receptor occupancy and shows a sigmoidal response; ' ...
    'the NADH/NAD+ ratio and Ca2+ transients form a slow pool.'];
a = bma.blind.internal.scanAbstractTerms(text);
ids = cellfun(@(x) x.id, a, 'UniformOutput', false);
assert(any(strcmp(ids, 'function_of')), 'depends on 应被 function_of 触发');
assert(any(strcmp(ids, 'threshold')), 'sigmoidal 应被 threshold 触发');
c = bma.blind.internal.scanCoupledSpecies(text);
cids = cellfun(@(x) x.id, c, 'UniformOutput', false);
assert(any(strcmp(cids, 'NADH')), 'NADH/NAD+ 应被识别');
assert(any(strcmp(cids, 'Ca')), 'Ca2+ 应被识别');
for k = 1:numel(c)
    if any(strcmp({'NADH', 'Ca'}, c{k}.id))
        assert(~c{k}.strict, 'NADH/Ca 默认应为 advisory（strict=false）');
    end
end

% ---- 2) vocabulary 覆盖 --------------------------------------------------
term = struct('id', 'ultraslow', 'label', '超慢过程', ...
    'phrases', {{'ultraslow', 'very slow'}}, 'impact', 'high', 'strict', true);
vocab = bma.blind.internal.blindVocabulary(struct( ...
    'ambiguity_terms', {{term}}, 'disable', {{'Cr'}}));
a2 = bma.blind.internal.scanAbstractTerms('An ultraslow adaptation appears.', vocab);
a2ids = cellfun(@(x) x.id, a2, 'UniformOutput', false);
assert(any(strcmp(a2ids, 'ultraslow')), '自定义触发词未被识别');
cr = cellfun(@(x) x.id, vocab.coupled_species, 'UniformOutput', false);
assert(~any(strcmp(cr, 'Cr')), 'disable 未生效');

% ---- 3) spec：algebraic NADH 普通 warning / strict error ----------------
json = ['{"schema_version":"bma.modelSpec.v1","name":"nadh_test","kind":"ode",' ...
    '"time":{"unit":"s","start":0,"end":1,"n":3},' ...
    '"variables":[{"id":"S","name":"S","unit":"uM","initial":{"value":1}},' ...
    '{"id":"NADH","name":"NADH","unit":"uM","kind":"algebraic","expression":"S*0.1"}],' ...
    '"parameters":[{"id":"k","name":"k","unit":"1/s","value":{"value":0.1},"estimate":false}],' ...
    '"reactions":[{"id":"r1","stoichiometry":{"S":-1},' ...
    '"rate":{"kind":"mass_action","parameters":{"k":"k"},"species":{"S":1}}}],' ...
    '"outputs":[{"id":"S_obs","name":"S","unit":"uM","expression":"S"},' ...
    '{"id":"NADH_obs","name":"NADH","unit":"uM","expression":"NADH"}],' ...
    '"assumptions":["test"]}'];
spec = jsondecode(json);
r0 = bma.spec.validate(spec);
assert(r0.valid && any(strcmp(r0.warning_codes, 'BMA_SPEC_WARN_COUPLED_UNREGISTERED')), ...
    '普通校验对 algebraic NADH 应只 warning');
r1 = bma.spec.validate(spec, pwd, struct('strict_coupled_pool', true, ...
    'coupled_pool_ids', {{'NADH'}}));
assert(~r1.valid && any(strcmp(r1.error_codes, 'BMA_COUPLED_MISSING')), ...
    'strict 模式对未登记 NADH 应 error');
spec.metadata = struct('coupled_species', {{struct('id', 'NADH', ...
    'definition', 'S*0.1', 'unit', 'uM', 'basis', 'pool', ...
    'identifiability_scope', 'combination_only')}});
r2 = bma.spec.validate(spec, pwd, struct('strict_coupled_pool', true, ...
    'coupled_pool_ids', {{'NADH'}}));
assert(r2.valid, '登记 NADH 后 strict 校验应 valid：%s', strjoin(r2.error_codes, ','));

fprintf('[PASS] BL-1/BL-2 generic vocabulary and non-Mader spec\n');
