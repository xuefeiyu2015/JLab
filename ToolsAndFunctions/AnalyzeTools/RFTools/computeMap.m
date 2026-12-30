function M = computeMap(tc, rate, mRel, sel, pos, psthWin, P)
% One RF map: per-trial rates (already windowed around mRel) averaged per target
% condition into the RF grid, plus 8 x nRings spatial PSTHs aligned on mRel.
% Trials used: sel & a valid target position & a valid marker.
%
% Returns gridSm, tgt_xy, nTrials, peakFR, psth (t/mean/sem/n/raster/label), and
% cond (theta, rho, x, y, rate, n per unique target condition) for the RF search.
    nG = numel(P.GRID_EDGES) - 1;
    valid = sel & ~isnan(pos.x) & ~isnan(pos.y) & ~isnan(mRel);

    % Unique (theta, rho) conditions. uniquetol with an ABSOLUTE tolerance
    % (DataScale = 1): rounding merged distinct conditions and pushed rho across
    % an RHO_EDGES boundary, and the default relative tolerance scales with the
    % theta range (~360) so it under/over-merges rho (~20).
    [cond, ~, condId] = uniquetol([pos.theta(valid), pos.rho(valid)], 1e-6, ...
        'ByRows', true, 'DataScale', 1);
    nCond = size(cond, 1);
    % Target_1_theta is already 0 = +x, counter-clockwise, [0, 360).
    sIdxC = arrayfun(@(k) getSectorIdx(cond(k, 1), cond(k, 2), P.RHO_EDGES), (1:nCond)');
    if isempty(sIdxC);  sIdxC = zeros(0, 1);  end
    xRep = accumarray(condId, pos.x(valid), [nCond, 1], @mean);
    yRep = accumarray(condId, pos.y(valid), [nCond, 1], @mean);
    ixC  = discretize(xRep, P.GRID_EDGES);
    iyC  = discretize(yRep, P.GRID_EDGES);

    % RF grid, per condition -> grid cell.
    rV = rate(valid);
    condSum = accumarray(condId, rV, [nCond, 1], @(v) sum(v(~isnan(v))), 0);
    condCnt = accumarray(condId, ~isnan(rV), [nCond, 1], @sum, 0);
    okGrid  = ~isnan(ixC) & ~isnan(iyC);
    linIdx  = sub2ind([nG, nG], iyC(okGrid), ixC(okGrid));
    gridSum = reshape(accumarray(linIdx, condSum(okGrid), [nG * nG, 1], @sum, 0), nG, nG);
    gridCnt = reshape(accumarray(linIdx, condCnt(okGrid), [nG * nG, 1], @sum, 0), nG, nG);
    gridFR = nan(nG);  has = gridCnt > 0;
    gridFR(has) = gridSum(has) ./ gridCnt(has);
    M.gridSm = smoothGrid(gridFR, gridCnt, P.GRID_CTRS, P.SMOOTH_SIGMA, ...
        P.RF_NEAR_DEG, P.RF_EXTRAP_MAX_DEG, P.RF_EXTRAP_SIGMA);

    condRate = nan(nCond, 1);
    condRate(condCnt > 0) = condSum(condCnt > 0) ./ condCnt(condCnt > 0);
    M.cond = struct('theta', cond(:, 1), 'rho', cond(:, 2), 'x', xRep, 'y', yRep, ...
        'rate', condRate, 'n', condCnt);

    % Spatial PSTH + raster per sector (trials grouped through their condition).
    trialSec = nan(size(valid));
    trialSec(valid) = sIdxC(condId);
    SP = computeSectorPSTHs(tc, mRel, valid, trialSec, psthWin, P);

    % Panel titles from the actual (theta, rho) of the contributing conditions.
    sectorLabel = repmat({''}, P.N_SECTORS, 1);
    for s = 1:P.N_SECTORS
        inSec = find(sIdxC == s);
        if isempty(inSec)
            sOct  = ceil(s / P.nRings);
            sRing = s - (sOct - 1) * P.nRings;
            sectorLabel{s} = sprintf('%d%s, rho %s (no data)', P.OCT_THETAS(sOct), ...
                P.deg, P.RHO_BAND_STR{sRing});
        else
            parts = arrayfun(@(k) sprintf('%.0f%s/%.1f', cond(k, 1), P.deg, cond(k, 2)), ...
                inSec, 'UniformOutput', false);
            sectorLabel{s} = strjoin(parts, ', ');
        end
    end

    M.gridCtrs = P.GRID_CTRS;
    presOK = sel & pos.presented & ~isnan(pos.x) & ~isnan(pos.y);
    M.tgt_xy  = unique([pos.x(presOK), pos.y(presOK)], 'rows');
    M.nTrials = sum(valid);
    M.peakFR  = max([M.gridSm(:); 0]);
    M.psth = SP;
    M.psth.label = sectorLabel;
end
