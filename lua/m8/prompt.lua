local api = vim.api
local context = require("m8.context")
local ui = require("m8.ui")
local M = {}

function M.open(submit, kind, origin)
	local pos = context.position()
	local insert = context.insert()
	origin = origin or { insert = insert, col = pos.col, tick = pos.tick, row = pos.row }
	pos.col = origin.col
	local buf = api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].undolevels = -1
	vim.b[buf].completion = false
	vim.b[buf].m8_disable = true
	local win = api.nvim_open_win(buf, true, {
		relative = "cursor",
		noautocmd = true,
		row = 1,
		col = 0,
		width = math.max(1, math.min(64, vim.o.columns - 4)),
		height = 2,
		style = "minimal",
		border = "rounded",
		title = " m8 · " .. kind .. " · " .. (require("m8.state").route(kind)) .. " ",
		footer = " Enter to send · Esc to cancel ",
		footer_pos = "right",
	})
	vim.wo[win].wrap = true
	vim.wo[win].linebreak = true

	local function close(accept)
		local text = accept and vim.trim(table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")) or ""
		api.nvim_win_close(win, true)
		-- Never apply an instruction to a different file or a changed buffer.
		local here = context.position()
		if here.win ~= pos.win or here.buf ~= pos.buf or here.tick ~= pos.tick or here.path ~= pos.path then
			if text ~= "" then
				ui.notice("Source changed. Ask again", true)
			end
			return
		end
		if not origin.insert then
			-- Match :M8 suggest in Normal mode, including multibyte characters.
			local tail = api.nvim_get_current_line():sub(pos.col + 1)
			pos.col = pos.col + math.max(0, vim.fn.byteidx(tail, 1))
		end
		api.nvim_win_set_cursor(pos.win, { pos.row + 1, pos.col })
		if text ~= "" then
			submit(text, origin)
		elseif not origin.insert then
			vim.cmd.stopinsert()
		end
	end
	local opts = { buffer = buf, silent = true, nowait = true }
	vim.keymap.set("i", "<CR>", function()
		close(true)
	end, opts)
	for _, key in ipairs({ "<Esc>", "<C-c>" }) do
		vim.keymap.set({ "i", "n" }, key, function()
			close(false)
		end, opts)
	end
	api.nvim_create_autocmd("WinLeave", {
		buffer = buf,
		once = true,
		callback = function()
			vim.schedule(function()
				if api.nvim_win_is_valid(win) then
					api.nvim_win_close(win, true)
				end
			end)
		end,
	})
	if not insert then
		vim.cmd.startinsert()
	end
end
return M
