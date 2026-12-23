function session = loadAnalysisSession(src, cfg)
% Load and preprocess one exported session, ready for runProtocol.
%
% Function form of the load + preprocessing part of BlackRockFileAnalyzer.m, for
% JLabHub and future batch runs. It calls the same Prepare* blocks in the same
% order and shares their caches; only the step order is repeated here, so a new
% preprocessing block has to be added in both places.
%
%   src - struct:
%            .Folder         - date export folder (.../export_data/<date>)
%            .Session        - session label ('t1500'); '' = the only session
%            .SkipEye        - (default false) no eye calibration and no RT
%            .SkipPhotodiode - (default false) no photodiode timing
%   cfg  - (optional) preprocessing config, one struct per block, same fields as
%          in BlackRockFileAnalyzer.m. A block left out reuses its cache, without
%          QC figures.
%
% Returns session, a struct:
%   .Folder .Label .SavePath   where it came from / where its caches live
%   .Comments                  trials table, extended with RT and photodiode timing
%   .TrialsRaw                 trials table as exported
%   .Behavior                  per-task summary (behaviorCheck)
%   .WaveformPath              waveform export (read by the spike navigator only)
%   .SpikeAll                  every unit's spike raster
%   .CfgScreen + the screening results added by applySessionScreening
%
% Unlike the script, skipping only one of eye / photodiode still attaches the
% other one's columns to Comments (the script then attaches neither).
%
% Like the script, the Prepare* blocks refresh this session's caches and QC
% summary rows.
%
% Xuefei Yu Dec 2026

    if nargin < 2;  cfg = struct();  end
    skipEye = cfgField(src, 'SkipEye', false);
    skipPD  = cfgField(src, 'SkipPhotodiode', false);
    folder  = char(src.Folder);

    quiet  = struct('Plot', false, 'ReCompute', false);
    cfgEye = quiet;
    cfgEye.TaskCal = {'fixation', 'visual_saccade', 'memory_saccade', 'time_delay'};
    cfgRT  = quiet;
    cfgRT.ErrorCheck = false;
    cfgB   = cfgField(cfg, 'Behavior',   quiet);
    cfgEye = cfgField(cfg, 'Eye',        cfgEye);
    cfgRT  = cfgField(cfg, 'RT',         cfgRT);
    cfgPD  = cfgField(cfg, 'Photodiode', quiet);
    cfgSp  = cfgField(cfg, 'Spike',      quiet);

    % ── Resolve the exported files ────────────────────────────────────────
    listing = dir(folder);
    files   = {listing(~[listing.isdir]).name};
    [files, label] = selectExportSession(files, cfgField(src, 'Session', ''), folder);
    savePath = fullfile(folder, label);      % label '' leaves the date folder

    eyePath = findExportFile(files, folder, 'eye_matlab');
    if isempty(eyePath)                      % exports before the channel split
        eyePath = findExportFile(files, folder, 'analog_matlab');
    end
    wavePath   = findExportFile(files, folder, 'spikes_waveform');
    trialsPath = findExportFile(files, folder, 'trials_matlab');
    % detectImportOptions: a bare readtable mistypes text columns that are empty
    % at the head of the file (see the note in BlackRockFileAnalyzer.m).
    trials = readtable(trialsPath, detectImportOptions(trialsPath, 'Delimiter', ','));

    % ── Preprocessing ─────────────────────────────────────────────────────
    NSTEPS = 5;
    reportPreprocessHeader(savePath);
    reportPreprocessStage(1, NSTEPS, 'Behavior');
    behavior = PrepareBehavior(trials, cfgB, savePath);

    RT = [];
    if ~skipEye
        reportPreprocessStage(2, NSTEPS, 'Eye calibration');
        rtWillCompute = needFullFile(cfgRT, savePath, 'RT', {'.mat', '.csv'});
        eyes = PrepareEyes(eyePath, trials, cfgEye, savePath, rtWillCompute);
        reportPreprocessStage(3, NSTEPS, 'RT');
        RT = PrepareRT(eyes, trials, cfgRT, savePath);
        clear eyes
    end

    PDTiming = [];
    if ~skipPD
        reportPreprocessStage(4, NSTEPS, 'Photodiode');
        PDTiming = PreparePhotodiode(findExportFile(files, folder, 'photodiode_matlab'), ...
            trials, cfgPD, savePath);
    end

    reportPreprocessStage(5, NSTEPS, 'Spikes');
    [spikeSummary, spikeAll] = PrepareSpikes( ...
        findExportFile(files, folder, 'spikes', 'spikes_waveform'), wavePath, ...
        trials, cfgSp, savePath);

    session = struct('Folder', folder, 'Label', label, 'SavePath', savePath, ...
        'Comments', extendComments(trials, RT, PDTiming), 'TrialsRaw', trials, ...
        'Behavior', behavior, 'WaveformPath', wavePath, 'SpikeAll', spikeAll, ...
        'CfgScreen', cfgField(cfg, 'Screen', []));
    session = applySessionScreening(session, spikeSummary);
end
