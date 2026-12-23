function session = applySessionScreening(session, spikeSummary)
% Set which tasks and units of a loaded session are analyzed (ScreenSession).
% Separate from loading so unit exclusions edited in the spike navigator can be
% applied without reloading.
%
%   session      - struct from loadAnalysisSession.
%   spikeSummary - per-unit table from PrepareSpikes / spikeCheck ([] = no spikes).
%
% Adds .SpikeSummary, .KeptTasks (cellstr), .UnitKept (logical, per unit) and
% .Spike (the raster of the kept units).
%
% Xuefei Yu Dec 2026

    [dropTasks, dropUnits] = ScreenSession(session.Behavior, spikeSummary, session.CfgScreen);
    allTasks = cellstr(string(session.Behavior.Task));

    session.SpikeSummary = spikeSummary;
    session.KeptTasks    = allTasks(~ismember(allTasks, cellstr(string(dropTasks))));
    session.UnitKept     = ~dropUnits;
    session.Spike        = [];
    if ~isempty(session.SpikeAll)
        session.Spike = screenSpikeData(session.SpikeAll, dropUnits);
    end
end
