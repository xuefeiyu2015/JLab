function L = findRFSector(rate, trialSector, okMarker, isVisT, isMem, P, fitSec)
% RF + opposite sector. RF = fitSec when it is a sector index (the fitted RF
% centre), else the sector with the largest mean per-trial rate (visual window,
% all trials) among sectors with any trial. Opposite = the mirror sector
% (octant + 4, same band), whatever it holds.
% Each is a struct: sector, theta (octant centre), rho [min max] band, rate,
% nVS, nMS, source ('fit' / 'rate'), poly (wedge outline [x y] for the heatmap).
% L.rf = L.opp = [] when there is no trial and no fit.
    L.rf = [];  L.opp = [];
    nS = P.N_SECTORS;
    ok = okMarker & ~isnan(trialSector) & ~isnan(rate);
    sIdx = trialSector(ok);
    rSum = accumarray(sIdx, rate(ok), [nS, 1], @sum, 0);
    nAll = accumarray(sIdx, 1,        [nS, 1], @sum, 0);
    nVS  = accumarray(sIdx, double(isVisT(ok)), [nS, 1], @sum, 0);
    nMS  = accumarray(sIdx, double(isMem(ok)),  [nS, 1], @sum, 0);
    secRate = rSum ./ nAll;                      % NaN where empty
    if isfinite(fitSec)
        s = fitSec;  src = 'fit';
    elseif any(nAll > 0)
        cand = secRate;  cand(nAll == 0) = -Inf;
        [~, s] = max(cand);  src = 'rate';
    else
        return
    end

    describe = @(k) sectorInfo(k, secRate(k), nVS(k), nMS(k), P);
    L.rf = describe(s);
    L.rf.source = src;
    oct  = ceil(s / P.nRings);  ring = s - (oct - 1) * P.nRings;
    oppS = (mod(oct - 1 + 4, 8)) * P.nRings + ring;
    L.opp = describe(oppS);
    L.opp.source = src;
end
