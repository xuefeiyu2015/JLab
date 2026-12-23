function labels = listExportSessions(folder)
% Recording-session labels (t<HHMM>) exported in one date folder, sorted.
% An unlabelled (pre-session) export is reported as ''. Empty cell when the
% folder holds no exported trials table. Uses the naming rule documented in
% selectExportSession, which stays the function that picks a session's files.
%
% Xuefei Yu Dec 2026

    f = dir(fullfile(folder, 'Blackrock_*_trials_matlab.csv'));
    labels = regexprep({f.name}, '^Blackrock_\d{4}-\d{2}-\d{2}_?(.*?)_?trials_matlab\.csv$', '$1');
    labels = sort(labels);
end
