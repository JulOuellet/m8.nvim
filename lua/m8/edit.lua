-- Ask edits quote complete lines. Resolve them only within the snapshot sent
-- to the provider, and only when the range contains the original cursor line.
local api = vim.api
local M = {}

local function lines(text)
	return vim.split(text, "\n", { plain = true })
end

function M.resolve(pos, input, original, replacement)
	local source = lines(input.prefix .. input.suffix)
	local old = lines(original)
	local _, preceding = input.prefix:gsub("\n", "")
	local cursor = preceding + 1
	local start
	for i = math.max(1, cursor - #old + 1), math.min(cursor, #source - #old + 1) do
		if source[i] == old[1] and table.concat(source, "\n", i, i + #old - 1) == original then
			if start then
				return nil, "Ambiguous edit. Ask for more context"
			end
			start = i
		end
	end
	if not start then
		return nil, "Proposed edit does not match the cursor lines"
	end
	if original == replacement then
		return nil, "No changes proposed"
	end

	-- diff() uses one-based line numbers, except for empty ranges, which
	-- point to the preceding line. Convert once to zero-based half-open spans.
	local diff = vim.text.diff or vim.diff
	local changes = diff(original .. "\n", replacement == "" and "" or replacement .. "\n", { result_type = "indices" })
	local new = replacement == "" and {} or lines(replacement)
	local offset = pos.row + start - cursor
	local hunks = {}
	for _, change in ipairs(changes) do
		local a, removed, b, added = unpack(change)
		local first = offset + a - (removed > 0 and 1 or 0)
		hunks[#hunks + 1] = {
			first = first,
			last = first + removed,
			lines = added > 0 and vim.list_slice(new, b, b + added - 1) or {},
		}
	end
	return hunks
end

function M.apply(pos, hunks)
	-- Work upwards so each hunk still addresses the original lines.
	for i = #hunks, 1, -1 do
		local h = hunks[i]
		if i < #hunks then
			vim.cmd.undojoin()
		end
		api.nvim_buf_set_lines(pos.buf, h.first, h.last, true, h.lines)
	end
	local first = hunks[1]
	local row = math.min(first.first + math.max(1, #first.lines), api.nvim_buf_line_count(pos.buf))
	api.nvim_win_set_cursor(pos.win, { row, #(first.lines[#first.lines] or "") })
end

return M
