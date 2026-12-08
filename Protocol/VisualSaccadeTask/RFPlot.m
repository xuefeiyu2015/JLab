function rfsummary = RFPlot(data, cfg, plotFlag, savePath, reCompute)
% Receptive-field analysis for the interleaved visual + memory saccade tasks:
% an interactive per-unit browser built from the OFFLINE spike raster.
%
% The two saccade tasks are run intermixed in one block and share the visual
% response, so the router hands their trials to ONE call. Five figures, all
% driven by the control column of the first one:
%   1. Visual RF map     - aligned on target onset, ALL trials (visual + memory
%                          saccade), firing in the visual RF window
%                          (default 50..200 ms): heatmap + 24 spatial PSTHs.
%   2. Saccade RF map, visual saccade trials  - aligned on saccade onset,
%   3. Saccade RF map, memory saccade trials  - firing in the saccade RF window
%                          (default -50..+50 ms): heatmap + spatial PSTHs.
%   4. RF location       - visual vs memory saccade PSTH + raster at the RF,
%                          aligned on visual onset and on saccade onset.
%   5. Opposite location - the same, 180 deg from the RF at the same
%                          eccentricity.
% The RF is a SECTOR -- one of the 8 x nRings (45 deg wedge x eccentricity band)
% sectors of the spatial-PSTH panels: the one with the largest mean visual-window
% firing rate (all trials, target-aligned) among the sectors that hold BOTH visual
% and memory saccade trials, so the comparison always has both. Pooling a sector
% instead of one exact target position keeps a one-trial position from winning.
% The opposite is the mirror sector: the wedge 180 deg away, same band.
%
% Ported from the online reference OnlinePlotBlackRock/jivesLink/
% plotJivesReceptiveField.m (RF grid, spatial PSTHs, 2-D Gaussian fit), driven by
% the exported online_spike product (data.spike) and the trials table
% (data.comments). The navigator, note field, per-unit caching and cross-task
% summary CSV mirror spikeCheck.m.
%
%   data     - struct from BlackRockFileAnalyzer, scoped by SetupDataForTask to the
%              saccade task(s): .spike (online_spike raster) and .comments (trials
%              table, cd), with the raster trial dimension 1:1 co-ordered with the
%              comments rows. Either task alone also works (the other one's
%              saccade map is then empty). Any other task is rejected.
%   cfg      - not implemented yet.
%   plotFlag - (optional, default true) draw the GUI. false runs headless: every
%              unit's maps/RF are computed and, with a savePath, cached and merged
%              into the master analysis summary; rfsummary is returned.
%   savePath - (optional) session save folder. '' turns persistence/export off.
%   reCompute- (optional, default true) false seeds per-unit results from
%              <savePath>/AnalysisCache/RFSummary_<task>.mat instead.
%
% Returns rfsummary, a per-unit table (Channel, Unit, visual RF fit, RF / opposite
% location, peak rates per map, trial counts, windows, Note).
%
% Computation is separated from visualization: computeMap / computePSTH /
% findRFSector / computeComparison are pure; per GUI action only what the
% changed input affects is recomputed (results are cached keyed by unit + window);
% draw* / plotHeatmap only render.
%
% Xuefei Yu Jul 2026; visual + memory saccades combined Dec 2026

    if nargin < 3 || isempty(plotFlag);   plotFlag  = true;  end
    if nargin < 4;                        savePath  = '';    end
    if nargin < 5 || isempty(reCompute);  reCompute = true;  end

    rfsummary = table();

    % ── Constants ─────────────────────────────────────────────────────────
    VIS_TASK = 'visual_saccades_experiment';
    MEM_TASK = 'memory_saccades_experiment';
    VIS_RF_WIN_MS   = [50, 200];      % visual RF window, from target onset
    SAC_RF_WIN_MS   = [-50, 50];      % saccade RF window, from saccade onset
    VIS_PSTH_WIN_MS = [-200, 600];    % PSTH span aligned on target onset
    SAC_PSTH_WIN_MS = [-400, 200];    % PSTH span aligned on saccade onset
    VS_CLR       = [0.20 0.50 0.90];  % visual saccade
    MS_CLR       = [0.85 0.33 0.10];  % memory saccade
    PSTH_CLR     = [0.20 0.50 0.90];  % spatial PSTHs in the maps
    RASTER_CLR   = [0.75 0.80 0.92];
    WAVE_FS      = 30000;             % Blackrock NEV waveform sample rate (Hz)

    P = struct();                     % map/PSTH constants for the pure helpers
    P.BIN_MS        = 10;
    P.PSTH_SIGMA    = 20;
    P.SMOOTH_SIGMA  = 2.5;
    P.GRID_EDGES    = -20:1:20;
    P.GRID_CTRS     = (P.GRID_EDGES(1:end-1) + P.GRID_EDGES(2:end)) / 2;
    P.RHO_EDGES     = [0, 8, 14, 25];  % deg; band upper edge inclusive per band
    P.nRings        = numel(P.RHO_EDGES) - 1;
    P.N_SECTORS     = 8 * P.nRings;    % 8 compass octants x nRings rho bands
    P.RF_EXTRAP_MIN = 10;
    % Nominal octant thetas (secNum order E,NE,N,NW,W,SW,S,SE) + rho-band strings:
    % fallback titles for empty sectors only.
    P.OCT_THETAS    = [0, 45, 90, 135, 180, 225, 270, 315];
    P.RHO_BAND_STR  = arrayfun(@(i) sprintf('%g-%g', P.RHO_EDGES(i), P.RHO_EDGES(i+1)), ...
        1:P.nRings, 'UniformOutput', false);
    P.deg  = char(176);
    P.kern = buildKernel(P.PSTH_SIGMA, P.BIN_MS);
    deg = P.deg;

    % ── Guard: need a spike raster ────────────────────────────────────────
    if ~isfield(data, 'spike') || isempty(data.spike) || ~isfield(data.spike, 'data') ...
            || isempty(data.spike.data)
        disp('RFPlot: no spike raster to analyze.');
        return
    end

    cd_ori = data.comments;
    % Label for the summary/caches, read from the data (see resolveActiveTask).
    ACTIVE_TASK = resolveActiveTask(cd_ori, {VIS_TASK, MEM_TASK});

    useTrial = strcmp(string(cd_ori.Trialoutcome), 'correct');   % RF/PSTH: correct only
    cd = cd_ori(useTrial, :);
    spike = data.spike;
    spike.data = spike.data(:, useTrial, :);
    spike.timeseq.alignedrawtime = spike.timeseq.alignedrawtime(useTrial);

    chan  = spike.info.Channel_Number(:);
    unit  = spike.info.Unit_No(:);
    nRow  = numel(chan);
    channels = unique(chan, 'stable');
    start = spike.timeseq.alignedrawtime(:);                % trials x 1, abs Start (s)

    % Per-trial facts shared by every unit (cd row j <-> raster trial j).
    isMem  = strcmp(string(cd.Task), MEM_TASK);
    isVisT = strcmp(string(cd.Task), VIS_TASK);
    pos = struct('x', cd.Target_1_position_x, 'y', cd.Target_1_position_y, ...
        'theta', cd.Target_1_theta, 'rho', cd.Target_1_rho, ...
        'presented', ~isnan(cd.Target_1_presented));
    mkRel = struct('vis', visualOnsetMarker(cd) - start, ...  % s from trial Start
                   'sac', saccadeOnsetMarker(cd) - start);
    trialSector = sectorOfTrials(pos.theta, pos.rho, P.RHO_EDGES);   % NaN = no target

    % ── Per-unit store + note / cache seeding ─────────────────────────────
    S = repmat(struct('Channel', NaN, 'Unit', NaN, 'Note', '', ...
        'rf_x0', NaN, 'rf_y0', NaN, 'rf_sx', NaN, 'rf_sy', NaN, ...
        'rf_A', NaN, 'rf_B', NaN, 'rf_peakFR', NaN, 'nTrials', NaN, ...
        'rfWinMs', [NaN NaN], 'psthWinMs', [NaN NaN], 'sacWinMs', [NaN NaN], ...
        'loc_theta', NaN, 'loc_rho0', NaN, 'loc_rho1', NaN, 'loc_rate', NaN, ...
        'opp_theta', NaN, 'opp_rate', NaN, ...
        'vsac_peakFR', NaN, 'msac_peakFR', NaN, 'nVS', NaN, 'nMS', NaN), nRow, 1);

    if isempty(savePath)
        noteFile  = '';
        cacheFile = '';
    else
        noteFile  = fullfile(savePath, 'AnalysisCache', 'unit_rf_notes.csv');
        cacheFile = fullfile(savePath, 'AnalysisCache', ...
            sprintf('RFSummary_%s.mat', ACTIVE_TASK));
    end
    notes = loadNotes(noteFile, chan, unit);
    for k = 1:nRow
        S(k).Channel = chan(k);
        S(k).Unit    = unit(k);
        S(k).Note    = notes{k};
    end

    % Computed-result caches, keyed by unit + the exact inputs (data is fixed for
    % the figure's lifetime, so nothing ever needs invalidating).
    tcCache   = containers.Map('KeyType', 'double', 'ValueType', 'any');
    rateCache = containers.Map('KeyType', 'char', 'ValueType', 'any');
    mapCache  = containers.Map('KeyType', 'char', 'ValueType', 'any');
    fitCache  = containers.Map('KeyType', 'char', 'ValueType', 'any');

    metricsFilled = false(nRow, 1);
    if ~reCompute && ~isempty(cacheFile) && exist(cacheFile, 'file')
        metricsFilled = seedFromCache(cacheFile);
    end

    % ── Headless path ─────────────────────────────────────────────────────
    if ~plotFlag
        if ~isempty(savePath)
            fillAllMetrics(VIS_RF_WIN_MS, SAC_RF_WIN_MS, VIS_PSTH_WIN_MS, SAC_PSTH_WIN_MS);
            saveRFCache();
            master = exportRF(VIS_RF_WIN_MS, SAC_RF_WIN_MS, VIS_PSTH_WIN_MS, SAC_PSTH_WIN_MS);
            if ~isempty(master);  fprintf('Exported %s\n', master);  end
        end
        rfsummary = buildUnitTable(ACTIVE_TASK, savePath);
        return
    end

    % =====================================================================
    % GUI
    % =====================================================================
    curRow = 1;
    fitOn  = false;
    % Last params applied by redraw, for the persistence after the GUI is built.
    lastP = struct('visWin', VIS_RF_WIN_MS, 'sacWin', SAC_RF_WIN_MS, ...
        'visPsth', VIS_PSTH_WIN_MS, 'sacPsth', SAC_PSTH_WIN_MS);

    fig = figure('Name', 'RF map: visual response (visual + memory saccade trials)', ...
        'Color', 'w', 'Position', [50 40 1700 1150]);

    % --- left control column (drives all five figures) --------------------
    lbl = @(y, s) uicontrol(fig, 'Style', 'text', 'Units', 'normalized', ...
        'Position', [0.01 y 0.14 0.025], 'String', s, 'BackgroundColor', 'w', ...
        'HorizontalAlignment', 'left');
    edt = @(x, y, v) uicontrol(fig, 'Style', 'edit', 'Units', 'normalized', ...
        'Position', [x y 0.065 0.033], 'String', num2str(v), 'Callback', @onParamChange);

    uicontrol(fig, 'Style', 'text', 'Units', 'normalized', 'Position', [0.01 0.945 0.14 0.028], ...
        'String', 'Channel', 'BackgroundColor', 'w', 'FontWeight', 'bold', 'HorizontalAlignment', 'left');
    chanList = uicontrol(fig, 'Style', 'popupmenu', 'Units', 'normalized', 'Position', [0.01 0.910 0.14 0.035], ...
        'String', cellstr(num2str(channels)), 'Callback', @onChannel);
    uicontrol(fig, 'Style', 'text', 'Units', 'normalized', 'Position', [0.01 0.875 0.14 0.028], ...
        'String', 'Unit', 'BackgroundColor', 'w', 'FontWeight', 'bold', 'HorizontalAlignment', 'left');
    unitList = uicontrol(fig, 'Style', 'popupmenu', 'Units', 'normalized', 'Position', [0.01 0.840 0.14 0.035], ...
        'String', {' '}, 'Callback', @onUnit);
    uicontrol(fig, 'Style', 'pushbutton', 'Units', 'normalized', 'Position', [0.01 0.795 0.065 0.040], ...
        'String', '< Prev', 'Callback', @(~,~) step(-1));
    uicontrol(fig, 'Style', 'pushbutton', 'Units', 'normalized', 'Position', [0.085 0.795 0.065 0.040], ...
        'String', 'Next >', 'Callback', @(~,~) step(1));

    lbl(0.755, 'Visual RF window (ms, from target on)');
    visT0 = edt(0.01,  0.722, VIS_RF_WIN_MS(1));   visT1 = edt(0.085, 0.722, VIS_RF_WIN_MS(2));
    lbl(0.690, 'Saccade RF window (ms, from saccade)');
    sacT0 = edt(0.01,  0.657, SAC_RF_WIN_MS(1));   sacT1 = edt(0.085, 0.657, SAC_RF_WIN_MS(2));
    lbl(0.625, 'PSTH window, target-aligned (ms)');
    vpT0  = edt(0.01,  0.592, VIS_PSTH_WIN_MS(1)); vpT1  = edt(0.085, 0.592, VIS_PSTH_WIN_MS(2));
    lbl(0.560, 'PSTH window, saccade-aligned (ms)');
    spT0  = edt(0.01,  0.527, SAC_PSTH_WIN_MS(1)); spT1  = edt(0.085, 0.527, SAC_PSTH_WIN_MS(2));

    psthChk = uicontrol(fig, 'Style', 'checkbox', 'Units', 'normalized', 'Position', [0.01 0.487 0.14 0.030], ...
        'String', 'Show PSTH (maps)', 'Value', 1, 'BackgroundColor', 'w', 'Callback', @onToggle);
    rasChk = uicontrol(fig, 'Style', 'checkbox', 'Units', 'normalized', 'Position', [0.01 0.457 0.14 0.030], ...
        'String', 'Show raster (maps)', 'Value', 0, 'BackgroundColor', 'w', 'Callback', @onToggle);

    uicontrol(fig, 'Style', 'pushbutton', 'Units', 'normalized', 'Position', [0.01 0.410 0.14 0.040], ...
        'String', 'Fit RF (2D Gaussian)', 'BackgroundColor', [0.30 0.70 0.40], ...
        'ForegroundColor', 'w', 'Callback', @(~,~) onFitRF());
    uicontrol(fig, 'Style', 'pushbutton', 'Units', 'normalized', 'Position', [0.01 0.365 0.14 0.040], ...
        'String', 'Show waveform', 'Callback', @(~,~) onShowWaveform());
    uicontrol(fig, 'Style', 'pushbutton', 'Units', 'normalized', 'Position', [0.01 0.320 0.14 0.040], ...
        'String', 'Export RF summary', 'Callback', @(~,~) onExport());

    lbl(0.285, 'Note');
    noteEdit = uicontrol(fig, 'Style', 'edit', 'Units', 'normalized', 'Position', [0.01 0.205 0.14 0.078], ...
        'String', '', 'Max', 2, 'Min', 0, 'HorizontalAlignment', 'left', 'Callback', @(~,~) onNote());

    statusTxt = uicontrol(fig, 'Style', 'text', 'Units', 'normalized', 'Position', [0.01 0.030 0.14 0.165], ...
        'String', '', 'BackgroundColor', 'w', 'HorizontalAlignment', 'left', 'FontSize', 9);

    % --- figure 1 plot panel: visual RF map ------------------------------
    pnlV = uipanel(fig, 'Units', 'normalized', 'Position', [0.17 0.02 0.82 0.96], ...
        'BackgroundColor', 'w', 'BorderType', 'none');
    hV = createMapAxes(pnlV, P.nRings);

    % --- figures 2-3: saccade RF maps -------------------------------------
    figVS = figure('Name', 'Saccade RF map: visual saccade trials', 'Color', 'w', ...
        'Position', [90 60 1400 1000]);
    hVS = createMapAxes(uipanel(figVS, 'Units', 'normalized', 'Position', [0.01 0.01 0.98 0.98], ...
        'BackgroundColor', 'w', 'BorderType', 'none'), P.nRings);
    figMS = figure('Name', 'Saccade RF map: memory saccade trials', 'Color', 'w', ...
        'Position', [130 80 1400 1000]);
    hMS = createMapAxes(uipanel(figMS, 'Units', 'normalized', 'Position', [0.01 0.01 0.98 0.98], ...
        'BackgroundColor', 'w', 'BorderType', 'none'), P.nRings);

    % --- figures 4-5: visual vs memory saccade at RF / opposite ------------
    figRF  = figure('Name', 'RF location: visual vs memory saccade', 'Color', 'w', ...
        'Position', [170 100 1300 560]);
    axRF   = createCompareAxes(figRF);
    figOpp = figure('Name', 'Opposite of RF: visual vs memory saccade', 'Color', 'w', ...
        'Position', [210 120 1300 560]);
    axOpp  = createCompareAxes(figOpp);

    % Closing the control figure closes the whole browser.
    fig.CloseRequestFcn = @(~, ~) delete([fig, figVS(isgraphics(figVS)), ...
        figMS(isgraphics(figMS)), figRF(isgraphics(figRF)), figOpp(isgraphics(figOpp))]);
    figure(fig);

    selectRow(1);

    disp('RF browser open: use the control column in the visual RF map figure.')
   % uiwait(fig);

    % Persist so a later reCompute=false run loads it, with the params of the
    % last redraw.
    if ~isempty(savePath)
        fillAllMetrics(lastP.visWin, lastP.sacWin, lastP.visPsth, lastP.sacPsth);
        saveRFCache();
    end
    rfsummary = buildUnitTable(ACTIVE_TASK, savePath);

    % ---------------- GUI callbacks --------------------------------------
    function onChannel(~, ~)
        ch = channels(chanList.Value);
        us = unit(chan == ch);
        unitList.String = cellstr(num2str(us));
        unitList.Value  = 1;
        selectRow(find(chan == ch & unit == us(1), 1));
    end

    function onUnit(~, ~)
        ch = channels(chanList.Value);
        us = unit(chan == ch);
        selectRow(find(chan == ch & unit == us(unitList.Value), 1));
    end

    function step(d)
        selectRow(mod(curRow - 1 + d, nRow) + 1);
    end

    function selectRow(r)
        curRow = r;
        fitOn  = false;                          % new unit invalidates the fit overlay
        chanList.Value  = find(channels == chan(r), 1);
        us              = unit(chan == chan(r));
        unitList.String = cellstr(num2str(us));
        unitList.Value  = find(us == unit(r), 1);
        noteEdit.String = S(r).Note;
        redraw();
    end

    function onParamChange(~, ~)
        fitOn = false;                           % a window change invalidates the fit
        redraw();
    end

    function onToggle(~, ~)
        % At least one of PSTH / raster must stay on (raster off => PSTH on).
        if ~psthChk.Value && ~rasChk.Value
            psthChk.Value = 1;
        end
        redraw();
    end

    function onFitRF()
        fitOn = true;
        redraw();
    end

    function onNote()
        r  = curRow;
        nt = noteEdit.String;
        if iscell(nt);            nt = strjoin(nt, ' ');
        elseif size(nt, 1) > 1;   nt = strjoin(cellstr(nt), ' ');  end
        S(r).Note = strtrim(regexprep(nt, '\s+', ' '));
        saveNotes(noteFile, chan, unit, S);
    end

    function onShowWaveform()
        r = curRow;
        if ~isfield(spike.info, 'MeanWaveform') || isempty(spike.info.MeanWaveform) ...
                || r > size(spike.info.MeanWaveform, 1)
            statusTxt.String = 'No MeanWaveform in spike.info.';
            return
        end
        w   = spike.info.MeanWaveform(r, :);
        tms = (0:numel(w)-1) / WAVE_FS * 1000;
        wfig = figure('Name', sprintf('Average waveform  Ch %d Unit %d', chan(r), unit(r)), ...
            'Color', 'w', 'Position', [200 200 480 360]);
        wax = axes('Parent', wfig);
        plot(wax, tms, w, 'k', 'LineWidth', 1.5);
        xlabel(wax, 'Time (ms)');  ylabel(wax, '\muV');
        title(wax, sprintf('Mean waveform  Ch %d Unit %d', chan(r), unit(r)));
        grid(wax, 'on');  box(wax, 'off');
    end

    function onExport()
        if isempty(savePath)
            statusTxt.String = 'No savePath: cannot export.';
            return
        end
        set(fig, 'Pointer', 'watch');  drawnow;
        q = curParams();
        master = exportRF(q.visWin, q.sacWin, q.visPsth, q.sacPsth);
        saveNotes(noteFile, chan, unit, S);
        set(fig, 'Pointer', 'arrow');
        if isempty(master)
            statusTxt.String = 'RF summary export produced nothing.';
        else
            statusTxt.String = {'RF summary exported:'; master};
            fprintf('Exported %s\n', master);
        end
    end

    function q = curParams()
        % Read the four window fields; an unparsable field falls back to its default.
        rd = @(h0, h1, def) pickWin(str2double(h0.String), str2double(h1.String), def);
        q = struct('visWin',  rd(visT0, visT1, VIS_RF_WIN_MS), ...
                   'sacWin',  rd(sacT0, sacT1, SAC_RF_WIN_MS), ...
                   'visPsth', rd(vpT0,  vpT1,  VIS_PSTH_WIN_MS), ...
                   'sacPsth', rd(spT0,  spT1,  SAC_PSTH_WIN_MS));
    end

    function redraw()
        q = curParams();
        lastP = q;
        r = curRow;
        U = unitResult(r, q, fitOn);

        opts = struct('showPSTH', logical(psthChk.Value), 'showRas', logical(rasChk.Value), ...
            'clr', PSTH_CLR, 'rasClr', RASTER_CLR, 'deg', deg);
        ttl = @(s) sprintf('%s   Ch %d  Unit %d', s, chan(r), unit(r));
        drawMap(hV,  U.vis,  ttl('Visual RF (VS+MS, target-aligned)'), opts, U.loc);
        drawMap(hVS, U.vsac, ttl('Saccade RF, visual saccade'), opts, []);
        drawMap(hMS, U.msac, ttl('Saccade RF, memory saccade'), opts, []);

        C = getCompare(r, q);
        yMax = compareYMax(C);
        drawCompareFigure(axRF,  C.rf,  'RF',          yMax, VS_CLR, MS_CLR, deg, chan(r), unit(r));
        drawCompareFigure(axOpp, C.opp, 'Opposite RF', yMax, VS_CLR, MS_CLR, deg, chan(r), unit(r));

        storeMetrics(r, U, q);
        statusTxt.String = sprintf(['Ch %d  Unit %d   (%d / %d units)\n' ...
            'n = %d correct trials (VS %d, MS %d)\npeak: visual %.1f Hz\n' ...
            'saccade VS %.1f / MS %.1f Hz\n%s'], ...
            chan(r), unit(r), r, nRow, U.vis.nTrials, sum(isVisT), sum(isMem), ...
            U.vis.peakFR, U.vsac.peakFR, U.msac.peakFR, locString(U.loc, deg));
    end

    % ---------------- cached compute layer (no graphics) ------------------
    function tc = getTc(r)
        if ~isKey(tcCache, r)
            tcCache(r) = gatherUnitSpikeTimes(spike, [], r);   % 1 x nTr, s from Start
        end
        tc = tcCache(r);
    end

    function rate = getRate(r, align, winMs)
        % Per-trial firing rate in winMs around the align marker, normalized by
        % the observed window duration (AverageFiringRateBetween).
        key = sprintf('%d|%s|%g,%g', r, align, winMs);
        if ~isKey(rateCache, key)
            unitSeq = struct('data', spike.data(r, :, :), 'timeseq', spike.timeseq, ...
                'info', struct('samplingrate', spike.info.samplingrate));
            m  = mkRel.(align);
            rr = AverageFiringRateBetween(unitSeq, [m + winMs(1)/1000, m + winMs(2)/1000]);
            rateCache(key) = rr(1, :).';
        end
        rate = rateCache(key);
    end

    function M = getMap(r, kind, rateWin, psthWin)
        % kind: 'vis' (all trials, target-aligned), 'vsac' / 'msac' (visual /
        % memory saccade trials, saccade-aligned).
        key = sprintf('%d|%s|%g,%g|%g,%g', r, kind, rateWin, psthWin);
        if ~isKey(mapCache, key)
            switch kind
                case 'vis';   align = 'vis';  sel = isVisT | isMem;
                case 'vsac';  align = 'sac';  sel = isVisT;
                case 'msac';  align = 'sac';  sel = isMem;
            end
            mapCache(key) = computeMap(getTc(r), getRate(r, align, rateWin), ...
                mkRel.(align), sel, pos, psthWin, P);
        end
        M = mapCache(key);
    end

    function f = getFit(r, kind, rateWin, psthWin)
        key = sprintf('%d|%s|%g,%g|%g,%g', r, kind, rateWin, psthWin);
        if ~isKey(fitCache, key)
            fitCache(key) = fitGaussian2D(getMap(r, kind, rateWin, psthWin).gridSm, P.GRID_CTRS);
        end
        f = fitCache(key);
    end

    function U = unitResult(r, q, doFit)
        % Everything the maps and the metrics need for unit r under params q.
        U.vis  = getMap(r, 'vis',  q.visWin, q.visPsth);
        U.vsac = getMap(r, 'vsac', q.sacWin, q.sacPsth);
        U.msac = getMap(r, 'msac', q.sacWin, q.sacPsth);
        U.vis.fit = [];  U.vsac.fit = [];  U.msac.fit = [];
        if doFit
            U.vis.fit  = getFit(r, 'vis',  q.visWin, q.visPsth);
            U.vsac.fit = getFit(r, 'vsac', q.sacWin, q.sacPsth);
            U.msac.fit = getFit(r, 'msac', q.sacWin, q.sacPsth);
        end
        U.loc = getLoc(r, q);
    end

    function L = getLoc(r, q)
        % RF + opposite sector from the visual-window rate (cheap: reuses the
        % cached per-trial rate).
        L = findRFSector(getRate(r, 'vis', q.visWin), trialSector, ...
            ~isnan(mkRel.vis), isVisT, isMem, P);
    end

    function C = getCompare(r, q)
        % Visual vs memory saccade PSTH + raster in the RF and opposite sector.
        % Cheap (two sectors' trials only), so it is not cached separately.
        L = getLoc(r, q);
        C.rf  = computeComparison(getTc(r), L.rf,  trialSector, isVisT, isMem, mkRel, q, P);
        C.opp = computeComparison(getTc(r), L.opp, trialSector, isVisT, isMem, mkRel, q, P);
    end

    % ---------------- metrics / persistence -------------------------------
    function storeMetrics(r, U, q)
        S(r).nTrials     = U.vis.nTrials;
        S(r).rf_peakFR   = U.vis.peakFR;
        S(r).vsac_peakFR = U.vsac.peakFR;
        S(r).msac_peakFR = U.msac.peakFR;
        S(r).nVS         = sum(isVisT);
        S(r).nMS         = sum(isMem);
        S(r).rfWinMs     = q.visWin;
        S(r).sacWinMs    = q.sacWin;
        S(r).psthWinMs   = q.visPsth;
        if ~isempty(U.loc.rf)
            S(r).loc_theta = U.loc.rf.theta;  S(r).loc_rate = U.loc.rf.rate;
            S(r).loc_rho0  = U.loc.rf.rho(1); S(r).loc_rho1 = U.loc.rf.rho(2);
            S(r).opp_theta = U.loc.opp.theta; S(r).opp_rate = U.loc.opp.rate;
        end
        if ~isempty(U.vis.fit)
            f = U.vis.fit;
            S(r).rf_x0 = f.x0;  S(r).rf_y0 = f.y0;
            S(r).rf_sx = f.sx;  S(r).rf_sy = f.sy;
            S(r).rf_A  = f.A;   S(r).rf_B  = f.B;
        end
        metricsFilled(r) = true;
    end

    function fillAllMetrics(visWin, sacWin, visPsth, sacPsth)
        % Every unit gets fitted RF params under one set of windows so the
        % exported summary is coherent; cache-seeded units (already fitted) skip.
        q = struct('visWin', visWin, 'sacWin', sacWin, 'visPsth', visPsth, 'sacPsth', sacPsth);
        for ii = 1:nRow
            if ~metricsFilled(ii) || isnan(S(ii).rf_x0)
                storeMetrics(ii, unitResult(ii, q, true), q);
            end
        end
    end

    function master = exportRF(visWin, sacWin, visPsth, sacPsth)
        master = '';
        if isempty(savePath);  return;  end
        fillAllMetrics(visWin, sacWin, visPsth, sacPsth);
        saveRFCache();
        master = ExportTaskAnalysisSummary(buildUnitTable(ACTIVE_TASK, savePath), savePath);
    end

    function Tb = buildUnitTable(task, sp)
        if isempty(sp)
            monkey = 'unknown';  dateStr = '';
        else
            [monkey, dateStr] = parseSessionPath(sp);
            if isempty(monkey);  monkey = 'unknown';  end
        end
        n   = nRow;
        rw  = reshape([S.rfWinMs],   2, [])';     % n x 2
        pw3 = reshape([S.psthWinMs], 2, [])';
        sw  = reshape([S.sacWinMs],  2, [])';
        r3  = @(f) round([S.(f)]', 3);
        Tb = table( ...
            repmat(string(monkey), n, 1), repmat(string(dateStr), n, 1), ...
            repmat(string(task), n, 1), chan(:), unit(:), ...
            r3('rf_x0'), r3('rf_y0'), r3('rf_sx'), r3('rf_sy'), r3('rf_A'), r3('rf_B'), ...
            r3('rf_peakFR'), [S.nTrials]', rw(:, 1), rw(:, 2), pw3(:, 1), pw3(:, 2), ...
            r3('loc_theta'), r3('loc_rho0'), r3('loc_rho1'), r3('loc_rate'), ...
            r3('opp_theta'), r3('opp_rate'), ...
            r3('vsac_peakFR'), r3('msac_peakFR'), sw(:, 1), sw(:, 2), [S.nVS]', [S.nMS]', ...
            string({S.Note}'), ...
            'VariableNames', {'Monkey', 'Date', 'Task', 'Channel', 'Unit', ...
                'RF_x0_deg', 'RF_y0_deg', 'RF_sx_deg', 'RF_sy_deg', 'RF_A', 'RF_B', ...
                'RF_PeakFR_Hz', 'RF_nTrials', 'RF_WinStart_ms', 'RF_WinEnd_ms', ...
                'RF_PSTHStart_ms', 'RF_PSTHEnd_ms', ...
                'RF_Sector_theta_deg', 'RF_Sector_rhoMin_deg', 'RF_Sector_rhoMax_deg', ...
                'RF_Sector_FR_Hz', 'Opp_Sector_theta_deg', 'Opp_Sector_FR_Hz', ...
                'SacRF_VS_PeakFR_Hz', 'SacRF_MS_PeakFR_Hz', 'SacRF_WinStart_ms', ...
                'SacRF_WinEnd_ms', 'RF_nVS', 'RF_nMS', 'Note'});
    end

    function saveRFCache()
        if isempty(cacheFile);  return;  end
        cacheDir = fileparts(cacheFile);
        if ~exist(cacheDir, 'dir');  mkdir(cacheDir);  end
        payload = struct('S', S);
        save(cacheFile, 'payload');
    end

    function filled = seedFromCache(cf)
        filled = false(nRow, 1);
        L = load(cf);
        if ~isfield(L, 'payload') || ~isfield(L.payload, 'S') || isempty(L.payload.S)
            return
        end
        Sc = L.payload.S;
        cChan = [Sc.Channel]';  cUnit = [Sc.Unit]';
        fns = setdiff(fieldnames(S), {'Channel', 'Unit', 'Note'});
        for r = 1:nRow
            j = find(cChan == chan(r) & cUnit == unit(r), 1);
            if isempty(j);  continue;  end
            for f = fns(isfield(Sc, fns))'
                S(r).(f{1}) = Sc(j).(f{1});
            end
            filled(r) = true;
        end
    end

end


% =========================================================================
% DATA HELPERS — pure
% =========================================================================
function task = resolveActiveTask(cd, allowed)
% Summary/cache label for the analyzed trials, read from the trials table.
% The interleaved visual + memory saccade block is analyzed as one unit, so both
% tasks together get the combined label 'visual_memory_saccades_experiment'; one
% alone keeps its own name. The label is part of ExportTaskAnalysisSummary's
% (Monkey, Date, Task, Channel, Unit) upsert key, so it must be derived from the
% data, never guessed. Any task outside `allowed` is an error.
    if ~ismember('Task', cd.Properties.VariableNames)
        error('RFPlot:NoTaskColumn', ...
            'data.comments has no Task column, so the analyzed task cannot be identified.');
    end
    tasks = unique(cellstr(string(cd.Task)));
    if isempty(tasks)
        error('RFPlot:NoTrials', 'data.comments is empty; nothing to analyze.');
    end
    bad = setdiff(tasks, allowed);
    if ~isempty(bad)
        error('RFPlot:OtherTask', 'RFPlot analyzes %s only; got %s.', ...
            strjoin(allowed, ' / '), strjoin(bad', ', '));
    end
    if numel(tasks) > 1
        task = 'visual_memory_saccades_experiment';
    else
        task = tasks{1};
    end
end


function mk = visualOnsetMarker(cd)
% Absolute target-1 onset (s): photodiode-corrected when available.
    if ismember('Target1OnsetPD', cd.Properties.VariableNames)
        mk = cd.Target1OnsetPD;
        disp('RFPlot: visual onset from the photodiode timestamp.');
    else
        mk = cd.Target_1_presented;
        disp('RFPlot: no photodiode timing; visual onset from the comment timestamp.');
    end
end


function mk = saccadeOnsetMarker(cd)
% Absolute saccade onset (s): detected RT after the go cue (fixation off) when
% available, else the choice time.
    if ismember('RTtime', cd.Properties.VariableNames)
        mk = cd.RTtime + cd.Fixation_point_off;
    else
        disp('RFPlot: no RT; saccade onset approximated by the choice time.');
        mk = cd.Choicetime;
    end
end


function w = pickWin(a, b, def)
% [a b] when both parse, else the default.
    if any(isnan([a b]));  w = def;  else;  w = [a b];  end
end


function M = computeMap(tc, rate, mRel, sel, pos, psthWin, P)
% One RF map: per-trial rates (already windowed around mRel) averaged per target
% condition into the RF grid, plus 8 x nRings spatial PSTHs aligned on mRel.
% Trials used: sel & a valid target position & a valid marker.
%
% Returns gridSm, tgt_xy, nTrials, peakFR, psth (t/mean/sem/n/raster/label), and
% cond (theta, rho, x, y, rate, n per unique target condition) for the RF search.
    nG = numel(P.GRID_EDGES) - 1;
    valid = sel & ~isnan(pos.x) & ~isnan(pos.y) & ~isnan(mRel);

    % Unique (theta, rho) conditions. uniquetol with an ABSOLUTE tolerance
    % (DataScale = 1): rounding merged distinct conditions and pushed rho across
    % an RHO_EDGES boundary, and the default relative tolerance scales with the
    % theta range (~360) so it under/over-merges rho (~20).
    [cond, ~, condId] = uniquetol([pos.theta(valid), pos.rho(valid)], 1e-6, ...
        'ByRows', true, 'DataScale', 1);
    nCond = size(cond, 1);
    % Target_1_theta is already 0 = +x, counter-clockwise, [0, 360).
    sIdxC = arrayfun(@(k) getSectorIdx(cond(k, 1), cond(k, 2), P.RHO_EDGES), (1:nCond)');
    if isempty(sIdxC);  sIdxC = zeros(0, 1);  end
    xRep = accumarray(condId, pos.x(valid), [nCond, 1], @mean);
    yRep = accumarray(condId, pos.y(valid), [nCond, 1], @mean);
    ixC  = discretize(xRep, P.GRID_EDGES);
    iyC  = discretize(yRep, P.GRID_EDGES);

    % RF grid, per condition -> grid cell.
    rV = rate(valid);
    condSum = accumarray(condId, rV, [nCond, 1], @(v) sum(v(~isnan(v))), 0);
    condCnt = accumarray(condId, ~isnan(rV), [nCond, 1], @sum, 0);
    okGrid  = ~isnan(ixC) & ~isnan(iyC);
    linIdx  = sub2ind([nG, nG], iyC(okGrid), ixC(okGrid));
    gridSum = reshape(accumarray(linIdx, condSum(okGrid), [nG * nG, 1], @sum, 0), nG, nG);
    gridCnt = reshape(accumarray(linIdx, condCnt(okGrid), [nG * nG, 1], @sum, 0), nG, nG);
    gridFR = nan(nG);  has = gridCnt > 0;
    gridFR(has) = gridSum(has) ./ gridCnt(has);
    M.gridSm = smoothGrid(gridFR, gridCnt, P.GRID_CTRS, P.SMOOTH_SIGMA, P.RF_EXTRAP_MIN);

    condRate = nan(nCond, 1);
    condRate(condCnt > 0) = condSum(condCnt > 0) ./ condCnt(condCnt > 0);
    M.cond = struct('theta', cond(:, 1), 'rho', cond(:, 2), 'x', xRep, 'y', yRep, ...
        'rate', condRate, 'n', condCnt);

    % Spatial PSTH + raster per sector (trials grouped through their condition).
    sectorOfTrial = sIdxC(condId);
    validIdx = find(valid);
    t_edges = psthWin(1) : P.BIN_MS : psthWin(2);
    t_c = t_edges(1:end-1) + P.BIN_MS/2;
    nB  = numel(t_c);
    psthN = zeros(P.N_SECTORS, 1);
    psthMean = zeros(P.N_SECTORS, nB);
    psthSEM  = zeros(P.N_SECTORS, nB);
    raster   = repmat({{}}, P.N_SECTORS, 1);
    for s = 1:P.N_SECTORS   % 24 sectors; each one's trials processed vectorized
        trIdx = validIdx(sectorOfTrial == s);
        R = computePSTH(tc(trIdx), mRel(trIdx), psthWin, P);
        psthN(s) = R.n;  psthMean(s, :) = R.mean;  psthSEM(s, :) = R.sem;
        raster{s} = R.raster;
    end

    % Panel titles from the actual (theta, rho) of the contributing conditions.
    sectorLabel = repmat({''}, P.N_SECTORS, 1);
    for s = 1:P.N_SECTORS
        inSec = find(sIdxC == s);
        if isempty(inSec)
            sOct  = ceil(s / P.nRings);
            sRing = s - (sOct - 1) * P.nRings;
            sectorLabel{s} = sprintf('%d%s, rho %s (no data)', P.OCT_THETAS(sOct), ...
                P.deg, P.RHO_BAND_STR{sRing});
        else
            parts = arrayfun(@(k) sprintf('%.0f%s/%.1f', cond(k, 1), P.deg, cond(k, 2)), ...
                inSec, 'UniformOutput', false);
            sectorLabel{s} = strjoin(parts, ', ');
        end
    end

    M.gridCtrs = P.GRID_CTRS;
    presOK = sel & pos.presented & ~isnan(pos.x) & ~isnan(pos.y);
    M.tgt_xy  = unique([pos.x(presOK), pos.y(presOK)], 'rows');
    M.nTrials = sum(valid);
    M.peakFR  = max([M.gridSm(:); 0]);
    M.psth = struct('t', t_c, 'mean', psthMean, 'sem', psthSEM, 'n', psthN, ...
        'raster', {raster}, 'label', {sectorLabel});
end


function R = computePSTH(tcSub, mRelSub, psthWin, P)
% Smoothed mean +- SEM firing rate and raster (ms from the marker) for a set of
% trials. tcSub: 1 x n cell of spike times (s from Start); mRelSub: n marker
% times (s from Start).
    t_edges = psthWin(1) : P.BIN_MS : psthWin(2);
    R.t = t_edges(1:end-1) + P.BIN_MS/2;
    n = numel(tcSub);
    R.n = n;
    R.mean = zeros(1, numel(R.t));
    R.sem  = zeros(1, numel(R.t));
    R.raster = {};
    if n == 0;  return;  end
    spMs = cellfun(@(spk, m) (spk - m) * 1000, tcSub(:).', num2cell(mRelSub(:)).', ...
        'UniformOutput', false);
    counts = cell2mat(cellfun(@(sp) histcounts(sp, t_edges), spMs, 'UniformOutput', false).');
    fr = counts / (P.BIN_MS / 1000);
    R.mean = conv(mean(fr, 1), P.kern, 'same');
    if n > 1
        R.sem = conv(std(fr, 0, 1) / sqrt(n), P.kern, 'same');
    end
    R.raster = cellfun(@(sp) sp(sp >= psthWin(1) & sp <= psthWin(2)), spMs, 'UniformOutput', false);
end


function sec = sectorOfTrials(theta, rho, RHO_EDGES)
% Vectorized getSectorIdx: sector index per trial (8 octants x nRings bands,
% octant secNum order E,NE,N,NW,W,SW,S,SE; band upper edge inclusive; beyond the
% last edge -> outermost band). NaN where theta or rho is NaN.
    nRings = numel(RHO_EDGES) - 1;
    secNum = floor(mod(mod(theta, 360) + 22.5, 360) / 45) + 1;
    ring   = 1 + sum(rho(:) > RHO_EDGES(2:end-1), 2);
    ring   = min(ring, nRings);
    sec    = (secNum(:) - 1) * nRings + ring;
    sec(isnan(theta(:)) | isnan(rho(:))) = NaN;
end


function L = findRFSector(rate, trialSector, okMarker, isVisT, isMem, P)
% RF = the sector with the largest mean per-trial rate (visual window, all
% trials) among sectors holding at least one visual AND one memory saccade
% trial. Opposite = the mirror sector (octant + 4, same band), whatever it holds.
% Each is a struct: sector, theta (octant centre), rho [min max] band, rate,
% nVS, nMS, poly (wedge outline [x y] for the heatmap). L.rf = [] when no sector
% qualifies; L.opp is then [] too.
    L.rf = [];  L.opp = [];
    nS = P.N_SECTORS;
    ok = okMarker & ~isnan(trialSector) & ~isnan(rate);
    sIdx = trialSector(ok);
    rSum = accumarray(sIdx, rate(ok), [nS, 1], @sum, 0);
    nAll = accumarray(sIdx, 1,        [nS, 1], @sum, 0);
    nVS  = accumarray(sIdx, double(isVisT(ok)), [nS, 1], @sum, 0);
    nMS  = accumarray(sIdx, double(isMem(ok)),  [nS, 1], @sum, 0);
    secRate = rSum ./ nAll;                      % NaN where empty
    eligible = nVS > 0 & nMS > 0;
    if ~any(eligible);  return;  end
    cand = secRate;  cand(~eligible) = -Inf;
    [~, s] = max(cand);

    describe = @(k) sectorInfo(k, secRate(k), nVS(k), nMS(k), P);
    L.rf = describe(s);
    oct  = ceil(s / P.nRings);  ring = s - (oct - 1) * P.nRings;
    oppS = (mod(oct - 1 + 4, 8)) * P.nRings + ring;
    L.opp = describe(oppS);
end


function I = sectorInfo(s, rate, nVS, nMS, P)
% Geometry + counts for sector s. The outermost band is open-ended in the data;
% its outline is drawn to the edge of the map (20 deg).
    oct  = ceil(s / P.nRings);  ring = s - (oct - 1) * P.nRings;
    th   = P.OCT_THETAS(oct);
    rho  = P.RHO_EDGES(ring:ring + 1);
    a    = linspace(th - 22.5, th + 22.5, 30);
    r1   = min(rho(2), 20);
    I = struct('sector', s, 'theta', th, 'rho', rho, 'rate', rate, 'nVS', nVS, 'nMS', nMS, ...
        'poly', [[rho(1) * cosd(a), r1 * cosd(fliplr(a)), rho(1) * cosd(a(1))].', ...
                 [rho(1) * sind(a), r1 * sind(fliplr(a)), rho(1) * sind(a(1))].']);
end


function C = computeComparison(tc, loc, trialSector, isVisT, isMem, mkRel, q, P)
% Visual- vs memory-saccade PSTH + raster for the trials in one sector, aligned
% on visual onset (q.visPsth) and on saccade onset (q.sacPsth). loc = [] -> empty.
    C.loc = loc;
    groups = {'VS', isVisT; 'MS', isMem};
    aligns = {'vis', q.visPsth; 'sac', q.sacPsth};
    atLoc = false(size(isMem));
    if ~isempty(loc)
        atLoc = trialSector == loc.sector;
    end
    for a = 1:2
        m = mkRel.(aligns{a, 1});
        for g = 1:2
            idx = find(atLoc & groups{g, 2} & ~isnan(m));
            C.(aligns{a, 1}).(groups{g, 1}) = computePSTH(tc(idx), m(idx), aligns{a, 2}, P);
        end
    end
end


function yMax = compareYMax(C)
% Shared y-limit for the four comparison panels (RF + opposite, both alignments).
    v = [];
    for part = {'rf', 'opp'}
        for a = {'vis', 'sac'}
            for g = {'VS', 'MS'}
                R = C.(part{1}).(a{1}).(g{1});
                v = [v, R.mean + R.sem]; %#ok<AGROW>
            end
        end
    end
    yMax = max([v, 0]);
    if ~isfinite(yMax) || yMax <= 0;  yMax = 1;  end
    yMax = yMax * 1.1;
end


function s = locString(L, deg)
% Status lines for the RF / opposite sectors.
    if isempty(L.rf)
        s = sprintf('RF sector: none holds both\nvisual and memory saccade trials');
        return
    end
    s = sprintf('RF  %s  %.1f Hz\nOpp %s  %.1f Hz', sectorStr(L.rf, deg), L.rf.rate, ...
        sectorStr(L.opp, deg), L.opp.rate);
end


function s = sectorStr(I, deg)
% '45° ±22.5°, rho 14-25°'
    s = sprintf('%d%s %s22.5%s, rho %g-%g%s', I.theta, deg, char(177), deg, ...
        I.rho(1), I.rho(2), deg);
end


% =========================================================================
% PLOT LAYER — render only; reads computed structs, derives no numbers
% =========================================================================
function h = createMapAxes(pnl, nRings)
% Heatmap in the centre, 8 octants x nRings spatial-PSTH panels around it.
% Returns handles + which panels show x tick labels.
    pw = 0.085;  ph = 0.095;  gx = 0.008;  gy = 0.008;
    gySep = 0.015;  gHM = 0.030;  lm = 0.05;  rm = 0.05;  bm = 0.03;
    ringBlockH = nRings*ph + (nRings-1)*gySep;
    ringBlockW = nRings*pw + (nRings-1)*gx;
    y3  = bm + ringBlockH + gHM;                 % heatmap bottom edge
    hmh = 2*ph + gy;                             % heatmap height
    hmx = lm + ringBlockW + gHM;                 % heatmap left edge
    hmw = 1 - rm - ringBlockW - gHM - hmx;       % heatmap width
    xNS = hmx + hmw/2 - pw/2;                    % N/S column
    yWE = y3 + (hmh - ph)/2;                     % E/W row

    h.HM = axes('Parent', pnl, 'Units', 'normalized', 'Position', [hmx, y3, hmw, hmh]);
    DIRX = [1  1  0 -1 -1 -1  0  1];   % E,NE,N,NW,W,SW,S,SE
    DIRY = [0  1  1  1  0 -1 -1 -1];
    stepX = pw + gx;  stepY = ph + gySep;
    nS = 8 * nRings;
    h.PS = gobjects(nS, 1);
    h.showX = false(nS, 1);
    for oct = 1:8
        if     DIRX(oct) > 0;  ax0 = hmx + hmw + gHM;
        elseif DIRX(oct) < 0;  ax0 = hmx - gHM - pw;
        else;                  ax0 = xNS;
        end
        if     DIRY(oct) > 0;  ay0 = y3 + hmh + gHM;
        elseif DIRY(oct) < 0;  ay0 = y3 - gHM - ph;
        else;                  ay0 = yWE;
        end
        for ring = 1:nRings
            sIdx = (oct - 1) * nRings + ring;
            h.PS(sIdx) = axes('Parent', pnl, 'Units', 'normalized', 'Position', ...
                [ax0 + (ring-1)*DIRX(oct)*stepX, ay0 + (ring-1)*DIRY(oct)*stepY, pw, ph]);
            % x ticks only on the ring nearest the heatmap in a vertical stack
            h.showX(sIdx) = DIRY(oct) == 0 || (DIRY(oct) > 0 && ring == 1) ...
                || (DIRY(oct) < 0 && ring == nRings);
        end
    end
end


function ax = createCompareAxes(f)
% Two panels: aligned on visual onset (left) and on saccade onset (right).
    ax = gobjects(1, 2);
    ax(1) = axes('Parent', f, 'Units', 'normalized', 'Position', [0.06 0.12 0.42 0.72]);
    ax(2) = axes('Parent', f, 'Units', 'normalized', 'Position', [0.55 0.12 0.42 0.72]);
end


function drawMap(h, M, titleStr, opts, loc)
% Heatmap + spatial PSTHs for one map. Skipped when its figure was closed.
% loc (optional) outlines the RF sector (magenta) and opposite sector (cyan).
    if ~isgraphics(h.HM);  return;  end
    plotHeatmap(h.HM, M, titleStr, opts.deg);
    if ~isempty(loc) && ~isempty(loc.rf)
        plot(h.HM, loc.rf.poly(:, 1),  loc.rf.poly(:, 2),  'm-', 'LineWidth', 2.5);
        plot(h.HM, loc.opp.poly(:, 1), loc.opp.poly(:, 2), 'c--', 'LineWidth', 2.5);
    end
    allMax = max(max(M.psth.mean + M.psth.sem, [], 2));
    if isempty(allMax) || isnan(allMax) || allMax <= 0;  allMax = 1;  end
    yl = [0, allMax * 1.1];
    for s = 1:numel(h.PS)
        drawSectorPanel(h.PS(s), M.psth.t, M.psth.mean(s, :), M.psth.sem(s, :), ...
            M.psth.n(s), M.psth.label{s}, yl, h.showX(s), opts.showPSTH, opts.showRas, ...
            M.psth.raster{s}, opts.clr, opts.rasClr);
    end
end


function plotHeatmap(ax, M, titleStr, deg)
% RF firing-rate heatmap with the fixation point, presented targets, and (when a
% valid fit is present) the Gaussian ellipse + centre.
    cla(ax, 'reset');  hold(ax, 'on');
    imagesc(ax, M.gridCtrs, M.gridCtrs, M.gridSm);
    set(ax, 'YDir', 'normal');
    axis(ax, [-20 20 -20 20]);  axis(ax, 'square');
    scatter(ax, 0, 0, 30, [1 0 0], 'filled');
    if ~isempty(M.tgt_xy)
        scatter(ax, M.tgt_xy(:, 1), M.tgt_xy(:, 2), 40, 'w', 'o', 'LineWidth', 1);
    end
    colormap(ax, 'parula');
    cb = colorbar(ax, 'Location', 'eastoutside');
    cb.Label.String = 'FR (sp/s)';
    set(ax, 'XTick', [], 'YTick', []);
    box(ax, 'on');

    rf   = M.fit;
    rfOK = ~isempty(rf) && all(isfinite([rf.x0 rf.y0 rf.sx rf.sy])) && ...
           rf.sx > 0 && rf.sx < 20 && rf.sy > 0 && rf.sy < 20;
    if rfOK
        th = linspace(0, 2*pi, 200);
        plot(ax, rf.x0 + rf.sx*cos(th), rf.y0 + rf.sy*sin(th), 'w-', 'LineWidth', 2);
        plot(ax, rf.x0, rf.y0, 'r+', 'MarkerSize', 16, 'LineWidth', 2.5);
        title(ax, sprintf('%s  (n=%d)  fit (%.1f%s, %.1f%s)', titleStr, M.nTrials, ...
            rf.x0, deg, rf.y0, deg), 'FontSize', 10);
    else
        title(ax, sprintf('%s  (n=%d trials)', titleStr, M.nTrials), 'FontSize', 10);
    end
end


function drawCompareFigure(ax, C, whereStr, yMax, vsClr, msClr, deg, ch, un)
% One comparison figure: visual- vs memory-saccade PSTH (mean +- SEM) with their
% rasters stacked above the PSTH in the same axes, for both alignments.
    if ~all(isgraphics(ax));  return;  end
    if isempty(C.loc)
        locStr = 'no sector holds both visual and memory saccade trials';
    else
        locStr = sprintf('sector %s   (mean %.1f Hz in visual window)', ...
            sectorStr(C.loc, deg), C.loc.rate);
    end
    names = {'vis', 'Aligned on target onset (ms)'; 'sac', 'Aligned on saccade onset (ms)'};
    for a = 1:2
        A = C.(names{a, 1});
        drawComparePanel(ax(a), A.VS, A.MS, yMax, vsClr, msClr, names{a, 2});
    end
    sgtitle(ancestor(ax(1), 'figure'), sprintf('Ch %d  Unit %d   %s  %s', ch, un, whereStr, locStr), ...
        'FontSize', 12, 'FontWeight', 'bold');
end


function drawComparePanel(ax, VS, MS, yMax, vsClr, msClr, xLabelStr)
% PSTHs in [0, yMax]; raster band above (memory saccade rows, then visual
% saccade rows on top), one tick row per trial.
    cla(ax, 'reset');  hold(ax, 'on');
    t = VS.t;
    rasH  = yMax * 0.9;                 % raster band height
    base  = yMax * 1.05;                % raster band bottom
    nTot  = max(VS.n + MS.n, 1);
    rowH  = rasH / nTot;
    rows  = {MS, msClr, 0; VS, vsClr, MS.n};
    for g = 1:2
        R = rows{g, 1};
        if R.n == 0;  continue;  end
        lens = cellfun(@numel, R.raster);
        x = [R.raster{:}];
        if isempty(x);  continue;  end
        rowOf = repelem((1:R.n) + rows{g, 3}, lens);
        y0 = base + (rowOf - 1) * rowH;
        plot(ax, [x; x; nan(size(x))], [y0 + 0.1*rowH; y0 + 0.9*rowH; nan(size(x))], ...
            '-', 'Color', rows{g, 2}, 'LineWidth', 0.6);
    end
    hv = gobjects(0);  lg = {};
    for g = [2 1]                        % legend order: VS, MS
        R = rows{g, 1};
        if R.n == 0;  continue;  end
        fill(ax, [t, fliplr(t)], [R.mean + R.sem, fliplr(R.mean - R.sem)], rows{g, 2}, ...
            'FaceAlpha', 0.2, 'EdgeColor', 'none');
        hv(end+1) = plot(ax, t, R.mean, 'Color', rows{g, 2}, 'LineWidth', 1.8); %#ok<AGROW>
        lg{end+1} = sprintf('%s (n=%d)', ternary(g == 2, 'Visual saccade', 'Memory saccade'), R.n); %#ok<AGROW>
    end
    plot(ax, [0 0], [0, base + rasH], '--', 'Color', [0.5 0.5 0.5], 'LineWidth', 0.8);
    plot(ax, [t(1) - 5, t(end) + 5], [1 1] * yMax * 1.02, '-', 'Color', [0.85 0.85 0.85]);
    xlim(ax, [t(1) - 5, t(end) + 5]);
    ylim(ax, [0, base + rasH]);
    yt = get(ax, 'YTick');
    set(ax, 'YTick', yt(yt <= yMax), 'TickDir', 'out', 'Box', 'off', 'FontSize', 9);
    xlabel(ax, xLabelStr);  ylabel(ax, 'Firing rate (sp/s)');
    if isempty(hv)
        text(ax, mean(t), yMax / 2, 'no trials', 'HorizontalAlignment', 'center', ...
            'Color', [0.5 0.5 0.5]);
    else
        legend(ax, hv, lg, 'Location', 'northoutside', 'Orientation', 'horizontal', ...
            'Box', 'off', 'FontSize', 9, 'AutoUpdate', 'off');
    end
end


function out = ternary(c, a, b)
    if c;  out = a;  else;  out = b;  end
end


function drawSectorPanel(ax, t_c, mn, se, n, label, yl, showX, showPSTH, showRaster, rasterCell, clr, rasterClr)
% One spatial-PSTH panel: optional light raster behind, optional mean +- SEM band,
% zero line, sector label + trial count. At least one of PSTH / raster is on.
    cla(ax, 'reset');  hold(ax, 'on');

    if showRaster && ~isempty(rasterCell)
        nT = numel(rasterCell);
        h  = yl(2) / max(nT, 1);
        lens = cellfun(@numel, rasterCell);
        x = [rasterCell{:}];
        if ~isempty(x)
            yc = repelem(yl(2) * ((1:nT) - 0.5) / nT, lens);
            plot(ax, [x; x; nan(size(x))], [yc - h*0.45; yc + h*0.45; nan(size(x))], ...
                '-', 'Color', rasterClr, 'LineWidth', 0.5);
        end
    end

    if showPSTH && n > 0
        fill(ax, [t_c, fliplr(t_c)], [mn + se, fliplr(mn - se)], clr, ...
            'FaceAlpha', 0.25, 'EdgeColor', 'none');
        plot(ax, t_c, mn, 'Color', clr, 'LineWidth', 1.2);
    end
    plot(ax, [0 0], yl, '--', 'Color', [0.6 0.6 0.6], 'LineWidth', 0.8);

    xlim(ax, [t_c(1), t_c(end)]);
    ylim(ax, yl);
    title(ax, sprintf('%s  n=%d', label, n), 'FontSize', 8, 'FontWeight', 'bold');
    set(ax, 'TickDir', 'out', 'FontSize', 6, 'Box', 'on');
    if ~showX;  set(ax, 'XTickLabel', []);  end
end


% =========================================================================
% PORTED MATH HELPERS (from plotJivesReceptiveField.m)
% =========================================================================
function kern = buildKernel(sigma_ms, bin_ms)
% Normalized Gaussian smoothing kernel on the PSTH bin grid.
    sb  = sigma_ms / bin_ms;
    kSz = 2*ceil(3*sb) + 1;
    x   = -floor(kSz/2) : floor(kSz/2);
    kern = exp(-0.5 * (x / sb).^2);
    kern = kern / sum(kern);
end


function gridSm = smoothGrid(gridFR, gridCnt, GRID_CTRS, SMOOTH_SIGMA, RF_EXTRAP_MIN)
% Smoothed RF map: natural-neighbour interpolation (nearest outside the hull) once
% there are enough observations, else NaN-aware normalized Gaussian smoothing with
% no extrapolation into empty regions.
    has  = ~isnan(gridFR);
    nPts = sum(has(:));
    nObs = sum(gridCnt(:));
    [gxm, gym] = meshgrid(GRID_CTRS, GRID_CTRS);
    if nPts >= 3 && nObs >= 2 * RF_EXTRAP_MIN
        F = scatteredInterpolant(gxm(has), gym(has), double(gridFR(has)), 'natural', 'nearest');
        gridSm = imgaussfilt(F(gxm, gym), SMOOTH_SIGMA);
    elseif nPts >= 1
        dataMap = gridFR;  dataMap(~has) = 0;
        num = imgaussfilt(dataMap, SMOOTH_SIGMA);
        den = imgaussfilt(double(has), SMOOTH_SIGMA);
        gridSm = num ./ max(den, 1e-6);
        gridSm(den < 0.02) = 0;
    else
        gridSm = zeros(size(gridFR));
    end
end


function sIdx = getSectorIdx(theta, rho, RHO_EDGES)
% (theta deg, rho deg) -> sector index. 8 equal 45 deg compass octants x
% numel(RHO_EDGES)-1 rho bands (each band's upper edge inclusive); ring 1
% is the innermost/nearest band.
    if isnan(theta) || isnan(rho)
        sIdx = NaN;  return;
    end
    nRings   = numel(RHO_EDGES) - 1;
    theta360 = mod(theta, 360);
    secNum = floor(mod(theta360 + 22.5, 360) / 45) + 1; % 1-8: E,NE,N,NW,W,SW,S,SE
    ring = nRings;                                       % default: outermost band
    for i = 1:nRings
        if rho <= RHO_EDGES(i+1);  ring = i;  break;  end
    end
    sIdx = (secNum - 1) * nRings + ring;
end


function fitResult = fitGaussian2D(gridFR_sm, GRID_CTRS)
% Fit an elliptical 2-D Gaussian to the smoothed RF map. Returns struct with fields
% x0, y0 (centre deg), sx, sy (sigma deg), A, B; [] when too few positive cells.
    [gxm, gym] = meshgrid(GRID_CTRS, GRID_CTRS);
    z  = gridFR_sm(:);  xv = gxm(:);  yv = gym(:);
    valid = ~isnan(z) & z > 0;
    if sum(valid) < 6
        fitResult = [];  return;
    end
    xv = xv(valid);  yv = yv(valid);  zv = z(valid);

    [A0, idx] = max(zv);
    B0 = min(zv);
    x0 = xv(idx);  y0 = yv(idx);

    gauss2d = @(p, x, y) p(1)*exp(-((x-p(2)).^2/(2*p(4)^2) + (y-p(3)).^2/(2*p(5)^2))) + p(6);
    cost    = @(p) sum((zv - gauss2d(p, xv, yv)).^2);

    p0   = [A0 - B0, x0, y0, 2, 2, B0];
    opts = optimset('Display', 'off', 'MaxIter', 3000, 'TolFun', 1e-8, 'TolX', 1e-6);
    try
        pFit = fminsearch(cost, p0, opts);
        fitResult = struct('x0', pFit(2), 'y0', pFit(3), ...
            'sx', abs(pFit(4)), 'sy', abs(pFit(5)), 'A', pFit(1), 'B', pFit(6));
    catch
        fitResult = [];
    end
end


% =========================================================================
% Per-unit note persistence (unit_rf_notes.csv)
% =========================================================================
function notes = loadNotes(noteFile, chan, unit)
% Seed per-unit notes from the saved CSV, matched by (Channel, Unit).
    n = numel(chan);
    notes = repmat({''}, n, 1);
    if isempty(noteFile) || exist(noteFile, 'file') ~= 2
        return
    end
    try
        Tb = readtable(noteFile, 'TextType', 'string');
    catch
        return
    end
    if isempty(Tb) || ~all(ismember({'Channel', 'Unit'}, Tb.Properties.VariableNames))
        return
    end
    [tf, loc] = ismember([chan, unit], [Tb.Channel, Tb.Unit], 'rows');
    hasNote   = ismember('Note', Tb.Properties.VariableNames);
    for k = find(tf(:).')
        if hasNote;  notes{k} = safeStr(Tb.Note(loc(k)));  end
    end
end


function saveNotes(noteFile, chan, unit, S)
% Persist units that carry a note, overwriting so a cleared note disappears.
    if isempty(noteFile);  return;  end
    hasNote = ~cellfun(@isempty, {S.Note});
    Tb = table(chan(hasNote), unit(hasNote), string({S(hasNote).Note})', ...
        'VariableNames', {'Channel', 'Unit', 'Note'});
    try
        noteDir = fileparts(noteFile);
        if ~isempty(noteDir) && ~exist(noteDir, 'dir');  mkdir(noteDir);  end
        writetable(Tb, noteFile);
    catch ME
        warning('RFPlot:saveNotes', 'Could not write %s: %s', noteFile, ME.message);
    end
end


function s = safeStr(x)
% Coerce a table cell (string / char / cellstr / NaN) to a plain char row.
    if isstring(x)
        if ismissing(x);  s = '';  else;  s = char(x);  end
    elseif iscell(x)
        s = char(x);
    elseif ischar(x)
        s = x;
    elseif isnumeric(x) && all(isnan(x))
        s = '';
    else
        s = char(string(x));
    end
end
