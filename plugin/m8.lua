if vim.g.loaded_m8 then
	return
end
vim.g.loaded_m8 = true
require("m8.commands").register()
require("m8.keymaps").register(require("m8.config").options.keymaps)
