-- The transcript and the editable prompt share a single window and buffer.
-- Neovim's prompt buffer protects earlier messages while editing the last line.
local api = vim.api
local context = require("m8.context")
local ui = require("m8.ui")
local M = {}
local prefix = "› "

local function render(view, lines, row)
	local buf = view.chat
	vim.bo[buf].modifiable = true
	api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
	vim.wo[view.win].winbar = " m8 · Enter to ask · q to close "
	api.nvim_win_set_cursor(view.win, { row, 0 })
	api.nvim_win_call(view.win, function()
		vim.cmd("normal! zt")
	end)
end

function M.attach(view, dismiss, transcript)
	function view.render(text, status)
		local lines, row = transcript(view.project)
		if text then
			if #view.project.turns == 0 then
				lines = {}
			end
			row = #lines + 1
			table.insert(lines, "## You")
			vim.list_extend(lines, vim.split(text, "\n", { plain = true }))
			table.insert(lines, "")
			table.insert(lines, status)
		end
		render(view, lines, row)
	end
	local buf = view.chat
	vim.bo[buf].buftype = "prompt"
	vim.b[buf].completion = false
	vim.fn.prompt_setprompt(buf, prefix)
	local opts = { buffer = buf, nowait = true, silent = true }
	for _, key in ipairs({ "<CR>", "i", "a", "A" }) do
		vim.keymap.set("n", key, function()
			require("m8").ask()
		end, opts)
	end
	for _, key in ipairs({ "<Esc>", "q" }) do
		vim.keymap.set("n", key, dismiss, opts)
	end
	local function finish(send)
		local draft = view.draft
		if not draft then
			return
		end
		view.draft = nil
		local lines = api.nvim_buf_get_lines(buf, draft.first, -1, false)
		local text = vim.trim(table.concat(lines, "\n"):sub(#prefix + 1))
		vim.cmd.stopinsert()
		-- Let InsertLeave finish before starting a request. It normally
		-- cancels work when the user starts navigating the source.
		vim.schedule(function()
			if not api.nvim_buf_is_valid(buf) or not api.nvim_win_is_valid(view.win) then
				return
			end
			if send and text ~= "" then
				if not draft.valid() then
					view.render()
					return ui.notice("Source changed. Ask again", true)
				end
				if not draft.submit(text, view.origin, draft) then
					draft.clear()
				end
			else
				view.render()
			end
		end)
	end
	vim.keymap.set("i", "<CR>", function()
		finish(true)
	end, opts)
	for _, key in ipairs({ "<Esc>", "<C-c>" }) do
		vim.keymap.set("i", key, function()
			finish(false)
		end, opts)
	end
	api.nvim_create_autocmd("WinLeave", {
		buffer = buf,
		callback = function()
			if view.draft then
				finish(false)
			end
		end,
	})
end

function M.compose(view, kind, submit)
	if view.draft then
		return
	end
	api.nvim_set_current_win(view.win)
	local snapshot = context.position(view.source)
	local pos = vim.deepcopy(snapshot)
	pos.col = context.insertion(pos, view.origin)
	local buf = view.chat
	local draft = { pos = pos, submit = submit, first = api.nvim_buf_line_count(buf) }
	view.draft = draft
	function draft.valid()
		return api.nvim_get_current_win() == view.win
			and api.nvim_win_is_valid(view.source)
			and vim.deep_equal(context.position(view.source), snapshot)
			and context.allowed(snapshot.buf)
	end
	function draft.wait(text, name)
		view.render(text, name .. " …")
	end
	function draft.clear()
		if api.nvim_win_is_valid(view.win) and api.nvim_buf_is_valid(buf) then
			view.render()
		end
	end
	function draft.edit(text)
		view.render(text, "Review the edit in the source window.")
		api.nvim_set_current_win(pos.win)
		api.nvim_win_set_cursor(pos.win, { pos.row + 1, pos.col })
		vim.cmd.startinsert({ bang = pos.col == #api.nvim_get_current_line() })
	end
	vim.bo[buf].modifiable = true
	vim.wo[view.win].winbar = " m8 · " .. kind .. " · " .. (require("m8.state").route(kind)) .. " · Enter to send "
	api.nvim_buf_set_lines(buf, -1, -1, false, { prefix })
	api.nvim_win_set_cursor(view.win, { draft.first + 1, #prefix })
	if not context.insert() then
		vim.cmd.startinsert({ bang = true })
	end
end
return M
