-- Start from the repository root with nvim --clean -c 'luafile examples/try.lua'
vim.opt.runtimepath:prepend(vim.fn.getcwd())
require("m8").setup()

vim.cmd("enew")
vim.bo.swapfile = false
vim.bo.filetype = "lua"
vim.api.nvim_buf_set_lines(0, 0, -1, false, {
	"-- Run :M8 provider claude to switch from Codex.",
	"-- Press Alt-s to request, Alt-? to explain, Alt-l to accept or Alt-] to dismiss.",
	"local function clamp(value, lower, upper)",
	"    return ",
	"end",
})
vim.bo.modified = false
vim.api.nvim_win_set_cursor(0, { 4, 0 })
vim.cmd("startinsert!")
