function gridSm = smoothGrid(gridFR, gridCnt, GRID_CTRS, SMOOTH_SIGMA, NEAR_DEG, MAX_DEG, EXT_SIGMA)
% Smoothed RF map.
%  - Inside the TESTED region (convex hull of the tested cells plus every cell
%    within NEAR_DEG of one): natural-neighbour interpolation over every tested
%    cell (nearest in the fringe).
%  - Outside it, up to MAX_DEG from the nearest tested cell: a weighted mean of
%    ALL tested cells, weight = trial count x Gaussian(distance, EXT_SIGMA), so
%    a 1-trial cell counts less than a well-sampled one and a far cell counts
%    little -- no single cell paints the untested area.
%  - Farther than MAX_DEG from every tested cell: NaN (not shown).
% Then NaN-aware normalized Gaussian smoothing over the cells with a value.
    has = ~isnan(gridFR);
    gridSm = nan(size(gridFR));
    if ~any(has(:));  return;  end
    [gxm, gym] = meshgrid(GRID_CTRS, GRID_CTRS);
    px = gxm(has);  py = gym(has);  pv = double(gridFR(has));  pn = double(gridCnt(has));
    areal = numel(px) >= 3 && rank([px - mean(px), py - mean(py)]) == 2;

    % Tested region: hull (when the points span an area) + near-a-target fringe.
    [dAll, idxAll] = bwdist(has);                % 1 deg grid: cell steps = deg
    region = dAll <= NEAR_DEG;
    V = double(gridFR(idxAll));                  % nearest tested cell (fringe)
    if areal
        k = convhull(px, py);
        inHull = inpolygon(gxm, gym, px(k), py(k));
        region = region | inHull;
        F = scatteredInterpolant(px, py, pv, 'natural', 'none');
        Vin = F(gxm, gym);
        V(inHull & ~isnan(Vin)) = Vin(inHull & ~isnan(Vin));
    end

    % Bounded, trial-weighted extrapolation (cells x tested-cells weights).
    ext = ~region & dAll <= MAX_DEG;
    if any(ext(:))
        d2 = (gxm(ext) - px.').^2 + (gym(ext) - py.').^2;
        w  = pn.' .* exp(-d2 / (2 * EXT_SIGMA^2));
        V(ext) = (w * pv) ./ sum(w, 2);
    end

    shown = region | ext;
    V(~shown) = 0;
    num = imgaussfilt(V, SMOOTH_SIGMA);
    den = imgaussfilt(double(shown), SMOOTH_SIGMA);
    gridSm(shown) = num(shown) ./ den(shown);
end
