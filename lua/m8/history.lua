-- One conversation per canonical project root. Retain completed turns only,
-- never the source snapshot. Each request reads the buffer again.
local M = {}
local projects = {}
local function root(path)
	local dir = path == "" and vim.fn.getcwd() or vim.fs.dirname(vim.uv.fs_realpath(path) or path)
	local project = vim.fs.root(dir, ".git")
	-- Worktrees use a .git file. Empty placeholder directories must not
	-- group unrelated files (for example, in a shared temporary directory).
	if project then
		local marker = project .. "/.git"
		local stat = vim.uv.fs_stat(marker)
		if not stat or (stat.type == "directory" and not vim.uv.fs_stat(marker .. "/HEAD")) then
			project = nil
		end
	end
	project = project or dir
	return vim.uv.fs_realpath(project) or vim.fs.normalize(project)
end

function M.current(path)
	local key = root(path)
	if not projects[key] then
		projects[key] = { root = key, turns = {} }
	end
	return projects[key]
end

function M.clear(project)
	project.turns = {}
end

function M.record(project, turn)
	local turns = project.turns
	turns[#turns + 1] = turn
	if #turns > 50 then
		table.remove(turns, 1)
	end
end

-- Budget whole exchanges, newest first. Serialize in chronological order.
function M.attach(project, input, path)
	input.project_notes = require("m8.memory").read(project.root)
	local remaining = require("m8.config").options.history_bytes - 2
	local recent = {}
	for i = #project.turns, 1, -1 do
		local turn = project.turns[i]
		remaining = remaining - #vim.json.encode(turn) - (#recent > 0 and 1 or 0)
		if remaining < 0 then
			break
		end
		table.insert(recent, 1, turn)
	end
	if #recent > 0 then
		input.history = recent
	end
	if path ~= "" then
		input.file = vim.fs.relpath(project.root, vim.uv.fs_realpath(path) or path) or vim.fs.basename(path)
	end
end
return M
