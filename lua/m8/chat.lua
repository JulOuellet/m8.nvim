local api = vim.api
local history = require("m8.history")
local context = require("m8.context")
local ui = require("m8.ui")
local panel = require("m8.panel")
local M = {}
local view

local function close()
	local old = view
	view = nil
	if old and api.nvim_win_is_valid(old.win) then
		api.nvim_win_close(old.win, true)
	end
end

-- A follow-up belongs to the same editor window and project. Read live
-- contents when asking, even if the source changed while reading the split.
function M.source()
	if not view then
		return true
	end
	local old = view
	local focused = api.nvim_get_current_win() == old.win
	close()
	if not focused then
		return true
	end
	if not api.nvim_win_is_valid(old.source) or api.nvim_win_get_buf(old.source) ~= old.buf then
		ui.notice("Return to the source buffer first", true)
		return false
	end
	api.nvim_set_current_win(old.source)
	if history.current(api.nvim_buf_get_name(old.buf)) ~= old.project then
		ui.notice("Project changed. Ask again", true)
		return false
	end
	local here = context.position()
	local origin = old.origin
	if origin and here.tick == origin.tick and here.row == origin.row and here.col == old.anchor_col then
		return true, origin
	end
	return true
end

local function dismiss()
	local ok, origin = M.source()
	if ok and origin and origin.insert then
		vim.cmd.startinsert({ bang = origin.col == #api.nvim_get_current_line() })
	end
end

local function transcript(project)
	local lines = {}
	local last = 1
	for _, t in ipairs(project.turns) do
		last = #lines + 1
		table.insert(lines, "## You" .. (t.file and " · " .. t.file or ""))
		vim.list_extend(lines, vim.split(t.instruction, "\n", { plain = true }))
		table.insert(lines, "")
		table.insert(lines, "## " .. t.provider .. (t.outcome and " · " .. t.outcome or ""))
		vim.list_extend(lines, vim.split(t.answer or t.edit, "\n", { plain = true }))
		table.insert(lines, "")
	end
	if #lines == 0 then
		lines = { "No conversation yet. Press Enter to ask." }
	end
	return lines, last
end

local function display(project, title, lines, split, origin)
	close()
	local source = context.position()
	local buf = api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].undolevels = -1
	vim.bo[buf].modeline = false
	vim.b[buf].m8_disable = true
	api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
	local width = math.max(1, math.min(74, vim.o.columns - 4))
	local height = math.max(1, math.min(math.floor(vim.o.lines * 0.55), #lines + 3))
	local opts = split
			and {
				split = "right",
				win = source.win,
				width = math.min(70, math.floor(api.nvim_win_get_width(0) * 0.43)),
			}
		or {
			relative = "editor",
			border = "rounded",
			title = " " .. title .. " ",
			footer = " Enter to follow up · Esc to close ",
			footer_pos = "right",
			row = math.floor((vim.o.lines - height - 2) / 2),
			col = math.floor((vim.o.columns - width - 2) / 2),
			width = width,
			height = height,
		}
	opts.style = "minimal"
	opts.noautocmd = true
	if context.insert() then
		vim.cmd.stopinsert()
	end
	local ok, win = pcall(api.nvim_open_win, buf, true, opts)
	if not ok then
		api.nvim_buf_delete(buf, { force = true })
		return ui.notice("Cannot open the conversation window", true)
	end
	if origin then
		api.nvim_win_set_cursor(source.win, { origin.row + 1, origin.col })
	end
	view = {
		win = win,
		buf = source.buf,
		chat = buf,
		source = source.win,
		project = project,
		split = split,
		origin = origin,
		anchor_col = api.nvim_win_get_cursor(source.win)[2],
	}
	vim.wo[win].wrap = true
	vim.wo[win].linebreak = true
	vim.wo[win].foldenable = false
	vim.bo[buf].filetype = "markdown"
	if split then
		panel.attach(view, dismiss, transcript)
		view.render()
	else
		local opts = { buffer = buf, nowait = true, silent = true }
		vim.keymap.set("n", "q", dismiss, opts)
		vim.keymap.set("n", "<Esc>", dismiss, opts)
		vim.keymap.set("n", "<CR>", function()
			require("m8").ask()
		end, opts)
	end
	api.nvim_create_autocmd("BufWipeout", {
		buffer = buf,
		once = true,
		callback = function()
			if view and view.win == win then
				view = nil
			end
		end,
	})
	if not split then
		api.nvim_create_autocmd("WinLeave", {
			buffer = buf,
			once = true,
			callback = function()
				vim.schedule(function()
					if view and view.win == win then
						close()
					end
				end)
			end,
		})
	end
end

function M.has_panel()
	return view
		and view.split
		and api.nvim_win_is_valid(view.win)
		and api.nvim_win_get_tabpage(view.win) == api.nvim_get_current_tabpage()
end

function M.refresh(project)
	if M.has_panel() and view.project == project and not view.draft then
		view.render()
	end
end

function M.answer(project, origin)
	if M.has_panel() and view.project == project then
		view.render()
		return
	end
	display(project, "Conversation", {}, true, origin)
end

function M.compose(kind, submit)
	if api.nvim_get_current_win() ~= view.win then
		local source = context.position()
		if not context.allowed(source.buf) then
			return ui.notice("Buffer excluded or not editable", true)
		end
		view.project = history.current(source.path)
		view.source, view.buf = source.win, source.buf
		view.origin = { row = source.row, col = source.col, insert = context.insert(), tick = source.tick }
		view.anchor_col = source.col
		view.render()
	end
	if
		not api.nvim_win_is_valid(view.source)
		or api.nvim_win_get_buf(view.source) ~= view.buf
		or history.current(api.nvim_buf_get_name(view.buf)) ~= view.project
	then
		return ui.notice("Ask from the source buffer to reconnect", true)
	end
	if not context.allowed(view.buf) then
		return ui.notice("Buffer excluded or not editable", true)
	end
	local here = context.position(view.source)
	if
		not view.origin
		or here.tick ~= view.origin.tick
		or here.row ~= view.origin.row
		or here.col ~= view.anchor_col
	then
		view.origin = { row = here.row, col = here.col, tick = here.tick, insert = false }
		view.anchor_col = here.col
	end
	panel.compose(view, kind, submit)
end

function M.toggle()
	if view and view.split then
		return dismiss()
	end
	local ok, origin = M.source()
	if not ok then
		return
	end
	local project = history.current(api.nvim_buf_get_name(0))
	if not origin then
		local pos = context.position()
		origin = { insert = context.insert(), row = pos.row, col = pos.col, tick = pos.tick }
	end
	display(project, "Conversation", {}, true, origin)
end

function M.inspect()
	if not M.source() then
		return
	end
	local pos = context.position()
	if not context.allowed(pos.buf) then
		return ui.notice("Buffer excluded or not editable", true)
	end
	local input, err = context.capture(pos)
	if not input then
		return ui.notice(err, true)
	end
	local project = history.current(pos.path)
	history.attach(project, input, pos.path)
	local name, model = require("m8.state").route("ask")
	if model == nil then
		model = require("m8.providers").registry[name].model
	end
	local lines = {
		"# Ask context · " .. name .. " · " .. (model or "CLI default"),
		"",
		"## Current source · " .. (input.file or "unnamed"),
		"",
	}
	vim.list_extend(lines, vim.split(input.prefix .. "▏" .. input.suffix, "\n", { plain = true }))
	if input.project_notes then
		vim.list_extend(lines, { "", "## Saved project notes" })
		vim.list_extend(lines, vim.split(input.project_notes, "\n", { plain = true }))
	end
	if input.history then
		vim.list_extend(lines, { "", "## Recent turns" })
		local recent = transcript({ turns = input.history })
		vim.list_extend(lines, recent)
	end
	display(project, "m8 · Context", lines)
end
return M
