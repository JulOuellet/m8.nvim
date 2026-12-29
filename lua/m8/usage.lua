-- Session totals only. Never retain source, prompts or individual responses.
local M = {}
local totals = {}

function M.get(name)
	if not totals[name] then
		totals[name] = {
			manual = 0,
			auto = 0,
			ask = 0,
			cancelled = 0,
			failed = 0,
			shown = 0,
			accepted = 0,
			cached = 0,
			elapsed = 0,
		}
	end
	return totals[name]
end

local function append_column(lines, name)
	local s = M.get(name)
	local requests = s.manual + s.auto + s.ask
	local fresh = s.shown - s.cached
	local index = 0
	local function row(label, value)
		index = index + 1
		local left = lines[index] or (" %-19s"):format(label)
		lines[index] = left .. ("%14s"):format(value or "-")
	end
	row("This session", name)
	row("Requests", requests)
	row("  Automatic", s.auto)
	row("  Manual", s.manual)
	row("  Ask", s.ask)
	row("Cancelled", s.cancelled)
	row("Failed", s.failed)
	row("Previews", s.shown)
	row("  From cache", s.cached)
	row("Accepted", s.accepted)
	row("Acceptance", s.shown > 0 and ("%.0f%%"):format(100 * s.accepted / s.shown))
	row("Mean preview time", fresh > 0 and ("%.0f ms"):format(s.elapsed / fresh))
end

function M.open()
	local lines = {}
	for _, name in ipairs(require("m8.providers").names) do
		append_column(lines, name)
	end
	local api = vim.api
	local buf = api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
	local width = math.max(1, math.min(vim.o.columns - 2, vim.fn.max(vim.tbl_map(vim.fn.strdisplaywidth, lines)) + 1))
	local height = math.max(1, math.min(#lines, vim.o.lines - 4))
	local win = api.nvim_open_win(buf, true, {
		relative = "editor",
		style = "minimal",
		border = "rounded",
		title = " m8 usage ",
		footer = " q / Esc to close ",
		footer_pos = "right",
		width = width,
		height = height,
		row = math.floor((vim.o.lines - height - 2) / 2),
		col = math.floor((vim.o.columns - width - 2) / 2),
		noautocmd = true,
	})
	local ns = api.nvim_create_namespace("m8.usage")
	api.nvim_buf_set_extmark(buf, ns, 0, 0, { line_hl_group = "Title" })
	local function close()
		if api.nvim_win_is_valid(win) then
			api.nvim_win_close(win, true)
		end
	end
	for _, key in ipairs({ "q", "<Esc>" }) do
		vim.keymap.set("n", key, close, { buffer = buf, nowait = true })
	end
end

return M
