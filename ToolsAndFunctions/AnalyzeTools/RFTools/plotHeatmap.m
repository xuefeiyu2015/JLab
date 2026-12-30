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
