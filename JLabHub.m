classdef JLabHub < handle
% Interactive hub: load a session once, then run any registered protocol on any
% of its tasks and trial range without reloading.
%
%   JLabHub          opens the window
%   hub = JLabHub    also returns a handle: hub.Session is the loaded session,
%                    hub.Result the last protocol's output
%
% Protocols come from Protocol/ProtocolRegistry.m (one line per protocol). This
% class only holds the window's state; loading and running live in
% loadAnalysisSession and runProtocol, which also work without the hub.
%
% The window is one HTML page (ToolsAndFunctions/HubTools/hubPage.html), which
% holds the layout and the colors. pushView sends it the state; each user action
% comes back as a named event, handled in onEvent.
% BlackRockFileAnalyzer.m is independent of all of this.
%
% Xuefei Yu Dec 2026

    properties (SetAccess = private)
        Session = []        % loaded session (loadAnalysisSession), [] = none
        Result  = []        % output of the last protocol run
        Fig                 % the hub window
    end

    properties (Access = private)
        Page                            % uihtml component showing hubPage.html
        View = struct()                 % what the page shows (initialView)
        Protocols = struct([])          % entries behind the protocol dropdown
        Figures = gobjects(0)           % figures opened by protocols / QC
        Busy = false
    end

    properties (Constant, Access = private)
        DEFAULT_PATH = '/Users/xuefeiyu/Documents/XuefeiFile/WorkRelated/Data'
        DEFAULT_MONKEY = 'Porthos'      % selected at start when present
        EXPORT_DIR   = 'export_data'
        NO_SESSION   = '(unlabelled)'   % export made before session labels
    end

    methods
        function app = JLabHub()
            % Same path rule as the scripts: root non-recursively, never genpath'd.
            root = fileparts(mfilename('fullpath'));
            addpath(root);
            addpath(genpath(fullfile(root, 'ToolsAndFunctions')));
            addpath(genpath(fullfile(root, 'Protocol')));

            app.View = initialView();
            app.View.basePath = getpref('JLabHub', 'BasePath', app.DEFAULT_PATH);
            app.listMonkeys();
            app.refreshAnalysis();
            app.buildWindow();
            app.addLog('Choose a session and press Load.');
            if nargout == 0;  clear app;  end    % the window keeps the object alive
        end
    end

    % =====================================================================
    % Window: state out, user actions in
    % =====================================================================
    methods (Access = private)
        function buildWindow(app)
            screen = get(groot, 'ScreenSize');
            app.Fig = uifigure('Name', 'JLab Hub', 'Position', [80 80 660 min(880, screen(4) - 180)]);
            theme(app.Fig, 'light');            % dark mode would mix with the page's colors
            g = uigridlayout(app.Fig, [1 1], 'Padding', 0);
            app.Page = uihtml(g, 'HTMLSource', which('hubPage.html'), ...
                'HTMLEventReceivedFcn', @(~, e) app.onEvent(e.HTMLEventName, e.HTMLEventData));
        end

        function pushView(app)
            % Send the whole state; the page redraws from it.
            if isempty(app.Page) || ~isgraphics(app.Page);  return;  end
            idle   = ~app.Busy;
            loaded = idle && ~isempty(app.Session);
            ready  = loaded && ~isempty(app.Protocols);
            if ~isempty(app.Session) && ~app.isFullRange();  app.View.save = false;  end

            v = app.View;
            v.on = struct('idle', idle, 'canLoad', idle && ~isempty(v.session.Value), ...
                'loaded', loaded, 'hasSpikes', loaded && ~isempty(app.Session.SpikeAll), ...
                'ready', ready, 'canSave', ready && app.isFullRange());
            v.tasks = num2cell(table2struct(v.tasks));  % cell: one task still arrives as a list
            v.stamp = tic;                      % an unchanged Data would not redraw the page
            app.Page.Data = v;
        end

        function onEvent(app, name, value)
            % Switchyard of the window: one case per control id in hubPage.html.
            if app.Busy;  return;  end          % clicked before the page was locked
            switch name
                case 'basePath';      app.onBasePath(value);
                case 'browse';        app.onBrowse();
                case 'monkey';        app.View.monkey.Value   = value;  app.listLocations();
                case 'location';      app.View.location.Value = value;  app.listDates();
                case 'date';          app.View.date.Value     = value;  app.listSessions();
                case {'session', 'protocol'};                   app.View.(name).Value = value;
                case {'skipEye', 'skipPD', 'showFig', 'save'};  app.View.(name) = value;
                case 'load';          app.onLoad();
                case 'use';           app.onTaskUse(value.row, value.value);
                case 'behaviorQC';    app.onBehaviorQC();
                case 'spikeQC';       app.onSpikeQC();
                case 'refresh';       app.refreshAnalysis();
                case 'edit';          edit(app.currentProtocol().File);
                case 'registry';      edit('ProtocolRegistry');
                case {'first', 'last'};  app.onTrialEdit(name, value);
                case 'allTrials';     app.onResetTrials();
                case 'go';            app.onGo();
                case 'closeFigures';  app.onCloseFigures();
                otherwise;            app.addLog('Unknown action: %s', name);
            end
            if isvalid(app);  app.pushView();  end      % the window may have been closed
        end
    end

    % =====================================================================
    % Session selection: each level refills the ones below it
    % =====================================================================
    methods (Access = private)
        function onBasePath(app, p)
            app.View.basePath = p;
            if isfolder(p)
                setpref('JLabHub', 'BasePath', p);
            else
                app.addLog('Folder not found: %s', p);
            end
            app.listMonkeys();
        end

        function onBrowse(app)
            p = uigetdir(app.View.basePath, 'Folder that holds the "Monkey <name>" folders');
            figure(app.Fig);
            if ischar(p);  app.onBasePath(p);  end
        end

        function listMonkeys(app)
            names = subfolders(app.View.basePath);
            names = names(startsWith(names, 'Monkey '));
            app.View.monkey = choices(extractAfter(names, 'Monkey '), app.DEFAULT_MONKEY);
            app.listLocations();
        end

        function listLocations(app)
            p = app.monkeyFolder();
            names = subfolders(p);
            names = names(cellfun(@(n) isfolder(fullfile(p, n, app.EXPORT_DIR)), names));
            app.View.location = choices(names, 'in_lab');
            app.listDates();
        end

        function listDates(app)
            names = subfolders(app.exportFolder());
            names = names(~cellfun('isempty', regexp(names, '^\d{4}-\d{2}-\d{2}', 'once')));
            names = flip(sort(names));                  % newest first
            app.View.date = choices(names, latestUntilToday(names));
            app.listSessions();
        end

        function listSessions(app)
            labels = listExportSessions(app.dateFolder());
            labels(cellfun('isempty', labels)) = {app.NO_SESSION};
            app.View.session = choices(labels, '');
        end

        function p = monkeyFolder(app)
            p = fullfile(app.View.basePath, ['Monkey ' app.View.monkey.Value]);
        end

        function p = exportFolder(app)
            p = fullfile(app.monkeyFolder(), app.View.location.Value, app.EXPORT_DIR);
        end

        function p = dateFolder(app)
            p = fullfile(app.exportFolder(), app.View.date.Value);
        end

        function onLoad(app)
            v = app.View;
            label = v.session.Value;
            if strcmp(label, app.NO_SESSION);  label = '';  end
            src = struct('Folder', app.dateFolder(), 'Session', label, ...
                'SkipEye', v.skipEye, 'SkipPhotodiode', v.skipPD);
            where = {v.monkey.Value, v.location.Value, v.date.Value, label};
            where = where(~cellfun('isempty', where));

            app.guarded(['Load ' strjoin(where, ', ')], @doLoad);
            function doLoad()
                app.Session = loadAnalysisSession(src);
                app.View.loadedName = strjoin(where([1 3:end]), ', ');
                app.showSession();
            end
        end
    end

    % =====================================================================
    % Loaded session: task table, QC figures
    % =====================================================================
    methods (Access = private)
        function showSession(app)
            s = app.Session;
            B = s.Behavior;
            tasks = cellstr(string(B.Task));
            kept  = ismember(tasks, s.KeptTasks);
            [~, k] = ismember(string(s.TrialsRaw.Task), string(tasks));
            nTrials = accumarray(k(k > 0), 1, [numel(tasks) 1]);
            app.View.tasks = table(kept, tasks, nTrials, B.SuccessfulTrials, nTrials .* kept, ...
                'VariableNames', {'Use', 'Task', 'Trials', 'Successful', 'Kept'});
            app.onResetTrials();
            app.showUnits();
            app.refreshAnalysis();
        end

        function showUnits(app)
            kept = app.Session.UnitKept;
            if isempty(kept)
                app.View.units = 'Units: no spike data';
            else
                app.View.units = sprintf('Units kept: %d of %d', sum(kept), numel(kept));
            end
        end

        function onTaskUse(app, r, tf)
            % A task the screening dropped cannot be selected.
            app.View.tasks.Use(r) = tf && app.View.tasks.Kept(r) > 0;
            app.refreshAnalysis();
        end

        function onBehaviorQC(app)
            app.guarded('Behavior QC', @() behaviorCheck( ...
                app.Session.TrialsRaw, true, app.Session.SavePath, false));
        end

        function onSpikeQC(app)
            % The navigator blocks until closed, then returns the unit exclusions.
            app.addLog('Close the spike navigator to apply its unit exclusions.');
            app.guarded('Spike QC', @doRun);
            function doRun()
                s = app.Session;
                wave = [];
                if ~isempty(s.WaveformPath)
                    wave = loadExportProduct(s.WaveformPath, {'online_spike_waveform'});
                end
                S = spikeCheck(s.SpikeAll, wave, s.TrialsRaw, s.SavePath, true, false, 1000);
                if ~isvalid(app) || ~isgraphics(app.Fig);  return;  end
                app.Session = applySessionScreening(s, S);
                app.showUnits();
            end
        end
    end

    % =====================================================================
    % Analysis: protocol list, trial range, run
    % =====================================================================
    methods (Access = private)
        function t = selectedTasks(app)
            t = app.View.tasks.Task(app.View.tasks.Use);
        end

        function refreshAnalysis(app)
            % Re-reads the registry, so a saved edit shows up without a restart.
            old = app.View.protocol.Value;
            try
                app.Protocols = listProtocols(ProtocolRegistry(), app.selectedTasks());
            catch ME
                app.Protocols = struct([]);
                app.reportError('Protocol registry', ME);
            end
            names = {};
            if ~isempty(app.Protocols);  names = {app.Protocols.Name};  end
            app.View.protocol = choices(names, old);
        end

        function p = currentProtocol(app)
            p = app.Protocols(strcmp({app.Protocols.Name}, app.View.protocol.Value));
        end

        function onResetTrials(app)
            app.View.first = 1;
            app.View.last  = height(app.Session.Comments);
        end

        function onTrialEdit(app, name, value)
            app.View.(name) = min(max(round(value), 1), height(app.Session.Comments));
            r = sort([app.View.first app.View.last]);
            app.View.first = r(1);
            app.View.last  = r(2);
        end

        function tf = isFullRange(app)
            tf = ~isempty(app.Session) && app.View.first == 1 && ...
                app.View.last == height(app.Session.Comments);
        end

        function onGo(app)
            p = app.currentProtocol();
            opts = struct('Tasks', {app.selectedTasks()}, ...
                'TrialRange', [app.View.first app.View.last], ...
                'Plot', app.View.showFig, 'Save', app.View.save);
            label = sprintf('%s, trials %d-%d', p.Name, opts.TrialRange);
            nOpened = app.guarded(label, @doRun);
            if opts.Plot && nOpened == 0
                app.addLog('  No figure opened: see the command window for the reason.');
            end
            function doRun()
                app.Result = [];
                app.Result = runProtocol(app.Session, p, opts);
            end
        end

        function onCloseFigures(app)
            % Only figures opened from the hub; one may close others with it.
            for f = app.Figures
                if ~isgraphics(f);  continue;  end
                try
                    close(f);
                catch
                    % Its own close function fails, e.g. the protocol file was
                    % edited while the figure was open.
                    delete(f);
                end
            end
            app.Figures = app.Figures(isgraphics(app.Figures));
        end
    end

    % =====================================================================
    % Shared: guarded execution, log
    % =====================================================================
    methods (Access = private)
        function nOpened = guarded(app, label, fcn)
            % Run fcn with the controls locked; an error is logged and the hub
            % stays usable. New figures are remembered for "Close figures"; their
            % number is returned (NaN after an error).
            nOpened = NaN;
            before = findall(groot, 'Type', 'figure');
            app.addLog('%s ...', label);
            app.setBusy(true);
            t0 = tic;
            try
                fcn();
                note = sprintf('  done (%.1f s)', toc(t0));
            catch ME
                note = '';
                app.reportError(label, ME);
            end
            if ~isvalid(app) || ~isgraphics(app.Fig);  return;  end   % closed meanwhile
            opened = setdiff(findall(groot, 'Type', 'figure'), before);
            app.Figures = [app.Figures(isgraphics(app.Figures)), opened(:)'];
            if ~isempty(note)
                nOpened = numel(opened);
                app.addLog('%s', note);
            end
            app.setBusy(false);
        end

        function reportError(app, label, ME)
            fprintf(2, '%s\n', getReport(ME, 'extended'));
            app.addLog('  ERROR in %s: %s', label, ME.message);
        end

        function setBusy(app, tf)
            if ~isgraphics(app.Fig);  return;  end
            app.Busy = tf;
            app.pushView();
            drawnow;
        end

        function addLog(app, fmt, varargin)
            msg = sprintf(fmt, varargin{:});
            app.View.log{end + 1} = [char(datetime('now', 'Format', 'HH:mm:ss')) ' ' msg];
            app.pushView();
        end
    end
end

% =========================================================================
% Local helpers
% =========================================================================
function names = subfolders(p)
    names = {};
    if ~isfolder(p);  return;  end
    d = dir(p);
    names = {d([d.isdir] & ~startsWith({d.name}, '.')).name};
end

function name = latestUntilToday(names)
% The most recent date folder that is not in the future ('' = none). names: newest first.
    dates = string(regexp(names, '^\d{4}-\d{2}-\d{2}', 'match', 'once'));
    k = find(dates <= string(datetime('today', 'Format', 'yyyy-MM-dd')), 1);
    name = '';
    if ~isempty(k);  name = names{k};  end
end

function list = choices(items, prefer)
% Content of a dropdown, selecting `prefer` when it is among the items, else the first.
    list = struct('Items', {items}, 'Value', '');
    if ismember(prefer, items);  list.Value = prefer;
    elseif ~isempty(items);      list.Value = items{1};  end
end

function v = initialView()
% Every field the page reads, except .on (which controls are enabled).
    none  = choices({}, '');
    tasks = table(false(0, 1), cell(0, 1), zeros(0, 1), zeros(0, 1), zeros(0, 1), ...
        'VariableNames', {'Use', 'Task', 'Trials', 'Successful', 'Kept'});
    v = struct('basePath', '', 'monkey', none, 'location', none, 'date', none, ...
        'session', none, 'skipEye', false, 'skipPD', false, ...
        'loadedName', '', 'tasks', tasks, 'units', '', ...
        'protocol', none, 'first', 1, 'last', 1, 'showFig', true, 'save', false, ...
        'log', {{}});
end
