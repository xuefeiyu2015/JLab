function R = computePSTH(tcSub, mRelSub, psthWin, P)
% Smoothed mean +- SEM firing rate and raster (ms from the marker) for a set of
% trials. tcSub: 1 x n cell of spike times (s from Start); mRelSub: n marker
% times (s from Start).
    t_edges = psthWin(1) : P.BIN_MS : psthWin(2);
    R.t = t_edges(1:end-1) + P.BIN_MS/2;
    n = numel(tcSub);
    R.n = n;
    R.mean = zeros(1, numel(R.t));
    R.sem  = zeros(1, numel(R.t));
    R.raster = {};
    if n == 0;  return;  end
    spMs = cellfun(@(spk, m) (spk - m) * 1000, tcSub(:).', num2cell(mRelSub(:)).', ...
        'UniformOutput', false);
    counts = cell2mat(cellfun(@(sp) histcounts(sp, t_edges), spMs, 'UniformOutput', false).');
    fr = counts / (P.BIN_MS / 1000);
    R.mean = conv(mean(fr, 1), P.kern, 'same');
    if n > 1
        R.sem = conv(std(fr, 0, 1) / sqrt(n), P.kern, 'same');
    end
    R.raster = cellfun(@(sp) sp(sp >= psthWin(1) & sp <= psthWin(2)), spMs, 'UniformOutput', false);
end
