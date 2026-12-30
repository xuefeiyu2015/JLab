function kern = buildKernel(sigma_ms, bin_ms)
% Normalized Gaussian smoothing kernel on the PSTH bin grid.
    sb  = sigma_ms / bin_ms;
    kSz = 2*ceil(3*sb) + 1;
    x   = -floor(kSz/2) : floor(kSz/2);
    kern = exp(-0.5 * (x / sb).^2);
    kern = kern / sum(kern);
end
