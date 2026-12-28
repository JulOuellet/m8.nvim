local api = vim.api
local M = {}

function M.allowed(buf)
	local opts = vim.bo[buf]
	if opts.buftype ~= "" or not opts.modifiable or opts.readonly or opts.binary then
		return false
	end
	local path = api.nvim_buf_get_name(buf):lower()
	local name = vim.fs.basename(path) or ""
	return not (
		name:match("^%.env")
		or name:match("%.pem$")
		or name:match("%.key$")
		or name:match("^id_rsa")
		or name:match("^id_ed25519")
		or name:find("credentials", 1, true)
		or name:find("secret", 1, true)
		or path:find("/.ssh/", 1, true)
		or path:find("/.aws/", 1, true)
	)
end

function M.position()
	local buf = api.nvim_get_current_buf()
	local cursor = api.nvim_win_get_cursor(0)
	return {
		buf = buf,
		win = api.nvim_get_current_win(),
		tick = api.nvim_buf_get_changedtick(buf),
		row = cursor[1] - 1,
		col = cursor[2],
	}
end

function M.current(pos)
	return api.nvim_get_mode().mode == "i" and vim.deep_equal(pos, M.position()) and M.allowed(pos.buf)
end

function M.capture(pos)
	local buf, row, col = pos.buf, pos.row, pos.col
	-- Bound both the line count and byte count of surrounding code. Never
	-- truncate a UTF-8 character or quietly drop part of the cursor line.
	local first, last = math.max(0, row - 40), math.min(api.nvim_buf_line_count(buf), row + 11)
	local function offset(line)
		return api.nvim_buf_get_offset(buf, line)
	end
	while first < row and offset(row) - offset(first) > 6000 do
		first = first + 1
	end
	while last > row + 1 and offset(last) - offset(row + 1) > 2000 do
		last = last - 1
	end
	if offset(row + 1) - offset(row) > 4096 then
		return nil, "Cursor line is too long"
	end
	local before = api.nvim_buf_get_text(buf, first, 0, row, col, {})
	local after = api.nvim_buf_get_text(buf, row, col, last - 1, -1, {})
	return {
		language = vim.bo[buf].filetype,
		prefix = table.concat(before, "\n"),
		suffix = table.concat(after, "\n"),
	}
end

return M
