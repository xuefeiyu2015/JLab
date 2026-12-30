function result = TimeDelayNeural(data, cfg, plotFlag, rfData)
% Neural responses in the time-delay task, by delay and RF side.
%
% Five figures per unit, one colour per delay (requested target 2 offset):
%   1. Target 1 in RF (solid) vs opposite (dashed), aligned on target 1 onset
%      and on saccade onset. Correct trials; at zero delay "correct" is
%      arbitrary, so every trial with a choice counts, solid = choice towards
%      the RF, dashed = choice away.
%   2. Visual response, correct + wrong trials: target 1 in RF and target 2 in RF
%      (columns; zero-delay trials appear in both), each aligned on target 1
%      onset (top) and on target 2 onset (bottom), and
%      heatmaps of the mean rate after target 1 / target 2 onset over that
%      target's position. The heatmaps use delays >= cfg.MapMinDelayMs only, so
%      target 2 cannot fall inside the target 1 window.
%   3. Correct (solid) vs error (dashed), for target 1 in RF and opposite,
%      aligned as in figure 1. No zero delay.
%   4. Mean rate +- SEM over trials against delay, one panel per time window
%      after target 1 onset (cfg.AvgWinMs). Groups and line styles of figure 1, but
%      correct + wrong trials.
%   5. As figure 1, with correct + wrong trials.
%
% Grey shade: targets on the screen, as in RFPlot -- from the onset of the target
% the panel is aligned on to targets off (median over trials).
%
% "In RF" is by HEMIFIELD: jittered targets on one side are pooled. The RF side
% is the hemifield of the sector with the strongest visual response in the
% saccade tasks (findRFSector, the rule RFPlot uses), or cfg.RFSide.
%
%   data     - time-delay trials scoped by SetupDataForTask (.comments, .spike).
%   cfg      - optional struct:
%                .RFSide        'auto' (default), 'left' or 'right'
%                .T1WinMs       figures 1/3, target 1 aligned  [-200 1000]
%                .SacWinMs      figures 1/3, saccade aligned   [-400 200]
%                .VisWinMs      figure 2, target 1 aligned     [-100 400]
%                .VisT2WinMs    figure 2, target 2 aligned     [-300 400]
%                .MapWinMs      heatmap window from onset      [50 100]
%                .AvgWinMs      figure 4, one [from to] row per panel
%                               [0 200; 200 500; 500 700; 700 1000]
%                .MapMinDelayMs shortest delay in the heatmaps 100
%                .MinTrials     lines with fewer trials are left out  3
%   plotFlag - (default true) open the browser; false = compute only.
%   rfData   - saccade-task trials of the same session, same layout as data;
%              [] = none (then set cfg.RFSide or pick the side in the browser).
%
% Returns result: .delays, .cfg, and .units(k) with .Channel .Unit .rf (sector)
% .rfSide (-1 left, 1 right, 0 unknown) .psth (figures 1, 3 and 5; .avg:
% figure 4, .mean .sem .n as delays x [in RF, opposite] x windows) .vis (figure 2).
% PSTHs are computePSTH structs, delays x groups.
%
% Xuefei Yu Dec 2026

    if nargin < 2;                       cfg      = [];    end
    if nargin < 3 || isempty(plotFlag);  plotFlag = true;  end
    if nargin < 4;                       rfData   = [];    end
    cfgWarnUnknown(cfg, {'RFSide', 'T1WinMs', 'SacWinMs', 'VisWinMs', 'VisT2WinMs', 'MapWinMs', ...
        'AvgWinMs', 'MapMinDelayMs', 'MinTrials'}, 'cfg');
    Q = struct('t1',  cfgField(cfg, 'T1WinMs',  [-200 1000]), ...
               'sac', cfgField(cfg, 'SacWinMs', [-400 200]), ...
               'vis', cfgField(cfg, 'VisWinMs', [-100 400]), ...
               'vis2', cfgField(cfg, 'VisT2WinMs', [-300 400]), ...
               'map', cfgField(cfg, 'MapWinMs', [50 100]), ...
               'avg', cfgField(cfg, 'AvgWinMs', [0 200; 200 500; 500 700; 700 1000]), ...
               'minDelay', cfgField(cfg, 'MapMinDelayMs', 100), ...
               'minN',     cfgField(cfg, 'MinTrials', 3));
    SIDES   = {'auto', 'left', 'right'};
    sideIdx = find(strcmpi(cfgField(cfg, 'RFSide', 'auto'), SIDES), 1);
    if isempty(sideIdx)
        error('TimeDelayNeural:RFSide', 'cfg.RFSide must be ''auto'', ''left'' or ''right''.');
    end

    result = struct('delays', [], 'cfg', Q, 'units', []);
    if ~hasRaster(data)
        disp('TimeDelayNeural: no spike raster to analyze.');
        return
    end

    spike  = data.spike;
    F      = trialFacts(data.comments, spike.timeseq.alignedrawtime(:));
    if ~any(F.choiceMade)
        disp('TimeDelayNeural: no trial with a choice.');
        return
    end
    delays = unique(F.delay(F.choiceMade & ~isnan(F.delay)));
    P      = rfMapParams();
    chan   = spike.info.Channel_Number(:);
    unit   = spike.info.Unit_No(:);
    nUnit  = numel(chan);
    RF     = unitRFs(rfData, chan, unit, P);
    result.delays = delays;

    % Results keyed by unit + their exact inputs (the data is fixed, so nothing
    % needs invalidating).
    cache  = containers.Map('KeyType', 'char', 'ValueType', 'any');

    for k = nUnit:-1:1
        side = rfSideOf(k);
        [A, V] = unitResult(k, side, Q);
        units(k) = struct('Channel', chan(k), 'Unit', unit(k), 'rf', RF{k}, ...
            'rfSide', side, 'psth', A, 'vis', V);
    end
    result.units = units;
    if any([units.rfSide] == 0)
        fprintf(['TimeDelayNeural: no RF side for %d of %d unit(s) (no saccade trials, or RF ' ...
            'straight up/down). Choose Left or Right.\n'], sum([units.rfSide] == 0), nUnit);
    end
    if ~plotFlag;  return;  end

    % =====================================================================
    % Browser
    % =====================================================================
    cur  = 1;
    clrs = delayColors(numel(delays));
    fig  = figure('Name', 'Time delay: target 1 in RF vs opposite', 'Color', 'w', ...
        'Position', [50 80 1450 720]);
    fig2 = figure('Name', 'Time delay: visual response', 'Color', 'w', ...
        'Position', [90 60 1500 900]);
    fig3 = figure('Name', 'Time delay: correct vs error', 'Color', 'w', ...
        'Position', [130 40 1250 950]);
    fig4 = figure('Name', 'Time delay: mean rate by delay', 'Color', 'w', ...
        'Position', [170 60 1000 800]);
    fig5 = figure('Name', 'Time delay: target 1 in RF vs opposite, correct + error', 'Color', 'w', ...
        'Position', [210 80 1250 720]);

    % --- control column (drives all figures) ------------------------
    lbl = @(y, s) uicontrol(fig, 'Style', 'text', 'Units', 'normalized', ...
        'Position', [0.01 y 0.15 0.035], 'String', s, 'BackgroundColor', 'w', ...
        'HorizontalAlignment', 'left');
    edt = @(x, y, v, f) uicontrol(fig, 'Style', 'edit', 'Units', 'normalized', ...
        'Position', [x y 0.065 0.045], 'String', num2str(v), 'Callback', @(~, ~) onWindow(f));
    lbl(0.93, 'Unit');
    unitList = uicontrol(fig, 'Style', 'popupmenu', 'Units', 'normalized', ...
        'Position', [0.01 0.88 0.14 0.045], 'Callback', @(h, ~) selectUnit(h.Value), ...
        'String', arrayfun(@(c, u) sprintf('Ch %d, unit %d', c, u), chan, unit, 'UniformOutput', false));
    uicontrol(fig, 'Style', 'pushbutton', 'Units', 'normalized', 'Position', [0.01 0.82 0.065 0.05], ...
        'String', '< Prev', 'Callback', @(~, ~) selectUnit(mod(cur - 2, nUnit) + 1));
    uicontrol(fig, 'Style', 'pushbutton', 'Units', 'normalized', 'Position', [0.085 0.82 0.065 0.05], ...
        'String', 'Next >', 'Callback', @(~, ~) selectUnit(mod(cur, nUnit) + 1));
    lbl(0.76, 'RF side');
    uicontrol(fig, 'Style', 'popupmenu', 'Units', 'normalized', ...
        'Position', [0.01 0.71 0.14 0.045], 'String', {'Auto (saccade tasks)', 'Left', 'Right'}, ...
        'Value', sideIdx, 'Callback', @(h, ~) onSide(h.Value));
    WINDOWS = {'t1',  'Target 1 aligned (ms)'; 'sac', 'Saccade aligned (ms)'; ...
               'vis', 'Fig 2, target 1 aligned (ms)'; 'vis2', 'Fig 2, target 2 aligned (ms)'; ...
               'map', 'Heatmap window (ms)'};
    ed = struct();
    for w = 1:size(WINDOWS, 1)
        y = 0.64 - 0.088 * (w - 1);
        lbl(y, WINDOWS{w, 2});
        ed.(WINDOWS{w, 1}) = [edt(0.01, y - 0.05, Q.(WINDOWS{w, 1})(1), WINDOWS{w, 1}), ...
                              edt(0.085, y - 0.05, Q.(WINDOWS{w, 1})(2), WINDOWS{w, 1})];
    end
    statusTxt = uicontrol(fig, 'Style', 'text', 'Units', 'normalized', ...
        'Position', [0.01 0.03 0.15 0.18], 'BackgroundColor', 'w', 'HorizontalAlignment', 'left');

    % --- axes -------------------------------------------------------------
    ax1 = pairAxes(uipanel(fig, 'Position', [0.17 0 0.83 1], 'BackgroundColor', 'w', ...
        'BorderType', 'none'), 1);
    tl2 = tiledlayout(fig2, 2, 3, 'TileSpacing', 'compact', 'Padding', 'compact');
    ax2 = arrayfun(@(k) nexttile(tl2, k), [1 4; 2 5; 3 6]);   % columns: up, down
    ax3 = pairAxes(uipanel(fig3, 'Position', [0 0 1 1], 'BackgroundColor', 'w', ...
        'BorderType', 'none'), 2);
    tl4 = tiledlayout(fig4, 'flow', 'TileSpacing', 'compact', 'Padding', 'compact');
    ax4 = arrayfun(@(~) nexttile(tl4), 1:size(Q.avg, 1));
    ax5 = pairAxes(uipanel(fig5, 'Position', [0 0 1 1], 'BackgroundColor', 'w', ...
        'BorderType', 'none'), 1);

    % Closing the control figure closes the whole browser. DeleteFcn, not
    % CloseRequestFcn: the window still closes if this file was edited meanwhile.
    fig.DeleteFcn = @(~, ~) delete([fig2(isgraphics(fig2)), fig3(isgraphics(fig3)), ...
        fig4(isgraphics(fig4)), fig5(isgraphics(fig5))]);
    figure(fig);
    redraw([true true true]);

    % ---------------- callbacks -------------------------------------------
    function selectUnit(k)
        cur = k;
        unitList.Value = k;
        redraw([true true true]);
    end

    function onSide(k)
        sideIdx = k;
        redraw([true true true]);
    end

    function onWindow(f)
        % Figures 1, 3 and 5 share the t1 / sac windows; figure 2 has vis / vis2 / map.
        v = [str2double(ed.(f)(1).String), str2double(ed.(f)(2).String)];
        if all(isfinite(v)) && v(2) - v(1) >= P.BIN_MS
            Q.(f) = v;
        end
        set(ed.(f)(1), 'String', num2str(Q.(f)(1)));     % an invalid entry reverts
        set(ed.(f)(2), 'String', num2str(Q.(f)(2)));
        redraw([ismember(f, {'t1', 'sac'}), ismember(f, {'vis', 'vis2', 'map'}), false]);
    end

    function redraw(changed)
        % changed: [figures 1, 3 and 5; figure 2; figure 4]
        side   = rfSideOf(cur);
        [A, V] = unitResult(cur, side, Q);
        name   = sprintf('Ch %d, unit %d', chan(cur), unit(cur));
        statusTxt.String = statusText(RF{cur}, side, sideIdx > 1, P.deg);
        if changed(1)
            drawFigure1(ax1, A, 1:2, delays, clrs, Q, ...
                [name ': target 1 in RF vs opposite, correct trials']);
            if isgraphics(fig3);  drawFigure3(ax3, A, delays, clrs, Q, name);  end
            if isgraphics(fig5)
                drawFigure1(ax5, A, 7:8, delays, clrs, Q, ...
                    [name ': target 1 in RF vs opposite, correct + error trials']);
            end
        end
        if changed(2) && isgraphics(fig2)
            drawFigure2(ax2, V, delays, clrs, Q, name, P.deg);
        end
        if changed(3) && isgraphics(fig4)
            drawFigure4(ax4, A, delays, clrs, Q, name);
        end
    end

    % ---------------- cached computation ----------------------------------
    function side = rfSideOf(k)
        fixed = [0 -1 1];
        side  = fixed(sideIdx);
        if sideIdx == 1 && ~isempty(RF{k});  side = RF{k}.side;  end
    end

    function out = cached(key, fcn)
        if ~isKey(cache, key);  cache(key) = fcn();  end
        out = cache(key);
    end

    function [A, V] = unitResult(k, side, q)
        % A: figures 1, 3, 4 and 5, V: figure 2. Both [] while the RF side is unknown.
        A = [];  V = [];
        if side == 0;  return;  end
        tc = cached(sprintf('tc%d', k), @() gatherUnitSpikeTimes(spike, [], k));
        G  = cached(sprintf('G%d', side), @() trialGroups(F, side, q.minDelay));
        A.t1  = cached(sprintf('A%d|%d|t1|%g,%g', k, side, q.t1), ...
            @() groupPSTHs(tc, F.t1, F.delay, delays, G.choice, q.t1, P));
        A.sac = cached(sprintf('A%d|%d|sac|%g,%g', k, side, q.sac), ...
            @() groupPSTHs(tc, F.sac, F.delay, delays, G.choice, q.sac, P));
        A.avg = cached(sprintf('avg%d|%d', k, side), ...
            @() groupMeans(windowRates(spike, k, F.t1, q.avg), F.delay, delays, G.choice(:, 7:8)));
        shade  = cached('shade', @() struct('t1', onScreenMs(F, F.t1, F.t1), ...
            't2', onScreenMs(F, F.t2, F.t2), 'sac', onScreenMs(F, F.t1, F.sac)));
        A.shade = shade;
        V.shade = shade;
        V.t1  = cached(sprintf('V%d|%d|%g,%g', k, side, q.vis), ...
            @() groupPSTHs(tc, F.t1, F.delay, delays, G.visual, q.vis, P));
        V.t2  = cached(sprintf('V2%d|%d|%g,%g', k, side, q.vis2), ...
            @() groupPSTHs(tc, F.t2, F.delay, delays, G.visual, q.vis2, P));
        V.t2OnMs = cached('t2On', @() targetGapMs(F, delays));
        V.map = cached(sprintf('M%d|%g,%g', k, q.map), ...
            @() onsetMaps(spike, k, tc, F, G.map, q.map, P));
    end
end

% =========================================================================
% COMPUTATION -- pure
% =========================================================================
function tf = hasRaster(data)
    tf = isstruct(data) && isfield(data, 'spike') && ~isempty(data.spike) && ...
        isfield(data.spike, 'data') && ~isempty(data.spike.data) && height(data.comments) > 0;
end

function F = trialFacts(cd, start)
% Per-trial facts shared by every unit; onsets in s from the trial's Start.
    F.delay = cd.Requested_target_2_time_offset;
    F.side1 = targetSide(cd.Target_1_theta);
    F.side2 = targetSide(cd.Target_2_theta);
    F.choice     = cd.Choose_leftright;                     % -1 left, 1 right
    outcome      = string(cd.Trialoutcome);
    F.choiceMade = ismember(outcome, ["correct", "wrong"]) & ~isnan(F.choice);
    F.correct    = F.choiceMade & outcome == "correct";
    F.t1  = visualOnsetMarker(cd) - start;
    if ismember('Target2OnsetPD', cd.Properties.VariableNames)
        F.t2 = cd.Target2OnsetPD - start;
    else
        F.t2 = cd.Target_2_presented - start;
    end
    F.sac = saccadeOnsetMarker(cd) - start;
    F.off = nan(height(cd), 1);                             % targets off
    offNames = intersect({'Target1OffsetPD', 'Targets_off'}, cd.Properties.VariableNames);
    if ~isempty(offNames);  F.off = cd.(offNames{1}) - start;  end    % photodiode first
    F.pos1 = struct('x', cd.Target_1_position_x, 'y', cd.Target_1_position_y, ...
        'theta', cd.Target_1_theta, 'rho', cd.Target_1_rho, 'presented', ~isnan(cd.Target_1_presented));
    F.pos2 = struct('x', cd.Target_2_position_x, 'y', cd.Target_2_position_y, ...
        'theta', cd.Target_2_theta, 'rho', cd.Target_2_rho, 'presented', ~isnan(cd.Target_2_presented));
end

function side = targetSide(theta)
% -1 left, 1 right, NaN without a position.
    side = double(BlackrockLoader.hemifield(theta));
    side(isnan(theta)) = NaN;
end

function G = trialGroups(F, rfSide, mapMinDelay)
% Trial masks (trials x groups) for one RF side.
    zero    = F.delay == 0;
    in1     = F.side1 == rfSide;
    opp1    = F.side1 == -rfSide;
    wrong   = F.choiceMade & ~F.correct;
    correct = F.correct;
    % Figure 1 (columns 1-2): target 1 in RF, opposite. Zero delay by choice.
    f1 = [(~zero & correct & in1)  | (zero & F.choiceMade & F.choice == rfSide), ...
          (~zero & correct & opp1) | (zero & F.choiceMade & F.choice == -rfSide)];
    % Figure 3 (columns 3-6): in RF correct, error; opposite correct, error.
    f3 = ~zero & [correct & in1, wrong & in1, correct & opp1, wrong & opp1];
    % Figures 4 and 5 (columns 7-8): as figure 1, with the wrong trials too.
    f5 = F.choiceMade & [(~zero & in1)  | (zero & F.choice == rfSide), ...
                         (~zero & opp1) | (zero & F.choice == -rfSide)];
    G.choice = [f1, f3, f5];
    % Figure 2: target 1 in RF, target 2 in RF. Zero delay belongs to both.
    G.visual = F.choiceMade & [zero | in1, zero | F.side2 == rfSide];
    G.map    = F.choiceMade & F.delay >= mapMinDelay;
end

function R = groupPSTHs(tc, marker, delay, delays, groups, win, P)
% computePSTH per delay (rows) and trial group (columns). Computed on a window
% widened by the kernel half-width, so the smoothing has no edge drop.
    pad = P.BIN_MS * (numel(P.kern) - 1) / 2;
    for d = numel(delays):-1:1
        for g = size(groups, 2):-1:1
            idx = find(groups(:, g) & delay == delays(d) & ~isnan(marker));
            r   = computePSTH(tc(idx), marker(idx), win + [-pad pad], P);
            keep   = r.t > win(1) & r.t < win(2);
            r.t    = r.t(keep);
            r.mean = r.mean(keep);
            r.sem  = r.sem(keep);
            R(d, g) = rmfield(r, 'raster');
        end
    end
end

function ms = targetGapMs(F, delays)
% Median measured target 2 - target 1 onset per delay (ms).
    gap = (F.t2 - F.t1) * 1000;
    ms  = arrayfun(@(d) median(gap(F.choiceMade & F.delay == d), 'omitnan'), delays);
end

function ms = onScreenMs(F, onset, marker)
% Median [target onset, targets off] from the marker (ms), trials with a choice.
    k  = F.choiceMade;
    ms = 1000 * median([onset(k), F.off(k)] - marker(k), 1, 'omitnan');
end

function M = onsetMaps(spike, k, tc, F, sel, winMs, P)
% RF-style maps of the rate in winMs after target 1 (M{1}) and target 2 (M{2})
% onset, each over that target's position.
    M = {oneMap(F.t1, F.pos1), oneMap(F.t2, F.pos2)};
    function m = oneMap(marker, pos)
        rate  = unitRate(spike, k, marker, winMs);
        m     = computeMap(tc, rate, marker, sel, pos, winMs, P);
        m.fit = [];
    end
end

function rate = unitRate(spike, k, marker, winMs)
% Per-trial rate of raster row k in winMs around the marker (s from Start).
    seq  = struct('data', spike.data(k, :, :), 'timeseq', spike.timeseq, ...
        'info', struct('samplingrate', spike.info.samplingrate));
    rate = AverageFiringRateBetween(seq, marker + winMs / 1000).';
end

function rates = windowRates(spike, k, marker, wins)
% Trials x windows: rate of raster row k in each [from to] row of wins (ms).
    rates = cell2mat(arrayfun(@(w) unitRate(spike, k, marker, wins(w, :)), ...
        1:size(wins, 1), 'UniformOutput', false));
end

function M = groupMeans(rates, delay, delays, groups)
% Mean, SEM and trial count of rates (trials x windows), each as
% delays x groups x windows.
    sz = [numel(delays), size(groups, 2), size(rates, 2)];
    [M.mean, M.sem, M.n] = deal(nan(sz));
    for d = 1:sz(1)
        for g = 1:sz(2)
            r = rates(groups(:, g) & delay == delays(d), :);
            n = sum(~isnan(r), 1);
            M.n(d, g, :)    = n;
            M.mean(d, g, :) = mean(r, 1, 'omitnan');
            M.sem(d, g, :)  = std(r, 0, 1, 'omitnan') ./ sqrt(n);
        end
    end
end

function RF = unitRFs(rfData, chan, unit, P)
% RF sector per unit (cell, [] = none) by RFPlot's rule: correct saccade-task
% trials, 50-200 ms after target onset, sector with the largest mean rate.
% Adds .side: its hemifield, 0 when the sector is straight up or down.
    VIS_RF_WIN_MS = [50 200];
    RF = cell(numel(chan), 1);
    if ~hasRaster(rfData);  return;  end
    cd     = rfData.comments;
    ok     = strcmp(string(cd.Trialoutcome), 'correct');
    isMem  = strcmp(string(cd.Task), 'memory_saccades_experiment');
    marker = visualOnsetMarker(cd) - rfData.spike.timeseq.alignedrawtime(:);
    sector = sectorOfTrials(cd.Target_1_theta, cd.Target_1_rho, P.RHO_EDGES);
    for k = 1:numel(chan)
        row = find(rfData.spike.info.Channel_Number(:) == chan(k) & ...
                   rfData.spike.info.Unit_No(:) == unit(k), 1);
        if isempty(row);  continue;  end
        rate = unitRate(rfData.spike, row, marker, VIS_RF_WIN_MS);
        L = findRFSector(rate, sector, ok & ~isnan(marker), ~isMem, isMem, P, NaN);
        if isempty(L.rf);  continue;  end
        rf = L.rf;
        rf.oppRate = L.opp.rate;
        rf.side    = targetSide(rf.theta) * ~ismember(rf.theta, [90 270]);
        RF{k} = rf;
    end
end

function yMax = psthMax(minN, varargin)
% Shared y-limit over every line that will be drawn.
    R = cellfun(@(r) r(:), varargin, 'UniformOutput', false);
    R = vertcat(R{:});
    yMax = 1.08 * max([R([R.n] >= minN).mean, 0]);
    if ~(yMax > 0);  yMax = 1;  end
end

function c = delayColors(n)
% One colour per delay, ordered from grey (shortest) to red (longest).
    anchors = [0.45 0.45 0.45; 0.49 0.18 0.75; 0.12 0.47 0.90; ...
               0.05 0.65 0.55; 0.95 0.60 0.10; 0.85 0.12 0.15];
    if n == 1;  c = anchors(1, :);  return;  end
    c = interp1(linspace(0, 1, size(anchors, 1)), anchors, linspace(0, 1, n));
end

function s = statusText(rf, side, isManual, deg)
    names = {'left', 'unknown', 'right'};
    if isempty(rf)
        s = 'No RF from the saccade tasks.';
    else
        s = sprintf('RF sector %d%s, %g-%g%s ecc.\n%.1f sp/s (opposite %.1f)', ...
            rf.theta, deg, rf.rho, deg, rf.rate, rf.oppRate);
    end
    how = '';
    if isManual;  how = ' (set by hand)';  end
    s = sprintf('%s\nRF side: %s%s', s, names{side + 2}, how);
end

% =========================================================================
% PLOTTING -- render only
% =========================================================================
function ax = pairAxes(pnl, nRows)
% nRows x 2 axes: target 1 aligned (wide), saccade aligned.
    h  = 0.80 / nRows - 0.05 * (nRows > 1);
    ax = gobjects(nRows, 2);
    for r = 1:nRows
        y = 0.09 + (nRows - r) * (h + 0.10);
        ax(r, 1) = axes('Parent', pnl, 'Position', [0.06 y 0.56 h]);
        ax(r, 2) = axes('Parent', pnl, 'Position', [0.67 y 0.31 h]);
    end
end

function drawFigure1(ax, A, cols, delays, clrs, Q, titleStr)
% Figures 1 and 5: cols = the [in RF, opposite] trial groups to draw.
    if isempty(A);  drawNoSide(ax);  return;  end
    a = A.t1(:, cols);  b = A.sac(:, cols);
    yMax = psthMax(Q.minN, a, b);
    drawPair(ax, a, b, delays, clrs, Q, yMax, A.shade, {'in RF', 'opposite'});
    title(ax(1), titleStr);
    subtitle(ax(1), 'Zero delay: choice towards vs away from RF, all choices');
end

function drawFigure3(ax, A, delays, clrs, Q, name)
    if isempty(A);  drawNoSide(ax);  return;  end
    yMax = psthMax(Q.minN, A.t1(:, 3:6), A.sac(:, 3:6));
    keep = delays ~= 0;
    where = {'in RF', 'opposite to RF'};
    for r = 1:2
        g = 2 * r + (1:2);
        drawPair(ax(r, :), A.t1(keep, g), A.sac(keep, g), delays(keep), clrs(keep, :), Q, yMax, ...
            A.shade, {'correct', 'error'});
        title(ax(r, 1), sprintf('%s: target 1 %s, correct vs error', name, where{r}));
    end
end

function drawFigure4(ax, A, delays, clrs, Q, name)
% One panel per window: solid = target 1 in RF, dashed = opposite. Delays are
% evenly spaced, or 0, 12 and 25 ms would overlap.
    delete(findall(ax(1).Parent, 'Type', 'legend'));
    if isempty(A);  drawNoSide(ax);  return;  end
    M    = A.avg;
    show = M.n >= Q.minN;
    top  = 1.05 * max([M.mean(show) + M.sem(show); 0]);
    if ~(top > 0);  top = 1;  end
    x      = 1:numel(delays);
    styles = {'-', '--'};
    faces  = {clrs, repmat([1 1 1], numel(delays), 1)};     % filled / open dots
    h = gobjects(numel(ax), 2);
    for w = 1:numel(ax)
        cla(ax(w), 'reset');  hold(ax(w), 'on');
        for g = 1:2
            k = show(:, g, w)';
            h(w, g) = plot(ax(w), x(k), M.mean(k, g, w), styles{g}, 'Color', 'k', 'LineWidth', 1.5);
            for d = x(k)
                errorbar(ax(w), d, M.mean(d, g, w), M.sem(d, g, w), 'o', 'Color', clrs(d, :), ...
                    'MarkerFaceColor', faces{g}(d, :), 'MarkerSize', 7, 'LineWidth', 1.5);
            end
        end
        set(ax(w), 'XTick', x, 'XTickLabel', compose('%g', delays(:)), 'XLim', [0.5, x(end) + 0.5], ...
            'YLim', [0 top], 'TickDir', 'out', 'Box', 'off', 'FontSize', 11);
        title(ax(w), sprintf('%g-%g ms after target 1', Q.avg(w, :)));
        xlabel(ax(w), 'Time delay (ms)');
        ylabel(ax(w), 'Firing rate (sp/s)');
    end
    lgd = legend(ax(1), h(1, :), {'target 1 in RF', 'target 1 opposite'}, ...
        'Orientation', 'horizontal', 'Box', 'off', 'AutoUpdate', 'off');
    lgd.Layout.Tile = 'south';
    title(ax(1).Parent, sprintf('%s: mean rate \\pm SEM, correct + error trials', name), 'FontWeight', 'bold');
    subtitle(ax(1).Parent, 'Zero delay: choice towards vs away from RF');
end

function drawPair(ax, a, b, delays, clrs, Q, yMax, shade, names)
    drawLines(ax(1), a, delays, clrs, Q.minN, Q.t1, yMax, shade.t1, names);
    markEvent(ax(1), 'Target 1 on', yMax);
    xlabel(ax(1), 'Time from target 1 onset (ms)');
    ylabel(ax(1), 'Firing rate (sp/s)');
    drawLines(ax(2), b, delays, clrs, Q.minN, Q.sac, yMax, shade.sac, names);
    markEvent(ax(2), 'Saccade', yMax);
    xlabel(ax(2), 'Time from saccade onset (ms)');
end

function drawFigure2(ax, V, delays, clrs, Q, name, deg)
    if isempty(V);  drawNoSide(ax);  return;  end
    yMax = psthMax(Q.minN, V.t1, V.t2);
    % Rows: PSTHs, window, onset of the other target per delay, its name, shade.
    rows = {V.t1, Q.vis,  V.t2OnMs,  2, V.shade.t1; ...
            V.t2, Q.vis2, -V.t2OnMs, 1, V.shade.t2};
    for al = 1:2
        [R, win, otherMs, other, shade] = rows{al, :};
        for p = 1:2
            a = ax(p, al);
            drawLines(a, R(:, p), delays, clrs, Q.minN, win, yMax, shade, {}, 'southoutside');
            for d = find(delays(:)' ~= 0)       % at zero delay both are the black line
                plot(a, otherMs(d) * [1 1], [0 yMax], '--', 'Color', clrs(d, :), 'LineWidth', 1);
            end
            plot(a, [0 0], [0 yMax], 'k--', 'LineWidth', 1.4);
            xlabel(a, sprintf('Time from target %d onset (ms)', al));
            title(a, sprintf('%s: target %d in RF, aligned on target %d', name, p, al));
            subtitle(a, sprintf('Dashed: target %d on (black), target %d on (delay color)', al, other));
        end
        ylabel(ax(1, al), 'Firing rate (sp/s)');
    end

    top = max([V.map{1}.peakFR, V.map{2}.peakFR]);
    if ~(top > 0);  top = 1;  end
    for m = 1:2
        plotHeatmap(ax(3, m), V.map{m}, sprintf('%g-%g ms after target %d, delay \\geq %g ms', ...
            Q.map, m, Q.minDelay), deg);
        clim(ax(3, m), [0 top]);
    end
end

function drawLines(ax, R, delays, clrs, minN, win, yMax, shade, names, legendAt)
% R: delays x (1 or 2) PSTHs, column 1 solid, column 2 dashed. Lines with fewer
% than minN trials are left out; the legend still gives their count. shade:
% [from to] in ms, grey band behind the lines.
    if nargin < 10;  legendAt = 'best';  end
    delete(get(ax, 'Legend'));
    cla(ax, 'reset');  hold(ax, 'on');
    styles = {'-', '--'};
    band = [max(shade(1), win(1)), min(shade(2), win(2))];
    shaded = all(isfinite(shade)) && band(2) > band(1);     % known and inside the window
    if shaded
        hBand = patch(ax, band([1 2 2 1]), [0 0 yMax yMax], [0.5 0.5 0.5], ...
            'FaceAlpha', 0.12, 'EdgeColor', 'none');     % same look as RFPlot
    end
    h = gobjects(1, numel(delays));
    lg = cell(1, numel(delays));
    for d = 1:numel(delays)
        for g = size(R, 2):-1:1
            if R(d, g).n < minN;  continue;  end
            plot(ax, R(d, g).t, R(d, g).mean, styles{g}, 'Color', clrs(d, :), 'LineWidth', 1.8);
        end
        h(d)  = plot(ax, NaN, NaN, '-', 'Color', clrs(d, :), 'LineWidth', 1.8);
        lg{d} = sprintf('%g ms, n = %s', delays(d), strjoin(compose('%d', [R(d, :).n]), ' / '));
    end
    for g = 1:numel(names)
        h(end + 1)  = plot(ax, NaN, NaN, styles{g}, 'Color', 'k', 'LineWidth', 1.2); %#ok<AGROW>
        lg{end + 1} = names{g}; %#ok<AGROW>
    end
    if shaded
        h(end + 1)  = hBand;
        lg{end + 1} = 'targets on screen';
    end
    xlim(ax, win);  ylim(ax, [0 yMax]);
    set(ax, 'TickDir', 'out', 'Box', 'off', 'FontSize', 11, 'Layer', 'top');
    lgd = legend(ax, h, lg, 'Location', legendAt, 'Box', 'off', 'FontSize', 9, 'AutoUpdate', 'off');
    if strcmp(legendAt, 'southoutside');  lgd.NumColumns = 3;  end
    if ~isempty(names);  title(lgd, ['delay, n = ' strjoin(names, ' / ')], 'FontWeight', 'normal');  end
end

function markEvent(ax, name, yMax)
    plot(ax, [0 0], [0 yMax], '-', 'Color', [0.6 0.6 0.6], 'LineWidth', 1);
    text(ax, 0, yMax, [' ' name], 'Color', [0.5 0.5 0.5], 'VerticalAlignment', 'top');
end

function drawNoSide(ax)
    for a = ax(:)'
        cla(a, 'reset');  axis(a, 'off');
    end
    text(ax(1), 0.5, 0.5, 'RF side unknown: choose Left or Right', 'Units', 'normalized', ...
        'HorizontalAlignment', 'center', 'FontSize', 13);
end
