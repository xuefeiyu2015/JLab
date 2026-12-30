function SP = computeSectorPSTHs(tc, mRel, sel, trialSec, psthWin, P)
% Smoothed PSTH (mean, sem), trial count and raster for each of the N_SECTORS
% sectors, from the trials in sel with a sector and a valid marker.
    valid = sel(:) & ~isnan(trialSec(:)) & ~isnan(mRel(:));
    validIdx = find(valid);
    secV = trialSec(validIdx);
    t_edges = psthWin(1) : P.BIN_MS : psthWin(2);
    nB = numel(t_edges) - 1;
    SP = struct('t', t_edges(1:end-1) + P.BIN_MS/2, 'mean', zeros(P.N_SECTORS, nB), ...
        'sem', zeros(P.N_SECTORS, nB), 'n', zeros(P.N_SECTORS, 1), ...
        'raster', {repmat({{}}, P.N_SECTORS, 1)});
    for s = 1:P.N_SECTORS   % 24 sectors; each one's trials processed vectorized
        trIdx = validIdx(secV == s);
        R = computePSTH(tc(trIdx), mRel(trIdx), psthWin, P);
        SP.n(s) = R.n;  SP.mean(s, :) = R.mean;  SP.sem(s, :) = R.sem;
        SP.raster{s} = R.raster;
    end
end
