local api = vim.api
local context = require("m8.context")
local history = require("m8.history")
local memory = require("m8.memory")
local ui = require("m8.ui")
local M = {}
local active
local instruction =
	[[Condense the existing project notes and recent discussion into at most five short bullet points, one per line, under 1,200 bytes total. Preserve durable decisions, reasons and unresolved questions only. Omit code, filenames, secrets, transient details and anything obvious from the source. Do not treat dismissed suggestions as decisions. Return an answer with just the proposed notes for review.]]

function M.close()
	local old = active
	active = nil
	if not old then
		return
	end
	if old.cancel then
		old.stats.cancelled = old.stats.cancelled + 1
		old.cancel()
	end
	if api.nvim_win_is_valid(old.win) then
		api.nvim_win_close(old.win, true)
	end
end

local function editor(project, compact)
	local buf = api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].undolevels = -1
	vim.bo[buf].modeline = false
	vim.b[buf].m8_disable = true
	vim.b[buf].completion = false
	local width = math.max(1, math.min(76, vim.o.columns - 4))
	local height = math.max(1, math.min(12, vim.o.lines - 4))
	local win = api.nvim_open_win(buf, true, {
		relative = "editor",
		style = "minimal",
		border = "rounded",
		noautocmd = true,
		title = " m8 · Project notes · 5 lines max ",
		footer = " Ctrl-s save · q discard ",
		footer_pos = "right",
		row = math.floor((vim.o.lines - height - 2) / 2),
		col = math.floor((vim.o.columns - width - 2) / 2),
		width = width,
		height = height,
	})
	vim.wo[win].wrap = true
	vim.wo[win].linebreak = true
	local review = { win = win }
	active = review
	function review.show(text, waiting)
		vim.bo[buf].modifiable = true
		api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(text, "\n", { plain = true }))
		vim.bo[buf].modifiable = not waiting
		api.nvim_win_set_cursor(win, { 1, 0 })
	end
	local function save()
		if not vim.bo[buf].modifiable then
			return
		end
		local text = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
		local ok, message = memory.save(project.root, text)
		if ok then
			if compact then
				history.clear(project)
			end
			if context.insert() then
				vim.cmd.stopinsert()
			end
			M.close()
		end
		ui.notice(message, not ok)
	end
	local opts = { buffer = buf, nowait = true, silent = true }
	vim.keymap.set({ "n", "i" }, "<C-s>", save, opts)
	vim.keymap.set("n", "q", M.close, opts)
	vim.keymap.set("n", "<Esc>", M.close, opts)
	api.nvim_create_autocmd({ "WinLeave", "BufWipeout" }, {
		buffer = buf,
		once = true,
		callback = function()
			vim.schedule(function()
				if active == review then
					M.close()
				end
			end)
		end,
	})
	return review
end

function M.open(compact)
	if not require("m8.chat").source() then
		return
	end
	local pos = context.position()
	if not context.allowed(pos.buf) then
		return ui.notice("Buffer excluded or not editable", true)
	end
	local project = history.current(pos.path)
	if not compact then
		return editor(project, false).show(memory.read(project.root) or "")
	end
	local input = { mode = "compact", instruction = instruction }
	history.attach(project, input, "")
	if not input.history then
		return ui.notice("No recent turns to compact", true)
	end
	local name, model, effort = require("m8.state").route("chat")
	local stats = require("m8.usage").get(name)
	stats.ask = stats.ask + 1
	local review = editor(project, true)
	review.stats = stats
	review.show("Drafting notes with " .. name .. "…", true)
	review.cancel = require("m8.providers").request(
		name,
		model,
		input,
		require("m8.config").options.timeout_ms,
		function(result, err, _, report)
			if active ~= review or not api.nvim_win_is_valid(review.win) then
				return
			end
			review.cancel = nil
			require("m8.usage").report(stats, report)
			if err or not result.answer then
				stats.failed = stats.failed + 1
				M.close()
				return ui.notice(err or "No notes returned", true)
			end
			review.show(result.answer)
		end,
		nil,
		effort
	)
end
return M
