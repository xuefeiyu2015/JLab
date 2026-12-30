function P = rfMapParams()
% Constants of the RF maps and PSTHs, shared by RFPlot and TimeDelayNeural.
    P = struct();
    P.BIN_MS        = 10;
    P.PSTH_SIGMA    = 20;
    P.SMOOTH_SIGMA  = 2.5;
    P.GRID_EDGES    = -20:1:20;
    P.GRID_CTRS     = (P.GRID_EDGES(1:end-1) + P.GRID_EDGES(2:end)) / 2;
    P.RHO_EDGES     = [0, 8, 14, 25];  % deg; band upper edge inclusive per band
    P.nRings        = numel(P.RHO_EDGES) - 1;
    P.N_SECTORS     = 8 * P.nRings;    % 8 compass octants x nRings rho bands
    P.RF_NEAR_DEG     = 3;             % deg; tested region = hull + this fringe
    P.RF_EXTRAP_MAX_DEG = 8;           % deg; no map value farther than this from a target
    P.RF_EXTRAP_SIGMA = 4;             % deg; distance falloff of the extrapolation weights
    % Nominal octant thetas (secNum order E,NE,N,NW,W,SW,S,SE) + rho-band strings:
    % fallback titles for empty sectors only.
    P.OCT_THETAS    = [0, 45, 90, 135, 180, 225, 270, 315];
    P.RHO_BAND_STR  = arrayfun(@(i) sprintf('%g-%g', P.RHO_EDGES(i), P.RHO_EDGES(i+1)), ...
        1:P.nRings, 'UniformOutput', false);
    P.deg  = char(176);
    P.kern = buildKernel(P.PSTH_SIGMA, P.BIN_MS);
end
