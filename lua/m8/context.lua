local api = vim.api
local M = {}

function M.sensitive(path)
	path = vim.fs.normalize(path:gsub("\\", "/"), { expand_env = false }):lower()
	local name = vim.fs.basename(path) or ""
	return name:match("^%.env")
		or name:match("%.env$")
		or name:match("%.env%.")
		or name:match("%.pem$")
		or name:match("%.key$")
		or name:match("^id_rsa")
		or name:match("^id_ed25519")
		or name:find("credentials", 1, true)
		or name:find("secret", 1, true)
		or path:find("/.ssh/", 1, true)
		or path:find("/.aws/", 1, true)
end

function M.allowed(buf)
	local opts = vim.bo[buf]
	if opts.buftype ~= "" or not opts.modifiable or opts.readonly or opts.binary or vim.b[buf].m8_disable then
		return false
	end
	local path = api.nvim_buf_get_name(buf)
	if path ~= "" then
		if M.sensitive(path) then
			return false
		end
		-- A newly created buffer may not exist yet. Check its nearest existing
		-- parent too, in case a directory component is a symlink.
		local probe = path
		while probe do
			local real = vim.uv.fs_realpath(probe)
			if real then
				if M.sensitive(real) then
					return false
				end
				break
			end
			if vim.uv.fs_lstat(probe) then
				return false
			end
			local parent = vim.fs.dirname(probe)
			if parent == probe then
				break
			end
			probe = parent
		end
	end
	local ok, excluded = pcall(require("m8.config").options.exclude, buf, path)
	return ok and not excluded
end

function M.blocker(buf, manual)
	if not M.allowed(buf) then
		return "Buffer excluded or not editable"
	end
	if not manual and api.nvim_buf_get_name(buf) == "" then
		return "Name this buffer or use :M8 suggest"
	end
end

function M.position(win)
	win = win or api.nvim_get_current_win()
	local buf = api.nvim_win_get_buf(win)
	local cursor = api.nvim_win_get_cursor(win)
	return {
		buf = buf,
		win = win,
		tick = api.nvim_buf_get_changedtick(buf),
		row = cursor[1] - 1,
		col = cursor[2],
		path = api.nvim_buf_get_name(buf),
	}
end

-- Normal mode requests insert just after the current character, including
-- multibyte text. Insert mode already has an exact insertion byte.
function M.insertion(pos, origin)
	if origin.insert then
		return origin.col
	end
	local line = api.nvim_buf_get_lines(pos.buf, pos.row, pos.row + 1, false)[1]
	return origin.col + math.max(0, vim.fn.byteidx(line:sub(origin.col + 1), 1))
end

function M.insert()
	return api.nvim_get_mode().mode:sub(1, 1) == "i"
end

function M.current(pos)
	return M.insert() and vim.deep_equal(pos, M.position())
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
