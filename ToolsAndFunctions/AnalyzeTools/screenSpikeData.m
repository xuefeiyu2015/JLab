function filtered = screenSpikeData(spike, exclude)
% Drop the excluded units from a spike raster product.
%
%   spike   - online_spike product: .data (units x trials x bins), .info, .timeseq.
%   exclude - logical, one per unit, true = drop.
%
% Per-unit .info fields are subset with the units; per-trial and session-level
% ones pass through. Same rule as the local ScreenSpikeData in
% BlackRockFileAnalyzer.m, which keeps its own copy.
%
% Xuefei Yu Dec 2026

    notPerUnit = {'samplingrate', 'Session', 'Trial_number', 'MeanWaveformUnit'};

    filtered      = spike;
    filtered.data = spike.data(~exclude, :, :);
    fields = fieldnames(spike.info);
    for f = fields(~contains(fields, notPerUnit))'
        filtered.info.(f{1}) = spike.info.(f{1})(~exclude, :);
    end
end
