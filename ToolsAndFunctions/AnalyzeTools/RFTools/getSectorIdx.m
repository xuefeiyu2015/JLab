function sIdx = getSectorIdx(theta, rho, RHO_EDGES)
% (theta deg, rho deg) -> sector index. 8 equal 45 deg compass octants x
% numel(RHO_EDGES)-1 rho bands (each band's upper edge inclusive); ring 1
% is the innermost/nearest band.
    if isnan(theta) || isnan(rho)
        sIdx = NaN;  return;
    end
    nRings   = numel(RHO_EDGES) - 1;
    theta360 = mod(theta, 360);
    secNum = floor(mod(theta360 + 22.5, 360) / 45) + 1; % 1-8: E,NE,N,NW,W,SW,S,SE
    ring = nRings;                                       % default: outermost band
    for i = 1:nRings
        if rho <= RHO_EDGES(i+1);  ring = i;  break;  end
    end
    sIdx = (secNum - 1) * nRings + ring;
end
