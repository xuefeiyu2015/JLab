function P = listProtocols(registry, tasks, scope)
% Registry entries that can run on the selected tasks.
%
%   registry - struct array from ProtocolRegistry.
%   tasks    - selected task names (cellstr / string array).
%   scope    - (optional, default 'session') entry scope to list.
%
% An entry with Tasks = {} accepts any non-empty selection. Extra selected tasks
% never hide an entry: runProtocol scopes the data to the entry's own tasks.
%
% Xuefei Yu Dec 2026

    if nargin < 3 || isempty(scope);  scope = 'session';  end
    tasks = cellstr(tasks);

    P = registry(strcmp({registry.Scope}, scope));
    P = P(arrayfun(@accepts, P));

    function tf = accepts(e)
        hit = ismember(e.Tasks, tasks);
        if isempty(e.Tasks)
            tf = ~isempty(tasks);
        elseif strcmp(e.Match, 'all')
            tf = all(hit);
        else
            tf = any(hit);
        end
    end
end
