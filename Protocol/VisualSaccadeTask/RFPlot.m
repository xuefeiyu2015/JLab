function rfsummary = RFPlot(data, cfg, plotFlag, savePath, reCompute)
% Receptive-field analysis for the interleaved visual + memory saccade tasks:
% an interactive per-unit browser built from the OFFLINE spike raster.
%
% The two saccade tasks are run intermixed in one block and share the visual
% response, so the router hands their trials to ONE call. Seven figures, all
% driven by the control column of the first one:
%   1. Visual RF map     - aligned on target onset, ALL trials (visual + memory
%                          saccade), firing in the visual RF window
%                          (default 50..200 ms): heatmap + 24 spatial PSTHs.
%   2. Saccade RF map, visual saccade trials  - aligned on saccade onset,
%   3. Saccade RF map, memory saccade trials  - firing in the saccade RF window
%                          (default -50..+50 ms): heatmap + spatial PSTHs.
%   4. RF vs opposite    - PSTH + raster in the RF sector (trial-type colour)
%                          and the anti-RF sector (gray) overlaid, aligned on
%                          target onset and on saccade onset: top row visual
%                          saccade trials, bottom row memory saccade trials.
%   5. Delay / memory RF - one row per trial type, each at a single measured
%                          target location (no pooling across angles) vs the
%                          location opposite it (gray): visual saccade trials at
%                          the location with the strongest delay activity
%                          (delay window, default 200..800 ms from target on);
%                          memory saccade trials at the location with the
%                          strongest memory activity (memory window, default
%                          800..1500 ms from target on).
%   6. Delay RF map      - visual saccade trials, target-aligned, delay window.
%   7. Memory RF map     - memory saccade trials, target-aligned, memory window.
% Target-aligned PSTHs shade the memory target-on period (0 .. requested
% target 1 visible duration of the memory trials).
% The RF is a SECTOR -- one of the 8 x nRings (45 deg wedge x eccentricity band)
% sectors of the spatial-PSTH panels -- chosen from the same data as the visual
% RF map (all trials, target-aligned, visual RF window), whatever trial types it
% holds: with "Fit RF" on, the sector containing the fitted Gaussian centre;
% otherwise the sector with the largest mean firing rate. Pooling a sector
% instead of one exact target position keeps a one-trial position from winning.
% The opposite is the mirror sector: the wedge 180 deg away, same band. The
% comparison shows whichever trial types each sector holds.
%
% Ported from the online reference OnlinePlotBlackRock/jivesLink/
% plotJivesReceptiveField.m (RF grid, spatial PSTHs, 2-D Gaussian fit), driven by
% the exported online_spike product (data.spike) and the trials table
% (data.comments). The navigator, per-unit caching and cross-task summary CSV
% mirror spikeCheck.m. The summary is written by the headless path
% (plotFlag = false); its Note column is left empty.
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
    DELAY_WIN_MS    = [200, 800];     % visual saccade delay activity, from target onset
    MEMORY_WIN_MS   = [800, 1500];    % memory saccade memory activity, from target onset
    VIS_PSTH_WIN_MS = [-200, 600];    % PSTH span aligned on target onset
    SAC_PSTH_WIN_MS = [-400, 200];    % PSTH span aligned on saccade onset
    VS_CLR       = [0.20 0.50 0.90];  % visual saccade
    MS_CLR       = [0.85 0.33 0.10];  % memory saccade
    PSTH_CLR     = [0.20 0.50 0.90];  % spatial PSTHs in the maps
    RASTER_CLR   = [0.75 0.80 0.92];

    P = struct();                     % map/PSTH constants for the pure helpers
    P.BIN_MS        = 10;
    P.PSTH_SIGMA    = 20;
    P.SMOOTH_SIGMA  = 2.5;
    P.GRID_EDGES    = -20:1:20;
    P.GRID_CTRS     = (P.GRID_EDGES(1:end-1) + P.GRID_EDGES(2:end)) / 2;
    P.RHO_EDGES     = [0, 8, 14, 25];  % deg; band upper edge inclusive per band
    P.nRings        = numel(P.RHO_EDGES) - 1;
    P.N_SECTORS     = 8 * P.nRings;    % 8 compass octants x nRings rho bands
    P.RF_NEAR_DEG     = 3;             % deg; tested region = hull + this fringe
    P.RF_EXTRAP_MAX_DEG = 8;           % deg; no map value farther than this from a target
    P.RF_EXTRAP_SIGMA = 4;             % deg; distance falloff of the extrapolation weights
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
    [LC, trialCond] = targetConditions(pos);   % measured target locations (figure 5)
    memTargetMs = memoryTargetDuration(cd, isMem);  % shaded on the visual-map PSTHs

    % ── Per-unit store + cache seeding ─────────────────────────────────────
    S = repmat(struct('Channel', NaN, 'Unit', NaN, 'Note', '', ...
        'rf_x0', NaN, 'rf_y0', NaN, 'rf_sx', NaN, 'rf_sy', NaN, ...
        'rf_A', NaN, 'rf_B', NaN, 'rf_peakFR', NaN, 'nTrials', NaN, ...
        'rfWinMs', [NaN NaN], 'psthWinMs', [NaN NaN], 'sacWinMs', [NaN NaN], ...
        'loc_theta', NaN, 'loc_rho0', NaN, 'loc_rho1', NaN, 'loc_rate', NaN, ...
        'opp_theta', NaN, 'opp_rate', NaN, ...
        'vsac_peakFR', NaN, 'msac_peakFR', NaN, 'nVS', NaN, 'nMS', NaN), nRow, 1);

    if isempty(savePath)
        cacheFile = '';
    else
        cacheFile = fullfile(savePath, 'AnalysisCache', ...
            sprintf('RFSummary_%s.mat', ACTIVE_TASK));
    end
    for k = 1:nRow
        S(k).Channel = chan(k);
        S(k).Unit    = unit(k);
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
        'visPsth', VIS_PSTH_WIN_MS, 'sacPsth', SAC_PSTH_WIN_MS, ...
        'delWin', DELAY_WIN_MS, 'memWin', MEMORY_WIN_MS);

    fig = figure('Name', 'RF map: visual response (visual + memory saccade trials)', ...
        'Color', 'w', 'Position', [50 40 1700 1150]);

    % --- left control column (drives all seven figures) -------------------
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
    lbl(0.625, 'Delay window, VS (ms, from target on)');
    delT0 = edt(0.01,  0.592, DELAY_WIN_MS(1));    delT1 = edt(0.085, 0.592, DELAY_WIN_MS(2));
    lbl(0.560, 'Memory window, MS (ms, from target on)');
    memT0 = edt(0.01,  0.527, MEMORY_WIN_MS(1));   memT1 = edt(0.085, 0.527, MEMORY_WIN_MS(2));
    lbl(0.495, 'PSTH window, target-aligned (ms)');
    vpT0  = edt(0.01,  0.462, VIS_PSTH_WIN_MS(1)); vpT1  = edt(0.085, 0.462, VIS_PSTH_WIN_MS(2));
    lbl(0.430, 'PSTH window, saccade-aligned (ms)');
    spT0  = edt(0.01,  0.397, SAC_PSTH_WIN_MS(1)); spT1  = edt(0.085, 0.397, SAC_PSTH_WIN_MS(2));

    psthChk = uicontrol(fig, 'Style', 'checkbox', 'Units', 'normalized', 'Position', [0.01 0.357 0.14 0.030], ...
        'String', 'Show PSTH (maps)', 'Value', 1, 'BackgroundColor', 'w', 'Callback', @onToggle);
    rasChk = uicontrol(fig, 'Style', 'checkbox', 'Units', 'normalized', 'Position', [0.01 0.327 0.14 0.030], ...
        'String', 'Show raster (maps)', 'Value', 0, 'BackgroundColor', 'w', 'Callback', @onToggle);

    uicontrol(fig, 'Style', 'pushbutton', 'Units', 'normalized', 'Position', [0.01 0.280 0.14 0.040], ...
        'String', 'Fit RF (2D Gaussian)', 'BackgroundColor', [0.30 0.70 0.40], ...
        'ForegroundColor', 'w', 'Callback', @(~,~) onFitRF());
    statusTxt = uicontrol(fig, 'Style', 'text', 'Units', 'normalized', 'Position', [0.01 0.155 0.14 0.115], ...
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

    % --- figure 4: RF vs anti-RF, visual saccade row + memory saccade row ---
    figCmp = figure('Name', 'RF vs opposite: visual vs memory saccade', 'Color', 'w', ...
        'Position', [170 60 1300 1000]);
    axCmp  = createCompareAxes(figCmp, 2);       % 2 x 2: (VS, MS) x (target, saccade)

    % --- figure 5: delay / memory activity at single measured locations ----
    % Each row picks its own location (no pooling across angles), so each row
    % exists even where the other trial type was not tested.
    figMsRF = figure('Name', 'Delay / memory RF: strongest measured location', ...
        'Color', 'w', 'Position', [250 60 1300 1000]);
    axMsRF  = createCompareAxes(figMsRF, 2);     % 2 x 2: (VS, MS) x (target, saccade)

    % --- figures 6-7: delay (VS) and memory (MS) RF maps ------------------
    figDel = figure('Name', 'Delay RF map: visual saccade trials', 'Color', 'w', ...
        'Position', [290 70 1400 1000]);
    hDel = createMapAxes(uipanel(figDel, 'Units', 'normalized', 'Position', [0.01 0.01 0.98 0.98], ...
        'BackgroundColor', 'w', 'BorderType', 'none'), P.nRings);
    figMem = figure('Name', 'Memory RF map: memory saccade trials', 'Color', 'w', ...
        'Position', [330 90 1400 1000]);
    hMem = createMapAxes(uipanel(figMem, 'Units', 'normalized', 'Position', [0.01 0.01 0.98 0.98], ...
        'BackgroundColor', 'w', 'BorderType', 'none'), P.nRings);

    % Closing the control figure closes the whole browser.
    fig.CloseRequestFcn = @(~, ~) delete([fig, figVS(isgraphics(figVS)), ...
        figMS(isgraphics(figMS)), figCmp(isgraphics(figCmp)), figMsRF(isgraphics(figMsRF)), ...
        figDel(isgraphics(figDel)), figMem(isgraphics(figMem))]);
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
        redraw();
    end

    function onParamChange(~, ~)
        fitOn = false;                           % a window change invalidates the fit
        % A PSTH window always covers its RF window: widen it (and show the new
        % range in its fields) when the RF window was edited past it.
        q = curParams();
        coverWin(q.visWin, vpT0, vpT1);
        coverWin(q.sacWin, spT0, spT1);
        redraw();
    end

    function coverWin(rfWin, h0, h1)
        p0 = str2double(h0.String);  p1 = str2double(h1.String);
        if isfinite(p0) && rfWin(1) < p0;  h0.String = num2str(rfWin(1));  end
        if isfinite(p1) && rfWin(2) > p1;  h1.String = num2str(rfWin(2));  end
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




    function q = curParams()
        % Read the four window fields; an unparsable field falls back to its default.
        rd = @(h0, h1, def) pickWin(str2double(h0.String), str2double(h1.String), def);
        q = struct('visWin',  rd(visT0, visT1, VIS_RF_WIN_MS), ...
                   'sacWin',  rd(sacT0, sacT1, SAC_RF_WIN_MS), ...
                   'visPsth', rd(vpT0,  vpT1,  VIS_PSTH_WIN_MS), ...
                   'sacPsth', rd(spT0,  spT1,  SAC_PSTH_WIN_MS), ...
                   'delWin',  rd(delT0, delT1, DELAY_WIN_MS), ...
                   'memWin',  rd(memT0, memT1, MEMORY_WIN_MS));
    end

    function redraw()
        q = curParams();
        lastP = q;
        r = curRow;
        U = unitResult(r, q, fitOn);

        opts = struct('showPSTH', logical(psthChk.Value), 'showRas', logical(rasChk.Value), ...
            'clr', PSTH_CLR, 'rasClr', RASTER_CLR, 'deg', deg, ...
            'vsClr', VS_CLR, 'msClr', MS_CLR, 'shadeMs', [], 'rfWinMs', []);
        ttl = @(s) sprintf('%s   Ch %d  Unit %d', s, chan(r), unit(r));
        optsV = opts;  optsV.shadeMs = [0 memTargetMs];  optsV.rfWinMs = q.visWin;
        optsS = opts;  optsS.rfWinMs = q.sacWin;
        optsVS = optsS;  optsVS.clr = VS_CLR;  optsVS.rasClr = 0.35 * VS_CLR + 0.65;
        optsMS = optsS;  optsMS.clr = MS_CLR;  optsMS.rasClr = 0.35 * MS_CLR + 0.65;
        drawMap(hV,  U.vis,  ttl('Visual RF (VS+MS, target-aligned)'), optsV, U.loc);
        drawMap(hVS, U.vsac, ttl('Saccade RF, visual saccade'), optsVS, []);
        drawMap(hMS, U.msac, ttl('Saccade RF, memory saccade'), optsMS, []);

        shade = [0 memTargetMs];
        C = getCompare(r, q);
        yMax = compareYMax(C);
        drawCompareRow(axCmp(1, :), C, 'VS', 'Visual saccade trials', VS_CLR, yMax, deg, shade);
        drawCompareRow(axCmp(2, :), C, 'MS', 'Memory saccade trials', MS_CLR, yMax, deg, shade);
        if isgraphics(figCmp)
            sgtitle(figCmp, sprintf('Ch %d  Unit %d   visual vs memory saccade', ...
                chan(r), unit(r)), 'FontSize', 13, 'FontWeight', 'bold');
        end
        Cv = getIndivCompare(r, q, isVisT, q.delWin, 'delay');
        Cm = getIndivCompare(r, q, isMem,  q.memWin, 'memory');
        yMaxI = max(compareYMax(Cv), compareYMax(Cm));
        drawCompareRow(axMsRF(1, :), Cv, 'VS', sprintf('Visual saccade, delay %g-%g ms', q.delWin), ...
            VS_CLR, yMaxI, deg, shade, q.delWin);
        drawCompareRow(axMsRF(2, :), Cm, 'MS', sprintf('Memory saccade, memory %g-%g ms', q.memWin), ...
            MS_CLR, yMaxI, deg, shade, q.memWin);
        if isgraphics(figMsRF)
            sgtitle(figMsRF, sprintf(['Ch %d  Unit %d   strongest delay (visual saccade) / ' ...
                'memory (memory saccade) activity, single measured locations'], chan(r), unit(r)), ...
                'FontSize', 13, 'FontWeight', 'bold');
        end

        % Delay / memory RF maps (target-aligned; PSTH span covers the window).
        optsD = opts;  optsD.clr = VS_CLR;  optsD.rasClr = 0.35 * VS_CLR + 0.65;
        optsD.rfWinMs = q.delWin;
        optsM = opts;  optsM.clr = MS_CLR;  optsM.rasClr = 0.35 * MS_CLR + 0.65;
        optsM.rfWinMs = q.memWin;  optsM.shadeMs = shade;  optsM.name = 'MS';
        Md = getMap(r, 'vdel', q.delWin, coverSpan(q.visPsth, q.delWin));  Md.fit = [];
        Mm = getMap(r, 'mmem', q.memWin, coverSpan(q.visPsth, q.memWin));  Mm.fit = [];
        drawMap(hDel, Md, ttl('Delay RF, visual saccade (target-aligned)'), optsD, struct('rf', Cv.rf.loc, 'opp', Cv.opp.loc));
        drawMap(hMem, Mm, ttl('Memory RF, memory saccade (target-aligned)'), optsM, struct('rf', Cm.rf.loc, 'opp', Cm.opp.loc));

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
        % memory saccade trials, saccade-aligned), 'vdel' / 'mmem' (visual /
        % memory saccade trials, target-aligned, delay / memory window).
        key = sprintf('%d|%s|%g,%g|%g,%g', r, kind, rateWin, psthWin);
        if ~isKey(mapCache, key)
            switch kind
                case 'vis';   align = 'vis';  sel = isVisT | isMem;
                case 'vsac';  align = 'sac';  sel = isVisT;
                case 'msac';  align = 'sac';  sel = isMem;
                case 'vdel';  align = 'vis';  sel = isVisT;   % delay activity
                case 'mmem';  align = 'vis';  sel = isMem;    % memory activity
            end
            M = computeMap(getTc(r), getRate(r, align, rateWin), ...
                mkRel.(align), sel, pos, psthWin, P);
            if strcmp(kind, 'vis')
                % Visual map: sector PSTHs split by trial type, drawn as two traces.
                M.grp.VS = computeSectorPSTHs(getTc(r), mkRel.vis, isVisT, trialSector, psthWin, P);
                M.grp.MS = computeSectorPSTHs(getTc(r), mkRel.vis, isMem,  trialSector, psthWin, P);
            end
            mapCache(key) = M;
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
        U.loc = getLoc(r, q, doFit);
    end

    function L = getLoc(r, q, doFit)
        % RF + opposite sector from the visual map's data (cheap: reuses the
        % cached per-trial rate and fit). doFit: RF = sector of the fit centre.
        fitSec = NaN;
        if doFit
            fitSec = fitCentreSector(getFit(r, 'vis', q.visWin, q.visPsth), P);
        end
        L = findRFSector(getRate(r, 'vis', q.visWin), trialSector, ...
            ~isnan(mkRel.vis), isVisT, isMem, P, fitSec);
    end

    function C = getCompare(r, q)
        % Visual vs memory saccade PSTH + raster in the RF and opposite sector.
        % Cheap (two sectors' trials only), so it is not cached separately.
        L = getLoc(r, q, fitOn);
        C.rf  = computeComparison(getTc(r), L.rf,  trialSector, isVisT, isMem, mkRel, q, P);
        C.opp = computeComparison(getTc(r), L.opp, trialSector, isVisT, isMem, mkRel, q, P);
    end

    function C = getIndivCompare(r, q, grpMask, win, src)
        % Trials of one type (grpMask) at the single measured location with the
        % largest mean rate in win (ms from target onset) among them, vs the
        % location opposite it (see findRFLocation). The target-aligned PSTH
        % span is widened to cover win.
        L = findRFLocation(getRate(r, 'vis', win), trialCond, LC, ~isnan(mkRel.vis) & grpMask);
        if ~isempty(L.rf);  L.rf.source = src;  L.opp.source = src;  end
        qw = q;  qw.visPsth = coverSpan(q.visPsth, win);
        C.rf  = computeComparison(getTc(r), L.rf,  trialCond, grpMask, grpMask, mkRel, qw, P);
        C.opp = computeComparison(getTc(r), L.opp, trialCond, grpMask, grpMask, mkRel, qw, P);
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


function w = coverSpan(span, win)
% span widened (never narrowed) to contain win.
    w = [min(span(1), win(1)), max(span(2), win(2))];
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
    M.gridSm = smoothGrid(gridFR, gridCnt, P.GRID_CTRS, P.SMOOTH_SIGMA, ...
        P.RF_NEAR_DEG, P.RF_EXTRAP_MAX_DEG, P.RF_EXTRAP_SIGMA);

    condRate = nan(nCond, 1);
    condRate(condCnt > 0) = condSum(condCnt > 0) ./ condCnt(condCnt > 0);
    M.cond = struct('theta', cond(:, 1), 'rho', cond(:, 2), 'x', xRep, 'y', yRep, ...
        'rate', condRate, 'n', condCnt);

    % Spatial PSTH + raster per sector (trials grouped through their condition).
    trialSec = nan(size(valid));
    trialSec(valid) = sIdxC(condId);
    SP = computeSectorPSTHs(tc, mRel, valid, trialSec, psthWin, P);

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
    M.psth = SP;
    M.psth.label = sectorLabel;
end


function SP = computeSectorPSTHs(tc, mRel, sel, trialSec, psthWin, P)
% Smoothed PSTH (mean, sem), trial count and raster for each of the N_SECTORS
% sectors, from the trials in sel with a sector and a valid marker.
    valid = sel(:) & ~isnan(trialSec(:)) & ~isnan(mRel(:));
    validIdx = find(valid);
    secV = trialSec(validIdx);
    t_edges = psthWin(1) : P.BIN_MS : psthWin(2);
    nB = numel(t_edges) - 1;
    SP = struct('t', t_edges(1:end-1) + P.BIN_MS/2, 'mean', zeros(P.N_SECTORS, nB), ...
        'sem', zeros(P.N_SECTORS, nB), 'n', zeros(P.N_SECTORS, 1), ...
        'raster', {repmat({{}}, P.N_SECTORS, 1)});
    for s = 1:P.N_SECTORS   % 24 sectors; each one's trials processed vectorized
        trIdx = validIdx(secV == s);
        R = computePSTH(tc(trIdx), mRel(trIdx), psthWin, P);
        SP.n(s) = R.n;  SP.mean(s, :) = R.mean;  SP.sem(s, :) = R.sem;
        SP.raster{s} = R.raster;
    end
end


function ms = memoryTargetDuration(cd, isMem)
% Target-on duration (ms) of the memory saccade trials, from the requested
% Target 1 visible duration: the median if it varies; NaN when unavailable.
    ms = NaN;
    if any(isMem) && ismember('Requested_target_1_visible_duration', cd.Properties.VariableNames)
        ms = median(cd.Requested_target_1_visible_duration(isMem), 'omitnan');
    end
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


function L = findRFSector(rate, trialSector, okMarker, isVisT, isMem, P, fitSec)
% RF + opposite sector. RF = fitSec when it is a sector index (the fitted RF
% centre), else the sector with the largest mean per-trial rate (visual window,
% all trials) among sectors with any trial. Opposite = the mirror sector
% (octant + 4, same band), whatever it holds.
% Each is a struct: sector, theta (octant centre), rho [min max] band, rate,
% nVS, nMS, source ('fit' / 'rate'), poly (wedge outline [x y] for the heatmap).
% L.rf = L.opp = [] when there is no trial and no fit.
    L.rf = [];  L.opp = [];
    nS = P.N_SECTORS;
    ok = okMarker & ~isnan(trialSector) & ~isnan(rate);
    sIdx = trialSector(ok);
    rSum = accumarray(sIdx, rate(ok), [nS, 1], @sum, 0);
    nAll = accumarray(sIdx, 1,        [nS, 1], @sum, 0);
    nVS  = accumarray(sIdx, double(isVisT(ok)), [nS, 1], @sum, 0);
    nMS  = accumarray(sIdx, double(isMem(ok)),  [nS, 1], @sum, 0);
    secRate = rSum ./ nAll;                      % NaN where empty
    if isfinite(fitSec)
        s = fitSec;  src = 'fit';
    elseif any(nAll > 0)
        cand = secRate;  cand(nAll == 0) = -Inf;
        [~, s] = max(cand);  src = 'rate';
    else
        return
    end

    describe = @(k) sectorInfo(k, secRate(k), nVS(k), nMS(k), P);
    L.rf = describe(s);
    L.rf.source = src;
    oct  = ceil(s / P.nRings);  ring = s - (oct - 1) * P.nRings;
    oppS = (mod(oct - 1 + 4, 8)) * P.nRings + ring;
    L.opp = describe(oppS);
    L.opp.source = src;
end


function sec = fitCentreSector(fitResult, P)
% Sector holding the fitted Gaussian centre; NaN when the fit is missing or
% implausible (same acceptance as the heatmap overlay) or the centre is at
% fixation.
    sec = NaN;
    if isempty(fitResult);  return;  end
    rf = fitResult;
    if ~(all(isfinite([rf.x0 rf.y0 rf.sx rf.sy])) && rf.sx > 0 && rf.sx < 20 && ...
            rf.sy > 0 && rf.sy < 20) || hypot(rf.x0, rf.y0) == 0
        return
    end
    sec = sectorOfTrials(mod(atan2d(rf.y0, rf.x0), 360), hypot(rf.x0, rf.y0), P.RHO_EDGES);
end


function I = sectorInfo(s, rate, nVS, nMS, P)
% Geometry + counts for sector s. The outermost band is open-ended in the data;
% its outline is drawn to the edge of the map (20 deg).
    oct  = ceil(s / P.nRings);  ring = s - (oct - 1) * P.nRings;
    th   = P.OCT_THETAS(oct);
    rho  = P.RHO_EDGES(ring:ring + 1);
    a    = linspace(th - 22.5, th + 22.5, 30);
    r1   = min(rho(2), 20);
    I = struct('sector', s, 'key', s, 'theta', th, 'rho', rho, 'rate', rate, 'nVS', nVS, 'nMS', nMS, ...
        'poly', [[rho(1) * cosd(a), r1 * cosd(fliplr(a)), rho(1) * cosd(a(1))].', ...
                 [rho(1) * sind(a), r1 * sind(fliplr(a)), rho(1) * sind(a(1))].']);
end


function [LC, trialCond] = targetConditions(pos)
% Measured target locations: unique (theta, rho) pairs (absolute tolerance, as
% in computeMap) with their mean (x, y), and each trial's location index (NaN =
% no target).
    has = ~isnan(pos.theta) & ~isnan(pos.rho);
    trialCond = nan(size(has));
    [c, ~, id] = uniquetol([pos.theta(has), pos.rho(has)], 1e-6, 'ByRows', true, 'DataScale', 1);
    trialCond(has) = id;
    nC = size(c, 1);
    LC = struct('theta', c(:, 1), 'rho', c(:, 2), ...
        'x', accumarray(id, pos.x(has), [nC, 1], @(v) mean(v, 'omitnan')), ...
        'y', accumarray(id, pos.y(has), [nC, 1], @(v) mean(v, 'omitnan')));
end


function L = findRFLocation(rate, trialCond, LC, ok)
% RF + anti-RF as single measured target locations (no pooling across angles),
% from the trials in ok. RF = the location with the largest mean per-trial
% rate. Anti-RF = the other tested location nearest the RF's mirror point
% (-x, -y); mirrorOff = its distance from that point (0 when the mirror
% location itself was tested; Inf, with key = NaN and no trials, when no other
% location was tested). Each is a struct: key (location index), theta, rho, x,
% y, rate, n, mirrorOff. L.rf = L.opp = [] when no trial is usable.
    L.rf = [];  L.opp = [];
    nC = numel(LC.theta);
    ok = ok & ~isnan(trialCond) & ~isnan(rate);
    if ~any(ok);  return;  end
    c = trialCond(ok);
    nAll = accumarray(c, 1, [nC, 1]);
    locRate = accumarray(c, rate(ok), [nC, 1]) ./ nAll;   % NaN where untested
    cand = locRate;  cand(nAll == 0) = -Inf;
    [~, k] = max(cand);
    dm = hypot(LC.x + LC.x(k), LC.y + LC.y(k));
    dm(nAll == 0) = Inf;  dm(k) = Inf;
    [dOpp, o] = min(dm);

    describe = @(j) struct('key', j, 'theta', LC.theta(j), 'rho', LC.rho(j), ...
        'x', LC.x(j), 'y', LC.y(j), 'rate', locRate(j), 'n', nAll(j), ...
        'source', 'loc', 'mirrorOff', 0);
    L.rf  = describe(k);
    L.opp = describe(o);
    L.opp.mirrorOff = dOpp;
    if isinf(dOpp);  L.opp.key = NaN;  L.opp.rate = NaN;  L.opp.n = 0;  end
end


function C = computeComparison(tc, loc, trialKey, isVisT, isMem, mkRel, q, P)
% Visual- vs memory-saccade PSTH + raster for the trials in one sector, aligned
% on visual onset (q.visPsth) and on saccade onset (q.sacPsth). loc = [] -> empty.
    C.loc = loc;
    groups = {'VS', isVisT; 'MS', isMem};
    aligns = {'vis', q.visPsth; 'sac', q.sacPsth};
    atLoc = false(size(isMem));
    if ~isempty(loc)
        atLoc = trialKey == loc.key;   % sector or measured-location index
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
        s = 'RF sector: none (no trials)';
        return
    end
    s = sprintf('RF  %s  %.1f Hz (%s)\nOpp %s  %.1f Hz', sectorStr(L.rf, deg), L.rf.rate, ...
        L.rf.source, sectorStr(L.opp, deg), L.opp.rate);
end


function s = locLabel(I, deg)
% '45°, rho 10.0°'; the anti-RF adds its offset from the exact mirror point.
    if isinf(I.mirrorOff);  s = 'none (no other location tested)';  return;  end
    s = sprintf('%.0f%s, rho %.1f%s', I.theta, deg, I.rho, deg);
    if I.mirrorOff > 0.05
        s = sprintf('%s (%.1f%s from mirror)', s, I.mirrorOff, deg);
    end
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


function ax = createCompareAxes(f, nRows)
% nRows x 2 panels (one row per trial type); column 1 = aligned on target
% onset, column 2 = aligned on saccade onset.
    ax = gobjects(nRows, 2);
    xs = [0.06 0.55];
    if nRows == 1
        ys = 0.12;  hgt = 0.66;
    else
        ys = [0.53 0.06];  hgt = 0.31;
    end
    for i = 1:nRows
        for j = 1:2
            ax(i, j) = axes('Parent', f, 'Units', 'normalized', ...
                'Position', [xs(j) ys(i) 0.42 hgt]);
        end
    end
end


function drawMap(h, M, titleStr, opts, loc)
% Heatmap + spatial PSTHs for one map. Skipped when its figure was closed.
% loc (optional) marks the RF (magenta) and anti-RF (cyan): sector outlines, or
% circles for single measured locations (findRFLocation).
    if ~isgraphics(h.HM);  return;  end
    plotHeatmap(h.HM, M, titleStr, opts.deg);
    if ~isempty(loc) && ~isempty(loc.rf)
        if isfield(loc.rf, 'mirrorOff')      % single measured locations: circles
            plot(h.HM, loc.rf.x, loc.rf.y, 'mo', 'MarkerSize', 16, 'LineWidth', 2.5);
            if isfinite(loc.opp.key)
                plot(h.HM, loc.opp.x, loc.opp.y, 'co', 'MarkerSize', 16, 'LineWidth', 2.5);
            end
        else                                 % sectors: wedge outlines
            plot(h.HM, loc.rf.poly(:, 1),  loc.rf.poly(:, 2),  'm-', 'LineWidth', 2.5);
            plot(h.HM, loc.opp.poly(:, 1), loc.opp.poly(:, 2), 'c--', 'LineWidth', 2.5);
        end
    end
    % Traces per panel: visual + memory saccade when the map carries the split
    % (visual map), else the map's single PSTH.
    if isfield(M, 'grp')
        G = {M.grp.VS, opts.vsClr, 'VS'; M.grp.MS, opts.msClr, 'MS'};
        % Colour key in the control column (free space; under the heatmap it
        % would collide with the panel titles).
        key = {sprintf('{\\color[rgb]{%g %g %g}\\bf---} visual saccade', opts.vsClr), ...
               sprintf('{\\color[rgb]{%g %g %g}\\bf---} memory saccade', opts.msClr)};
        if numel(opts.shadeMs) == 2 && all(isfinite(opts.shadeMs))
            key{end + 1} = sprintf('{\\color[rgb]{0.6 0.6 0.6}%s} memory target on, 0-%g ms', char(9632), ...
                opts.shadeMs(2));
        end
        key{end + 1} = sprintf('{\\color[rgb]{0.1 0.65 0.3}\\bf---} RF window, %g-%g ms', opts.rfWinMs);
        f = ancestor(h.HM, 'figure');
        delete(findall(f, 'Tag', 'RFPlotPsthKey'));
        annotation(f, 'textbox', [0.01 0.04 0.14 0.11], 'String', key, 'Tag', 'RFPlotPsthKey', ...
            'Interpreter', 'tex', 'FontSize', 10, 'EdgeColor', 'none', 'VerticalAlignment', 'top', ...
            'FitBoxToText', 'on');   % no wrapping: a wrap would split the TeX markup
    else
        G = {M.psth, opts.clr, ''};
        if isfield(opts, 'name');  G{3} = opts.name;  end   % 'MS': enables the target-on shade
    end
    allMax = max(cellfun(@(g) max([g.mean(:) + g.sem(:); 0]), G(:, 1)));
    if ~(allMax > 0);  allMax = 1;  end
    yl = [0, allMax * 1.1];
    for s = 1:numel(h.PS)
        tr = struct('mn', {}, 'se', {}, 'n', {}, 'raster', {}, 'clr', {}, 'name', {});
        for g = 1:size(G, 1)
            tr(g) = struct('mn', G{g, 1}.mean(s, :), 'se', G{g, 1}.sem(s, :), ...
                'n', G{g, 1}.n(s), 'raster', {G{g, 1}.raster{s}}, 'clr', G{g, 2}, ...
                'name', G{g, 3});
        end
        drawSectorPanel(h.PS(s), M.psth.t, tr, M.psth.label{s}, yl, h.showX(s), ...
            opts.showPSTH, opts.showRas, opts.rasClr, opts.shadeMs, opts.rfWinMs);
    end
end


function plotHeatmap(ax, M, titleStr, deg)
% RF firing-rate heatmap with the fixation point, presented targets, and (when a
% valid fit is present) the Gaussian ellipse + centre.
    cla(ax, 'reset');  hold(ax, 'on');
    % NaN = untested region: transparent over a gray background.
    imagesc(ax, M.gridCtrs, M.gridCtrs, M.gridSm, 'AlphaData', ~isnan(M.gridSm));
    set(ax, 'YDir', 'normal', 'Color', [0.85 0.85 0.85]);
    axis(ax, [-20 20 -20 20]);  axis(ax, 'square');
    scatter(ax, 0, 0, 30, [1 0 0], 'filled');
    if ~isempty(M.tgt_xy)
        scatter(ax, M.tgt_xy(:, 1), M.tgt_xy(:, 2), 40, 'w', 'o', 'LineWidth', 1);
    end
    colormap(ax, 'parula');
    cb = colorbar(ax, 'Location', 'eastoutside');
    cb.Label.String = 'FR (sp/s)';
    % Screen coordinates in deg, fixation at (0, 0): the map spans +-20 deg.
    % Units go on the tick labels: an axis label would collide with the PSTH
    % panel titles packed around the heatmap.
    tk = -20:10:20;
    tl = arrayfun(@(v) sprintf('%d%s', v, deg), tk, 'UniformOutput', false);
    set(ax, 'XTick', tk, 'YTick', tk, 'XTickLabel', tl, 'YTickLabel', tl, ...
        'TickDir', 'out', 'FontSize', 8);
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


function drawCompareRow(ax, C, grp, rowStr, clr, yMax, deg, shadeMs, winMs)
% One row: trials of type grp ('VS' / 'MS'), RF sector (colour clr) vs
% anti-RF sector (gray) overlaid, PSTH (mean +- SEM) with their rasters
% stacked above, for both alignments. shadeMs: memory target-on span, shaded
% on the target-aligned panel of a memory saccade row with trials.
    if ~all(isgraphics(ax));  return;  end
    if nargin < 9;  winMs = [];  end   % selection window, green bar on the target-aligned panel
    if isempty(C.rf.loc)
        locStr = 'no trials';
    else
        srcStr = struct('fit', 'RF fit centre', 'rate', 'peak firing rate', ...
            'delay', 'strongest delay activity', 'memory', 'strongest memory activity');
        if isfield(C.rf.loc, 'mirrorOff')   % single measured locations
            locStr = sprintf('RF %s, %.1f Hz  |  anti-RF %s   (RF = %s)', locLabel(C.rf.loc, deg), ...
                C.rf.loc.rate, locLabel(C.opp.loc, deg), srcStr.(C.rf.loc.source));
        else
            locStr = sprintf('RF %s  |  anti-RF %s   (RF from %s)', sectorStr(C.rf.loc, deg), ...
                sectorStr(C.opp.loc, deg), srcStr.(C.rf.loc.source));
        end
    end
    names = {'vis', 'Aligned on target onset (ms)'; 'sac', 'Aligned on saccade onset (ms)'};
    gray = [0.55 0.55 0.55];
    for a = 1:2
        RF  = C.rf.(names{a, 1}).(grp);
        Opp = C.opp.(names{a, 1}).(grp);
        doShade = a == 1 && strcmp(grp, 'MS') && RF.n + Opp.n > 0;
        drawComparePanel(ax(a), {RF, clr, 'RF'; Opp, gray, 'anti-RF'}, yMax, names{a, 2}, ...
            ternary(doShade, shadeMs, []), ternary(a == 1, winMs, []));
    end
    text(ax(1), 0, 1.2, sprintf('%s   %s', rowStr, locStr), 'Units', 'normalized', ...
        'FontSize', 11, 'FontWeight', 'bold', 'HorizontalAlignment', 'left', ...
        'VerticalAlignment', 'bottom');
end


function drawComparePanel(ax, G, yMax, xLabelStr, shadeMs, winMs)
% PSTHs in [0, yMax] with a raster band above. G: rows {R, colour, name}, R a
% computePSTH result; raster rows stacked with G(1) on top, one tick row per
% trial; legend in G order. shadeMs: gray span over the panel ([] = none).
% winMs (optional): the window the location was chosen in, a green bar.
    if nargin < 6;  winMs = [];  end
    cla(ax, 'reset');  hold(ax, 'on');
    t = G{1, 1}.t;
    rasH  = yMax * 0.9;                 % raster band height
    base  = yMax * 1.05;                % raster band bottom
    if numel(shadeMs) == 2 && all(isfinite(shadeMs))
        patch(ax, shadeMs([1 2 2 1]), [0 0 1 1] * (base + rasH), [0.5 0.5 0.5], ...
            'FaceAlpha', 0.12, 'EdgeColor', 'none');
    end
    ns    = cellfun(@(R) R.n, G(:, 1));
    rowH  = rasH / max(sum(ns), 1);
    off   = flipud(cumsum(flipud([ns(2:end); 0])));   % rows below each group
    for g = 1:size(G, 1)
        R = G{g, 1};
        if R.n == 0;  continue;  end
        lens = cellfun(@numel, R.raster);
        x = [R.raster{:}];
        if isempty(x);  continue;  end
        rowOf = repelem((1:R.n) + off(g), lens);
        y0 = base + (rowOf - 1) * rowH;
        plot(ax, [x; x; nan(size(x))], [y0 + 0.1*rowH; y0 + 0.9*rowH; nan(size(x))], ...
            '-', 'Color', G{g, 2}, 'LineWidth', 0.6);
    end
    hv = gobjects(0);  lg = {};
    for g = size(G, 1):-1:1              % first group drawn last (on top)
        R = G{g, 1};
        if R.n == 0;  continue;  end
        fill(ax, [t, fliplr(t)], [R.mean + R.sem, fliplr(R.mean - R.sem)], G{g, 2}, ...
            'FaceAlpha', 0.2, 'EdgeColor', 'none');
        hv = [plot(ax, t, R.mean, 'Color', G{g, 2}, 'LineWidth', 1.8), hv]; %#ok<AGROW>
        lg = [{sprintf('%s (n=%d)', G{g, 3}, R.n)}, lg]; %#ok<AGROW>
    end
    plot(ax, [0 0], [0, base + rasH], '--', 'Color', [0.5 0.5 0.5], 'LineWidth', 0.8);
    plot(ax, [t(1) - 5, t(end) + 5], [1 1] * yMax * 1.02, '-', 'Color', [0.85 0.85 0.85]);
    if numel(winMs) == 2
        plot(ax, winMs, [1 1] * yMax * 0.015, '-', 'Color', [0.1 0.65 0.3], 'LineWidth', 4);
    end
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


function drawSectorPanel(ax, t_c, tr, label, yl, showX, showPSTH, showRaster, rasterClr, shadeMs, rfWinMs)
% One spatial-PSTH panel. tr: one entry per trace (mn, se, n, raster, clr, name).
% Optional shaded span shadeMs ([] = none; drawn only when a trace named 'MS'
% has trials), RF window rfWinMs as a green bar on the x-axis (the window the
% heatmap averages), optional raster behind (one trace: rasterClr; several:
% each trace's own colour, rows stacked in trace order), mean +- SEM per trace,
% zero line, sector label + trial counts.
    cla(ax, 'reset');  hold(ax, 'on');

    % The shade marks the memory target-on period: only where memory trials are.
    hasMS = any(strcmp({tr.name}, 'MS') & [tr.n] > 0);
    if hasMS && numel(shadeMs) == 2 && all(isfinite(shadeMs))
        patch(ax, shadeMs([1 2 2 1]), yl([1 1 2 2]), [0.5 0.5 0.5], ...
            'FaceAlpha', 0.12, 'EdgeColor', 'none');
    end

    if showRaster
        nT = sum([tr.n]);  row0 = 0;
        for g = 1:numel(tr)
            rc = tr(g).raster;
            if isempty(rc);  continue;  end
            x = [rc{:}];
            if ~isempty(x)
                yc = repelem(yl(2) * (row0 + (1:numel(rc)) - 0.5) / nT, cellfun(@numel, rc));
                h = yl(2) / nT;
                c = ternary(numel(tr) == 1, rasterClr, 0.35 * tr(g).clr + 0.65);
                plot(ax, [x; x; nan(size(x))], [yc - h*0.45; yc + h*0.45; nan(size(x))], ...
                    '-', 'Color', c, 'LineWidth', 0.5);
            end
            row0 = row0 + numel(rc);
        end
    end

    if showPSTH
        for g = 1:numel(tr)
            if tr(g).n == 0;  continue;  end
            fill(ax, [t_c, fliplr(t_c)], [tr(g).mn + tr(g).se, fliplr(tr(g).mn - tr(g).se)], ...
                tr(g).clr, 'FaceAlpha', 0.2, 'EdgeColor', 'none');
            plot(ax, t_c, tr(g).mn, 'Color', tr(g).clr, 'LineWidth', 1.2);
        end
    end
    plot(ax, [0 0], yl, '--', 'Color', [0.6 0.6 0.6], 'LineWidth', 0.8);
    if numel(rfWinMs) == 2
        plot(ax, rfWinMs, [1 1] * yl(2) * 0.015, '-', 'Color', [0.1 0.65 0.3], 'LineWidth', 3);
    end

    xlim(ax, [t_c(1), t_c(end)]);
    ylim(ax, yl);
    if numel(tr) == 1
        nStr = sprintf('n=%d', tr.n);
    else
        nStr = strjoin(arrayfun(@(g) sprintf('%s %d', g.name, g.n), tr, 'UniformOutput', false), ' / ');
    end
    title(ax, sprintf('%s  %s', label, nStr), 'FontSize', 8, 'FontWeight', 'bold');
    set(ax, 'TickDir', 'out', 'FontSize', 6, 'Box', 'on', 'Layer', 'top');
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


function gridSm = smoothGrid(gridFR, gridCnt, GRID_CTRS, SMOOTH_SIGMA, NEAR_DEG, MAX_DEG, EXT_SIGMA)
% Smoothed RF map.
%  - Inside the TESTED region (convex hull of the tested cells plus every cell
%    within NEAR_DEG of one): natural-neighbour interpolation over every tested
%    cell (nearest in the fringe).
%  - Outside it, up to MAX_DEG from the nearest tested cell: a weighted mean of
%    ALL tested cells, weight = trial count x Gaussian(distance, EXT_SIGMA), so
%    a 1-trial cell counts less than a well-sampled one and a far cell counts
%    little -- no single cell paints the untested area.
%  - Farther than MAX_DEG from every tested cell: NaN (not shown).
% Then NaN-aware normalized Gaussian smoothing over the cells with a value.
    has = ~isnan(gridFR);
    gridSm = nan(size(gridFR));
    if ~any(has(:));  return;  end
    [gxm, gym] = meshgrid(GRID_CTRS, GRID_CTRS);
    px = gxm(has);  py = gym(has);  pv = double(gridFR(has));  pn = double(gridCnt(has));
    areal = numel(px) >= 3 && rank([px - mean(px), py - mean(py)]) == 2;

    % Tested region: hull (when the points span an area) + near-a-target fringe.
    [dAll, idxAll] = bwdist(has);                % 1 deg grid: cell steps = deg
    region = dAll <= NEAR_DEG;
    V = double(gridFR(idxAll));                  % nearest tested cell (fringe)
    if areal
        k = convhull(px, py);
        inHull = inpolygon(gxm, gym, px(k), py(k));
        region = region | inHull;
        F = scatteredInterpolant(px, py, pv, 'natural', 'none');
        Vin = F(gxm, gym);
        V(inHull & ~isnan(Vin)) = Vin(inHull & ~isnan(Vin));
    end

    % Bounded, trial-weighted extrapolation (cells x tested-cells weights).
    ext = ~region & dAll <= MAX_DEG;
    if any(ext(:))
        d2 = (gxm(ext) - px.').^2 + (gym(ext) - py.').^2;
        w  = pn.' .* exp(-d2 / (2 * EXT_SIGMA^2));
        V(ext) = (w * pv) ./ sum(w, 2);
    end

    shown = region | ext;
    V(~shown) = 0;
    num = imgaussfilt(V, SMOOTH_SIGMA);
    den = imgaussfilt(double(shown), SMOOTH_SIGMA);
    gridSm(shown) = num(shown) ./ den(shown);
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
