function mk = saccadeOnsetMarker(cd)
% Absolute saccade onset (s): detected RT after the go cue (fixation off) when
% available, else the choice time.
    if ismember('RTtime', cd.Properties.VariableNames)
        mk = cd.RTtime + cd.Fixation_point_off;
    else
        disp('No RT; saccade onset approximated by the choice time.');
        mk = cd.Choicetime;
    end
end
