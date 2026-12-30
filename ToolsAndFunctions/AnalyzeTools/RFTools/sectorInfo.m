function I = sectorInfo(s, rate, nVS, nMS, P)
% Geometry + counts for sector s. The outermost band is open-ended in the data;
% its outline is drawn to the edge of the map (20 deg).
    oct  = ceil(s / P.nRings);  ring = s - (oct - 1) * P.nRings;
    th   = P.OCT_THETAS(oct);
    rho  = P.RHO_EDGES(ring:ring + 1);
    a    = linspace(th - 22.5, th + 22.5, 30);
    r1   = min(rho(2), 20);
    I = struct('sector', s, 'key', s, 'theta', th, 'rho', rho, 'rate', rate, 'nVS', nVS, 'nMS', nMS, ...
        'poly', [[rho(1) * cosd(a), r1 * cosd(fliplr(a)), rho(1) * cosd(a(1))].', ...
                 [rho(1) * sind(a), r1 * sind(fliplr(a)), rho(1) * sind(a(1))].']);
end
