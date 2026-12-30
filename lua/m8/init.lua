local config = require("m8.config")
local state = require("m8.state")
local completion = require("m8.completion")
local M = {}
completion.attach()

---@param opts? m8.Config
function M.setup(opts)
	local options = config.parse(opts)
	completion.reset()
	config.options = options
	state.reset(options)
	require("m8.commands").register()
	require("m8.keymaps").register(options)
	completion.attach()
end

function M.status()
	local name = state.route("completion")
	local ready = require("m8.providers").available(name) and "Installed" or "Missing CLI. Run :M8 setup"
	local blocked = state.auto and require("m8.context").blocker(vim.api.nvim_get_current_buf(), false)
	local status = completion.waiting() and "Waiting" or blocked or state.last or ready
	return ("%s · auto %s · %s"):format(name, state.auto and "on" or "off", status)
end

function M.provider(name)
	local providers = require("m8.providers")
	if name ~= "auto" and not providers.registry[name] then
		return false
	end
	completion.reset()
	state.provider = providers.resolve(name)
	state.override = name ~= "auto" and name or nil
	state.last, state.last_request, state.failures = nil, nil, 0
	state.resume_at = nil
	return true
end

function M.auto(enable)
	completion.dismiss()
	state.auto = enable
	state.failures = 0
end

M.ask = completion.ask

function M.question()
	return M.ask("chat")
end

function M.edit()
	return M.ask("edit")
end

function M.chat()
	completion.dismiss()
	require("m8.chat").toggle()
end

function M.context()
	completion.dismiss()
	require("m8.chat").inspect()
end

function M.new()
	completion.dismiss()
	if require("m8.chat").source() then
		local history = require("m8.history")
		history.clear(history.current(vim.api.nvim_buf_get_name(0)))
		require("m8.ui").notice("Started a new conversation")
	end
end

function M.usage()
	require("m8.usage").open()
end

M.suggest = completion.suggest
M.dismiss = completion.dismiss
M.why = completion.why
M.accept = completion.accept
M.accept_word = completion.accept_word
return M
