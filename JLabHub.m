classdef JLabHub < handle
% Interactive hub: load a session once, then run any registered protocol on any
% of its tasks and trial range without reloading.
%
%   JLabHub          opens the window
%   hub = JLabHub    also returns a handle: hub.Session is the loaded session,
%                    hub.Result the last protocol's output
%
% Protocols come from Protocol/ProtocolRegistry.m (one line per protocol). This
% class only holds widgets and state; loading and running live in
% loadAnalysisSession and runProtocol, which also work without the hub.
% BlackRockFileAnalyzer.m is independent of all of this.
%
% Xuefei Yu Dec 2026

    properties (SetAccess = private)
        Session = []        % loaded session (loadAnalysisSession), [] = none
        Result  = []        % output of the last protocol run
        Fig                 % the hub window
    end

    properties (Access = private)
        W = struct()                    % widgets
        Protocols = struct([])          % entries behind the protocol dropdown
        Figures = gobjects(0)           % figures opened by protocols / QC
        Busy = false
    end

    properties (Constant, Access = private)
        DEFAULT_PATH = '/Users/xuefeiyu/Documents/XuefeiFile/WorkRelated/Data'
        EXPORT_DIR   = 'export_data'
        NO_SESSION   = '(unlabelled)'   % export made before session labels
        THEME = struct( ...             % every color of the window
            'text',     '#2E1650', 'buttonText', '#FFFFFF', 'field', '#FFFFFF', ...
            'window',   '#F3EEFB', ...  % also the table's second stripe
            'session',  '#D9CCF5', 'summary', '#EBD3F3', ...    % panels
            'analysis', '#CFD2F7', 'log',     '#E6E0F0', ...
            'load',     '#5B21B6', 'go',      '#A21CAF', ...    % buttons
            'tool',     '#7C5CC4', 'select',  '#4F56B8', 'close', '#6B6280')
    end

    methods
        function app = JLabHub()
            % Same path rule as the scripts: root non-recursively, never genpath'd.
            root = fileparts(mfilename('fullpath'));
            addpath(root);
            addpath(genpath(fullfile(root, 'ToolsAndFunctions')));
            addpath(genpath(fullfile(root, 'Protocol')));

            app.buildWindow();
            app.W.base.Value = getpref('JLabHub', 'BasePath', app.DEFAULT_PATH);
            app.listMonkeys();
            app.refreshAnalysis();
            app.addLog('Choose a session and press Load.');
            if nargout == 0;  clear app;  end    % the window keeps the object alive
        end
    end

    % =====================================================================
    % Session selection: each level refills the ones below it
    % =====================================================================
    methods (Access = private)
        function onBasePath(app)
            if isfolder(app.W.base.Value)
                setpref('JLabHub', 'BasePath', app.W.base.Value);
            else
                app.addLog('Folder not found: %s', app.W.base.Value);
            end
            app.listMonkeys();
        end

        function onBrowse(app)
            p = uigetdir(app.W.base.Value, 'Folder that holds the "Monkey <name>" folders');
            figure(app.Fig);
            if ischar(p)
                app.W.base.Value = p;
                app.onBasePath();
            end
        end

        function listMonkeys(app)
            names = subfolders(app.W.base.Value);
            names = names(startsWith(names, 'Monkey '));
            setItems(app.W.monkey, extractAfter(names, 'Monkey '), '');
            app.listLocations();
        end

        function listLocations(app)
            p = app.monkeyFolder();
            names = subfolders(p);
            names = names(cellfun(@(n) isfolder(fullfile(p, n, app.EXPORT_DIR)), names));
            setItems(app.W.location, names, 'in_lab');
            app.listDates();
        end

        function listDates(app)
            names = subfolders(app.exportFolder());
            names = names(~cellfun('isempty', regexp(names, '^\d{4}-\d{2}-\d{2}', 'once')));
            setItems(app.W.date, flip(sort(names)), '');       % newest first
            app.listSessions();
        end

        function listSessions(app)
            labels = listExportSessions(app.dateFolder());
            labels(cellfun('isempty', labels)) = {app.NO_SESSION};
            setItems(app.W.session, labels, '');
            app.updateEnabled();
        end

        % char(): the Value of a dropdown without items is {}, not ''.
        function p = monkeyFolder(app)
            p = fullfile(app.W.base.Value, ['Monkey ' char(app.W.monkey.Value)]);
        end

        function p = exportFolder(app)
            p = fullfile(app.monkeyFolder(), char(app.W.location.Value), app.EXPORT_DIR);
        end

        function p = dateFolder(app)
            p = fullfile(app.exportFolder(), char(app.W.date.Value));
        end

        function onLoad(app)
            label = app.W.session.Value;
            if strcmp(label, app.NO_SESSION);  label = '';  end
            src = struct('Folder', app.dateFolder(), 'Session', label, ...
                'SkipEye', app.W.skipEye.Value, 'SkipPhotodiode', app.W.skipPD.Value);
            recName = strtrim(sprintf('%s  %s  %s', app.W.monkey.Value, app.W.date.Value, label));

            app.guarded(['Load ' recName], @doLoad);
            function doLoad()
                app.Session = loadAnalysisSession(src);
                app.W.summaryPanel.Title = ['Loaded: ' recName];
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
            app.W.tasks.Data = table(kept, tasks, nTrials, B.SuccessfulTrials, kept, ...
                'VariableNames', {'Use', 'Task', 'Trials', 'Successful', 'Kept'});

            n = height(s.Comments);
            set([app.W.first app.W.last], 'Limits', [1 max(n, 2)]);
            app.onResetTrials();
            app.showUnits();
            app.refreshAnalysis();
        end

        function showUnits(app)
            kept = app.Session.UnitKept;
            if isempty(kept)
                app.W.units.Text = 'Units: no spike data';
            else
                app.W.units.Text = sprintf('Units kept: %d of %d', sum(kept), numel(kept));
            end
        end

        function onTaskEdit(app, evt)
            % A task the screening dropped cannot be selected.
            r = evt.Indices(1);
            if ~app.W.tasks.Data.Kept(r) && app.W.tasks.Data.Use(r)
                app.W.tasks.Data.Use(r) = false;
                app.addLog('%s has too few successful trials and was screened out.', ...
                    app.W.tasks.Data.Task{r});
            end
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
            t = {};
            if ~isempty(app.Session)
                t = app.W.tasks.Data.Task(app.W.tasks.Data.Use);
            end
        end

        function refreshAnalysis(app)
            % Re-reads the registry, so a saved edit shows up without a restart.
            old = app.W.protocol.Value;
            try
                app.Protocols = listProtocols(ProtocolRegistry(), app.selectedTasks());
            catch ME
                app.Protocols = struct([]);
                app.reportError('Protocol registry', ME);
            end
            names = {};
            if ~isempty(app.Protocols);  names = {app.Protocols.Name};  end
            setItems(app.W.protocol, names, old);
            app.updateEnabled();
        end

        function p = currentProtocol(app)
            p = app.Protocols(strcmp({app.Protocols.Name}, app.W.protocol.Value));
        end

        function onResetTrials(app)
            app.W.first.Value = 1;
            app.W.last.Value  = height(app.Session.Comments);
            app.updateEnabled();
        end

        function onTrialEdit(app)
            r = sort([app.W.first.Value app.W.last.Value]);
            app.W.first.Value = r(1);
            app.W.last.Value  = r(2);
            app.updateEnabled();
        end

        function tf = isFullRange(app)
            tf = ~isempty(app.Session) && app.W.first.Value == 1 && ...
                app.W.last.Value == height(app.Session.Comments);
        end

        function onGo(app)
            p = app.currentProtocol();
            opts = struct('Tasks', {app.selectedTasks()}, ...
                'TrialRange', [app.W.first.Value app.W.last.Value], ...
                'Plot', app.W.showFig.Value, 'Save', app.W.save.Value);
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

        function onEdit(app)
            edit(app.currentProtocol().File);
        end

        function onCloseFigures(app)
            % Only figures opened from the hub; one may close others with it.
            for f = app.Figures
                if isgraphics(f);  close(f);  end
            end
            app.Figures = app.Figures(isgraphics(app.Figures));
        end
    end

    % =====================================================================
    % Shared: guarded execution, enable state, log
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
            pointers = {'arrow', 'watch'};
            app.Fig.Pointer = pointers{1 + tf};
            app.updateEnabled();
            drawnow;
        end

        function updateEnabled(app)
            w = app.W;
            idle   = ~app.Busy;
            loaded = idle && ~isempty(app.Session);
            ready  = loaded && ~isempty(app.Protocols);
            full   = app.isFullRange();
            if ~isempty(app.Session) && ~full;  w.save.Value = false;  end

            set([w.base w.browse w.monkey w.location w.date w.session w.skipEye w.skipPD], ...
                'Enable', idle);
            w.load.Enable = idle && ~isempty(w.session.Value);
            w.tasks.Enable = char(matlab.lang.OnOffSwitchState(loaded));   % tables take text only
            set([w.behaviorQC w.first w.last w.reset], 'Enable', loaded);
            w.spikeQC.Enable = loaded && ~isempty(app.Session.SpikeAll);
            set([w.protocol w.edit w.go w.showFig], 'Enable', ready);
            w.save.Enable     = ready && full;
            w.registry.Enable = idle;
            w.closeFigs.Enable = idle;
        end

        function addLog(app, fmt, varargin)
            if ~isgraphics(app.Fig);  return;  end
            msg = sprintf(fmt, varargin{:});
            old = app.W.log.Value;
            old(cellfun('isempty', old)) = [];           % an empty area holds one blank line
            app.W.log.Value = [old; {[char(datetime('now', 'Format', 'HH:mm:ss')) '  ' msg]}];
            scroll(app.W.log, 'bottom');
        end
    end

    % =====================================================================
    % Layout
    % =====================================================================
    methods (Access = private)
        function buildWindow(app)
            app.Fig = uifigure('Name', 'JLab Hub', 'Position', [80 80 640 760]);
            main = uigridlayout(app.Fig, [4 1], 'RowHeight', {140, '1.2x', 170, '1x'});
            cb = @(f) (@(~, ~) f());

            % --- Session ---
            app.W.sessionPanel = uipanel(main, 'Title', 'Session');
            g = uigridlayout(app.W.sessionPanel, [3 5], ...
                'RowHeight', {24, 24, 24}, 'ColumnWidth', {70, '1x', '1x', '1x', '1x'}, 'RowSpacing', 8);
            uilabel(g, 'Text', 'Base path');
            app.W.base = uieditfield(g, 'text', 'ValueChangedFcn', cb(@app.onBasePath));
            app.W.base.Layout.Column = [2 4];
            app.W.browse = uibutton(g, 'Text', 'Browse', 'ButtonPushedFcn', cb(@app.onBrowse));
            uilabel(g, 'Text', 'Recording');
            app.W.monkey   = uidropdown(g, 'Tooltip', 'Monkey',   'ValueChangedFcn', cb(@app.listLocations));
            app.W.location = uidropdown(g, 'Tooltip', 'Location', 'ValueChangedFcn', cb(@app.listDates));
            app.W.date     = uidropdown(g, 'Tooltip', 'Date',     'ValueChangedFcn', cb(@app.listSessions));
            app.W.session  = uidropdown(g, 'Tooltip', 'Session',  'ValueChangedFcn', cb(@app.updateEnabled));
            app.W.skipEye = uicheckbox(g, 'Text', 'Skip eyes and RT');
            app.W.skipEye.Layout.Column = [2 3];
            app.W.skipPD  = uicheckbox(g, 'Text', 'Skip photodiode');
            app.W.load    = uibutton(g, 'Text', 'Load', 'ButtonPushedFcn', cb(@app.onLoad));

            % --- Summary ---
            app.W.summaryPanel = uipanel(main, 'Title', 'No session loaded');
            g = uigridlayout(app.W.summaryPanel, [2 3], 'RowHeight', {'1x', 24}, 'ColumnWidth', {'1x', 110, 110});
            app.W.tasks = uitable(g, 'ColumnName', {'Use', 'Task', 'Trials', 'Successful', 'Kept'}, ...
                'RowName', {}, 'ColumnWidth', {45, 'auto', 70, 85, 50}, ...
                'ColumnEditable', [true false false false false], ...
                'CellEditCallback', @(~, e) app.onTaskEdit(e));
            app.W.tasks.Layout.Column = [1 3];
            app.W.units      = uilabel(g, 'Text', '');
            app.W.behaviorQC = uibutton(g, 'Text', 'Behavior QC', 'ButtonPushedFcn', cb(@app.onBehaviorQC));
            app.W.spikeQC    = uibutton(g, 'Text', 'Spike QC',    'ButtonPushedFcn', cb(@app.onSpikeQC));

            % --- Analysis ---
            app.W.analysisPanel = uipanel(main, 'Title', 'Analysis');
            g = uigridlayout(app.W.analysisPanel, [4 5], ...
                'RowHeight', {24, 24, 24, 24}, 'ColumnWidth', {70, '1x', '1x', 100, 100}, 'RowSpacing', 8);
            uilabel(g, 'Text', 'Protocol');
            app.W.protocol = uidropdown(g, 'Items', {}, 'DropDownOpeningFcn', cb(@app.refreshAnalysis));
            app.W.protocol.Layout.Column = [2 3];
            app.W.edit     = uibutton(g, 'Text', 'Edit protocol', 'ButtonPushedFcn', cb(@app.onEdit));
            app.W.registry = uibutton(g, 'Text', 'Add protocol', 'ButtonPushedFcn', @(~, ~) edit('ProtocolRegistry'), ...
                'Tooltip', 'Open ProtocolRegistry.m: one line per protocol');
            num = {'numeric', 'Limits', [1 2], 'RoundFractionalValues', 'on', ...
                'ValueDisplayFormat', '%d', 'Value', 1, 'ValueChangedFcn', cb(@app.onTrialEdit)};
            uilabel(g, 'Text', 'Trials', 'Tooltip', 'Trial order over the whole recording, all tasks');
            app.W.first = uieditfield(g, num{:});
            app.W.last  = uieditfield(g, num{:});
            app.W.reset = uibutton(g, 'Text', 'All trials', 'ButtonPushedFcn', cb(@app.onResetTrials));
            app.W.showFig = uicheckbox(g, 'Text', 'Show figures', 'Value', true);
            app.W.showFig.Layout.Row = 3;  app.W.showFig.Layout.Column = 2;
            app.W.save = uicheckbox(g, 'Text', 'Save output', 'Tooltip', ...
                'Let the protocol write its caches and summaries. Full trial range only.');
            app.W.save.Layout.Row = 3;     app.W.save.Layout.Column = 3;
            app.W.go = uibutton(g, 'Text', 'Go', 'ButtonPushedFcn', cb(@app.onGo));
            app.W.go.Layout.Row = 4;       app.W.go.Layout.Column = [2 3];
            app.W.closeFigs = uibutton(g, 'Text', 'Close figures', 'ButtonPushedFcn', cb(@app.onCloseFigures));
            app.W.closeFigs.Layout.Row = 4;  app.W.closeFigs.Layout.Column = [4 5];

            % --- Log ---
            app.W.logPanel = uipanel(main, 'Title', 'Log');
            g = uigridlayout(app.W.logPanel, [1 1]);
            app.W.log = uitextarea(g, 'Editable', 'off');

            app.applyTheme();
        end

        function applyTheme(app)
            % Colors and fonts only; the palette is THEME.
            w = app.W;
            c = app.THEME;
            theme(app.Fig, 'light');            % dark mode would mix with the palette
            app.Fig.Color = c.window;
            set(findall(app.Fig, 'Type', 'uigridlayout'), 'BackgroundColor', c.window);
            set(findall(app.Fig, '-property', 'FontColor'), 'FontColor', c.text);

            panels = {w.sessionPanel, c.session; w.summaryPanel, c.summary; ...
                      w.analysisPanel, c.analysis; w.logPanel, c.log};
            for k = 1:size(panels, 1)
                [pnl, clr] = panels{k, :};
                set(pnl, 'BackgroundColor', clr, 'ForegroundColor', c.text, ...
                    'FontWeight', 'bold', 'FontAngle', 'italic', 'FontSize', 14);
                pnl.Children.BackgroundColor = clr;     % the grid covers the panel
            end

            set([w.base w.first w.last w.log w.monkey w.location w.date w.session w.protocol], ...
                'BackgroundColor', c.field);
            w.tasks.BackgroundColor = hex2rgb({c.field; c.window});
            w.tasks.ForegroundColor = c.text;

            buttons = {w.load, c.load; w.go, c.go; w.closeFigs, c.close; ...
                [w.browse w.reset], c.select; ...
                [w.behaviorQC w.spikeQC w.edit w.registry], c.tool};
            for k = 1:size(buttons, 1)
                set(buttons{k, 1}, 'BackgroundColor', buttons{k, 2}, ...
                    'FontColor', c.buttonText, 'FontWeight', 'bold');
            end
            set([w.load w.go], 'FontSize', 14, 'FontAngle', 'italic');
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

function setItems(dd, items, prefer)
% Fill a dropdown, selecting `prefer` when it is among the items, else the first.
    dd.Items = items;
    if isempty(items);  return;  end
    if ismember(prefer, items);  dd.Value = prefer;  else;  dd.Value = items{1};  end
end
