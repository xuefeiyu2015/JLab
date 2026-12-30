function sec = sectorOfTrials(theta, rho, RHO_EDGES)
% Vectorized getSectorIdx: sector index per trial (8 octants x nRings bands,
% octant secNum order E,NE,N,NW,W,SW,S,SE; band upper edge inclusive; beyond the
% last edge -> outermost band). NaN where theta or rho is NaN.
    nRings = numel(RHO_EDGES) - 1;
    secNum = floor(mod(mod(theta, 360) + 22.5, 360) / 45) + 1;
    ring   = 1 + sum(rho(:) > RHO_EDGES(2:end-1), 2);
    ring   = min(ring, nRings);
    sec    = (secNum(:) - 1) * nRings + ring;
    sec(isnan(theta(:)) | isnan(rho(:))) = NaN;
end
