function mk = visualOnsetMarker(cd)
% Absolute target-1 onset (s): photodiode-corrected when available.
    if ismember('Target1OnsetPD', cd.Properties.VariableNames)
        mk = cd.Target1OnsetPD;
        disp('Visual onset from the photodiode timestamp.');
    else
        mk = cd.Target_1_presented;
        disp('No photodiode timing; visual onset from the comment timestamp.');
    end
end
