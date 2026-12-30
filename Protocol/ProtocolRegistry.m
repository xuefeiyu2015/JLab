function R = ProtocolRegistry()
% The one list of analysis protocols JLabHub can run.
%
% TO ADD A PROTOCOL: write its function in Protocol/<TaskName>/ (or
% Protocol/MultiTask/ when it spans tasks), then add ONE entry(...) line below.
% The hub's protocol list, Go button and Edit button all read this file, and
% pick up a saved edit without restarting the hub.
%
% Each entry:
%   Name  - label shown in the hub (unique).
%   Scope - 'session'      one recording session at a time (what the hub runs)
%           'multisession' / 'population' are reserved for batch / summary-table
%           protocols; the hub does not list them yet.
%   Tasks - task name(s) as they appear in comments.Task. {} = any task.
%   Match - 'any': offered when at least one of Tasks is selected, and run on
%                  whichever of them are selected.
%           'all': offered only when every one of Tasks is selected.
%   File  - function name the Edit button opens.
%   Run   - @(data, opts) adapter that calls the protocol. It is where differing
%           protocol signatures are absorbed, so protocols need no common one.
%             data - from SetupDataForTask: .comments .eyes .spike, scoped to
%                    the protocol's tasks (trials of all of them, in recording
%                    order; use data.comments.Task to tell them apart).
%             opts - .cfg       protocol config struct ([] = its defaults)
%                    .plot      draw figures
%                    .savePath  session folder, or '' = write nothing
%                    .reCompute ignore the protocol's own cache
%                    .refData   data of RefTasks, [] when there is none
%   RefTasks - (optional) tasks the protocol only needs as a reference, e.g. the
%           saccade tasks for the RF. They need not be selected, and always come
%           with all their trials, whatever trial range is chosen.
%
% BlackRockFileAnalyzer.m does not use this file: its switch block is separate.
%
% Xuefei Yu Dec 2026

    SACCADE    = {'visual_saccades_experiment', 'memory_saccades_experiment'};
    TIME_DELAY = {'time_delay_experiment'};

    R = [
        entry('RF map (visual + memory saccade)', 'session', SACCADE, 'any', 'RFPlot', ...
            @(d, o) RFPlot(d, o.cfg, o.plot, o.savePath, o.reCompute))

        entry('Time discrimination: psychometrics', 'session', TIME_DELAY, 'all', 'TimeDiscriminationBehavior', ...
            @(d, o) TimeDiscriminationBehavior(d, o.cfg, o.plot))

        entry('Time discrimination: eccentricity ratio', 'session', TIME_DELAY, 'all', 'TimeDiscriminationEccentricity', ...
            @(d, o) TimeDiscriminationEccentricity(d, o.cfg, o.plot))

        entry('Time delay: neural responses', 'session', TIME_DELAY, 'all', 'TimeDelayNeural', ...
            @(d, o) TimeDelayNeural(d, o.cfg, o.plot, o.refData), SACCADE)
        ];

    [~, first] = unique({R.Name}, 'stable');
    if numel(first) < numel(R)
        dup = R(setdiff(1:numel(R), first)).Name;
        error('ProtocolRegistry:DuplicateName', 'Protocol name "%s" is registered twice.', dup);
    end
end

function e = entry(name, scope, tasks, match, file, run, refTasks)
% One registry row, with typos caught here instead of at run time.
    if nargin < 7;  refTasks = {};  end
    scope = validatestring(scope, {'session', 'multisession', 'population'});
    match = validatestring(match, {'any', 'all'});
    e = struct('Name', name, 'Scope', scope, 'Tasks', {cellstr(tasks)}, ...
        'Match', match, 'File', file, 'Run', run, 'RefTasks', {cellstr(refTasks)});
end
