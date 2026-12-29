local api = vim.api
local M = {}
local ns = api.nvim_create_namespace("m8")
local float

function M.notice(text, warning)
	-- Echo only one short line, even in a narrow split or during Insert mode.
	local limit = math.max(0, math.min(vim.o.columns - 2, vim.v.echospace - 1, 64))
	local msg = "m8 · " .. text
	while #msg > 0 and vim.fn.strdisplaywidth(msg) > limit do
		msg = vim.fn.strcharpart(msg, 0, vim.fn.strchars(msg) - 1)
	end
	api.nvim_echo({ { msg, warning and "WarningMsg" or "Normal" } }, false, {})
end

local function hide_float()
	if float and api.nvim_win_is_valid(float) then
		api.nvim_win_close(float, true)
	end
	float = nil
end

function M.explain(why)
	hide_float()
	local width = math.max(1, math.min(62, vim.o.columns - 6, api.nvim_win_get_width(0) - 3))
	local lines, line = {}, ""
	for word in why:gmatch("%S+") do
		if line ~= "" and vim.fn.strdisplaywidth(line .. " " .. word) > width then
			table.insert(lines, line)
			line = ""
		end
		line = line == "" and word or line .. " " .. word
	end
	table.insert(lines, line)
	local buf = api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	float = api.nvim_open_win(buf, false, {
		relative = "cursor",
		row = 1,
		col = 0,
		width = width,
		height = math.min(#lines, math.max(1, math.floor(vim.o.lines / 3))),
		style = "minimal",
		border = "rounded",
		focusable = false,
		noautocmd = true,
	})
end

function M.clear(buf)
	hide_float()
	if api.nvim_buf_is_valid(buf) then
		api.nvim_buf_clear_namespace(buf, ns, 0, -1)
	end
end

-- Keep the pending label alongside streamed text until the final reply.
function M.waiting(pos, provider)
	api.nvim_buf_set_extmark(
		pos.buf,
		ns,
		pos.row,
		pos.col,
		{ id = 2, virt_text = { { "  m8 · " .. provider .. "…", "Comment" } }, virt_text_pos = "eol" }
	)
end

-- Inline virtual text treats a literal tab as one cell. Expand using the
-- current tabstop/vartabstop and the screen column at the insertion point.
local function expand_tabs(line, start)
	local pieces, col = {}, start
	for piece in (line .. "\t"):gmatch("([^\t]*)\t") do
		if #pieces > 0 then
			local n = vim.fn.strdisplaywidth("\t", col)
			table.insert(pieces, string.rep(" ", n))
			col = col + n
		end
		table.insert(pieces, piece)
		col = col + vim.fn.strdisplaywidth(piece, col)
	end
	return table.concat(pieces)
end

-- Keep removed lines in the buffer and draw the proposed additions below.
function M.diff(pos, hunks)
	local count = api.nvim_buf_line_count(pos.buf)
	for _, h in ipairs(hunks) do
		for row = h.first, h.last - 1 do
			api.nvim_buf_set_extmark(pos.buf, ns, row, 0, {
				line_hl_group = "DiffDelete",
				virt_text = { { "- ", "DiffDelete" } },
				virt_text_pos = "inline",
			})
		end
		if #h.lines > 0 then
			local added = {}
			for i, line in ipairs(h.lines) do
				added[i] = { { "+ " .. line, "DiffAdd" } }
			end
			local above = h.first == h.last and h.first < count
			api.nvim_buf_set_extmark(pos.buf, ns, above and h.first or h.last - 1, 0, {
				virt_lines = added,
				virt_lines_above = above,
			})
		end
	end

	-- Include virtual lines at the edges of the viewport. Neovim normally
	-- scrolls only to keep the cursor itself visible.
	local top = vim.fn.line("w0") - 1
	local first = math.min(hunks[1].first, pos.row)
	local last = math.max(hunks[#hunks].last, pos.row + 1)
	if top > first then
		top = math.max(0, first - 2)
	end
	local range = { start_row = top }
	if last < count then
		range.end_row, range.end_vcol = last, 0
	end
	local overflow = api.nvim_win_text_height(pos.win, range).all - api.nvim_win_get_height(pos.win)
	top = math.min(first, top + math.max(0, overflow))
	local leading = hunks[1]
	local fill = leading.first == top and leading.last == top and #leading.lines or 0
	if top ~= vim.fn.line("w0") - 1 or fill > 0 then
		vim.fn.winrestview({ topline = top + 1, topfill = fill })
	end
end

function M.render(pos, text)
	hide_float()
	local line = api.nvim_get_current_line()
	local suffix = line:sub(pos.col + 1)
	local col = vim.fn.strdisplaywidth(line:sub(1, pos.col))
	local lines = vim.split(text, "\n", { plain = true })
	local first = expand_tabs(lines[1], col)
	local relocate = #lines > 1 and suffix ~= ""
	local extra = {}
	for i = 2, #lines do
		extra[i - 1] = { { lines[i], "M8Suggestion" } }
	end
	if relocate then
		-- Cover the real suffix in the preview only. It follows the final
		-- inserted line when nvim_buf_set_text performs the actual edit.
		local pad = vim.fn.strdisplaywidth(suffix, col) - vim.fn.strdisplaywidth(first, col)
		first = first .. string.rep(" ", math.max(0, pad))
		table.insert(extra[#extra], { suffix, "Normal" })
	end
	api.nvim_buf_set_extmark(pos.buf, ns, pos.row, pos.col, {
		id = 1,
		virt_text = { { first, "M8Suggestion" } },
		virt_text_pos = relocate and "overlay" or "inline",
		virt_lines = extra,
	})
end
return M
