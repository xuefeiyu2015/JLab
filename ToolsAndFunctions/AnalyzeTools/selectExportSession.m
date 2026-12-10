function [sessionFiles, label, available] = selectExportSession(all_files, session, main_path)
% Pick one recording session's exports out of a date export folder.
%
% The loader writes one set of files per session, named by its t-label:
%   Blackrock_<date>_<label>_trials_matlab.csv, ..._eye_matlab.mat, ...
% Exports made before sessions existed carry no label (Blackrock_<date>_*) and
% are reported as the legacy session ''.
%
%   all_files - cellstr of file names in main_path.
%   session   - label to select, e.g. 't1151'. '' selects the only session
%               present and errors when there are several (listing them).
%   main_path - the date export folder (named in error messages only).
%
%   sessionFiles - the subset of all_files belonging to that session, ready for
%                  findExportFile.
%   label        - the resolved label ('' for a legacy, unlabelled export).
%   available    - every label found, in sorted order.
%
% Pure: reads nothing from disk.
%
% Xuefei Yu Dec 2026

    suffix = '_trials_matlab.csv';
    stems  = regexprep(all_files(endsWith(all_files, suffix)), [suffix '$'], '');
    if isempty(stems)
        error('selectExportSession:NoTrials', ...
            'No *%s in %s. Please parse the data using the loader first.', suffix, main_path);
    end
    % label = whatever follows Blackrock_<YYYY-MM-DD>_; legacy stems have nothing.
    labels = regexprep(stems, '^Blackrock_\d{4}-\d{2}-\d{2}_?', '');
    [available, ord] = sort(labels);
    stems = stems(ord);

    if any(cellfun('isempty', available)) && numel(available) > 1
        error('selectExportSession:Mixed', ...
            ['%s holds both an unlabelled (pre-session) export and labelled ' ...
             'sessions (%s). Remove the old unlabelled Blackrock_<date>_* files.'], ...
            main_path, strjoin(available(~cellfun('isempty', available)), ', '));
    end

    if isempty(session)
        if numel(available) > 1
            error('selectExportSession:Ambiguous', ...
                '%s holds %d sessions; set Session to one of: %s', ...
                main_path, numel(available), strjoin(available, ', '));
        end
        k = 1;
    else
        k = find(strcmp(available, session), 1);
        if isempty(k)
            error('selectExportSession:Unknown', ...
                'Session "%s" not found in %s; available: %s', ...
                session, main_path, strjoin(available, ', '));
        end
    end
    label = available{k};
    sessionFiles = all_files(startsWith(all_files, [stems{k} '_']));
end
