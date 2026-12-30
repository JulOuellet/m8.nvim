-- Only explicitly saved notes survive Neovim. Use a private file per
-- canonical project root, outside the repository and its instructions.
local uv = vim.uv
local M = {}
local LIMIT = 1200

local function path(root)
	return vim.fn.stdpath("state") .. "/m8/notes/" .. vim.fn.sha256(root) .. ".md"
end

local function valid(text)
	return #text <= LIMIT and select(2, text:gsub("\n", "")) < 5 and not text:find("[%z\1-\8\11-\31\127]")
end

function M.read(root)
	local file = path(root)
	local stat = uv.fs_lstat(file)
	if not stat or stat.type ~= "file" or stat.size > LIMIT then
		return
	end
	local fd = uv.fs_open(file, "r", 0)
	if not fd then
		return
	end
	local text = uv.fs_read(fd, LIMIT + 1, 0)
	uv.fs_close(fd)
	if text and text ~= "" and valid(text) then
		return text
	end
end

function M.save(root, text)
	text = vim.trim(text)
	if not valid(text) then
		return false, "Keep notes to five lines and 1,200 bytes"
	end
	local file = path(root)
	if text == "" then
		if uv.fs_lstat(file) and not uv.fs_unlink(file) then
			return false, "Could not remove notes"
		end
		return true, "Removed project notes"
	end
	local ok = pcall(vim.fn.mkdir, vim.fs.dirname(file), "p", 448)
	if not ok then
		return false, "Cannot create notes directory"
	end
	local fd, tmp = uv.fs_mkstemp(file .. ".XXXXXX")
	if not fd then
		return false, "Cannot create notes file"
	end
	local written = uv.fs_write(fd, text, 0)
	uv.fs_close(fd)
	if written ~= #text or not uv.fs_rename(tmp, file) then
		uv.fs_unlink(tmp)
		return false, "Could not save project notes"
	end
	return true, "Saved project notes"
end

return M
