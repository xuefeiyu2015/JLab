function result = runProtocol(session, protocol, opts)
% Run one registered protocol on a loaded session.
%
%   session  - struct from loadAnalysisSession.
%   protocol - one entry of ProtocolRegistry.
%   opts     - (optional) struct:
%                .Tasks      - selected tasks (default: all kept tasks). The run
%                              uses those the protocol accepts.
%                .TrialRange - [first last] row of the trials table, i.e. trial
%                              order over the whole recording across tasks
%                              (default: all). NOT Trial_number, which restarts
%                              within a recording.
%                .Plot       - draw figures (default true)
%                .Save       - let the protocol write its caches / summaries
%                              (default false). Refused for a trial subset: saved
%                              products do not record the range, so a partial
%                              result would replace the full-session one.
%                .ReCompute  - ignore the protocol's own cache (default true)
%                .Cfg        - protocol config struct
%
% Returns whatever the protocol returns.
%
% Example (no GUI):
%   s = loadAnalysisSession(struct('Folder', dateFolder, 'Session', 't1500'));
%   R = ProtocolRegistry();
%   r = runProtocol(s, R(strcmp({R.File}, 'RFPlot')), struct('Plot', false));
%
% Xuefei Yu Dec 2026

    if nargin < 3;  opts = [];  end
    nTrials = height(session.Comments);
    rowRange   = cfgField(opts, 'TrialRange', [1 nTrials]);
    doSave  = cfgField(opts, 'Save', false);
    tasks   = cellstr(cfgField(opts, 'Tasks', session.KeptTasks));

    if rowRange(1) < 1 || rowRange(2) > nTrials || rowRange(1) > rowRange(2)
        error('runProtocol:BadRange', 'Trial range [%d %d] is outside 1..%d.', ...
            rowRange(1), rowRange(2), nTrials);
    end
    if doSave && ~isequal(double(rowRange(:)'), [1 nTrials])
        error('runProtocol:SaveSubset', ...
            'Saving is only allowed for the full session, not trials %d-%d.', ...
            rowRange(1), rowRange(2));
    end
    if isempty(listProtocols(protocol, tasks, protocol.Scope))
        error('runProtocol:TaskMismatch', '"%s" needs %s of: %s.', ...
            protocol.Name, protocol.Match, strjoin(protocol.Tasks, ', '));
    end
    if ~isempty(protocol.Tasks)
        tasks = intersect(protocol.Tasks, tasks, 'stable');
    end

    % Subset the trials table only; SetupDataForTask then matches the raster to
    % the remaining rows by (Session, Trial_number).
    data = SetupDataForTask(struct('comments', session.Comments(rowRange(1):rowRange(2), :), ...
        'eyes', [], 'spike', session.Spike), tasks);
    if isempty(data.comments)
        error('runProtocol:NoTrials', 'No trials of %s in rows %d-%d.', ...
            strjoin(tasks, ', '), rowRange(1), rowRange(2));
    end

    % Reference trials (e.g. saccade trials for the RF): all of them, whatever
    % the trial range and the selected tasks are.
    refData  = [];
    refTasks = intersect(cfgField(protocol, 'RefTasks', {}), session.KeptTasks);
    if ~isempty(refTasks)
        refData = SetupDataForTask(struct('comments', session.Comments, ...
            'eyes', [], 'spike', session.Spike), refTasks);
    end

    savePath = '';
    if doSave;  savePath = session.SavePath;  end
    result = protocol.Run(data, struct('cfg', cfgField(opts, 'Cfg', []), ...
        'plot', cfgField(opts, 'Plot', true), 'savePath', savePath, ...
        'reCompute', cfgField(opts, 'ReCompute', true), 'refData', refData));
end
