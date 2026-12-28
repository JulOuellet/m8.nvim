local api = vim.api
local context = require("m8.context")
local providers = require("m8.providers")
local M = {}
local ns = api.nvim_create_namespace("m8")
local defaults = {
	provider = "codex",
	models = {},
	auto = false,
	debounce_ms = 750,
	timeout_ms = 30000,
	keymaps = {
		suggest = "<M-s>",
		accept = "<M-l>",
		accept_word = "<M-w>",
		why = "<M-?>",
		dismiss = "<M-]>",
	},
}
local config = defaults
local active, timer, last_status
local mappings = {}

local function say(message, level)
	vim.notify("m8 · " .. message, level or vim.log.levels.INFO)
end

function M.dismiss()
	if timer then
		if not timer:is_closing() then
			timer:stop()
			timer:close()
		end
		timer = nil
	end
	local old = active
	active = nil
	if not old then
		return
	end
	if old.cancel then
		old.cancel()
	end
	if api.nvim_buf_is_valid(old.pos.buf) then
		api.nvim_buf_clear_namespace(old.pos.buf, ns, 0, -1)
	end
end

-- Inline virtual text shifts an existing suffix to the right without
-- changing the buffer. Subsequent lines are previews below the cursor.
local function render()
	local pos = active.pos
	local lines = vim.split(active.text, "\n", { plain = true })
	local extra = {}
	for i = 2, #lines do
		extra[#extra + 1] = { { lines[i], "M8Suggestion" } }
	end
	api.nvim_buf_set_extmark(pos.buf, ns, pos.row, pos.col, {
		id = 1,
		virt_text = { { lines[1], "M8Suggestion" } },
		virt_text_pos = "inline",
		virt_lines = extra,
	})
end

local function request(manual)
	M.dismiss()
	local pos = context.position()
	if not context.current(pos) then
		if manual then
			say("Suggestions require Insert mode in an eligible, editable buffer")
		end
		return
	end
	local input, err = context.capture(pos)
	if not input then
		if manual then
			say(err)
		end
		return
	end
	local pending = { pos = pos }
	active = pending
	local started = vim.uv.hrtime()
	local provider = config.provider
	api.nvim_buf_set_extmark(pos.buf, ns, pos.row, pos.col, {
		id = 1,
		virt_text = { { "  m8 · " .. provider .. "…", "Comment" } },
		virt_text_pos = "eol",
	})
	pending.cancel = providers.request(
		provider,
		config.models[provider],
		input,
		config.timeout_ms,
		function(result, failure)
			-- A cancelled process can exit after a later request has already started.
			if active ~= pending then
				return
			end
			pending.cancel = nil
			if not context.current(pos) then
				M.dismiss()
				return
			end
			if failure then
				M.dismiss()
				last_status = failure
				if not manual then
					config.auto = false
					failure = failure .. ". Auto suggestions paused"
				end
				say(failure, vim.log.levels.WARN)
			elseif not result.text:find("%S") then
				M.dismiss()
				last_status = "No suggestion"
				if manual then
					say(last_status)
				end
			else
				last_status = ("Last suggestion in %.0f ms"):format((vim.uv.hrtime() - started) / 1e6)
				pending.text, pending.why = result.text, result.why
				render()
			end
		end
	)
end

function M.suggest()
	request(true)
end

local function visible()
	return active and active.text and context.current(active.pos)
end

function M.why()
	if visible() then
		say(active.why ~= "" and active.why or "No explanation supplied")
	end
end

local function apply(partial)
	if not visible() then
		return false
	end
	local pos, text, why = active.pos, active.text, active.why
	local insert = text
	if partial then
		insert = vim.fn.matchstr(text, [[^\_s*\(\k\+\|.\)]])
		if insert == "" then
			return false
		end
	end
	M.dismiss()
	local lines = vim.split(insert, "\n", { plain = true })
	api.nvim_buf_set_text(pos.buf, pos.row, pos.col, pos.row, pos.col, lines)
	local col = #lines == 1 and pos.col + #insert or #lines[#lines]
	api.nvim_win_set_cursor(pos.win, { pos.row + #lines, col })
	local rest = text:sub(#insert + 1)
	if rest:find("%S") then
		active = { pos = context.position(), text = rest, why = why }
		render()
	end
	return true
end

function M.accept()
	return apply(false)
end

function M.accept_word()
	return apply(true)
end

local function changed()
	if active and context.current(active.pos) then
		return
	end
	M.dismiss()
	if not config.auto then
		return
	end
	local pos = context.position()
	if not context.current(pos) or api.nvim_buf_get_name(pos.buf) == "" then
		return
	end
	local scheduled
	scheduled = vim.defer_fn(function()
		if timer ~= scheduled then
			return
		end
		timer = nil
		if context.current(pos) then
			request(false)
		end
	end, config.debounce_ms)
	timer = scheduled
end

function M.status()
	local state = active and not active.text and "Waiting" or last_status or "Ready"
	return ("%s · auto %s · %s"):format(config.provider, config.auto and "on" or "off", state)
end

local function command(args)
	local action, arg = unpack(args.fargs)
	if action == "provider" and (arg == "codex" or arg == "claude") then
		M.dismiss()
		config.provider = arg
		last_status = nil
	elseif action == "auto" and (arg == "on" or arg == "off") then
		M.dismiss()
		config.auto = arg == "on"
	elseif action == "suggest" then
		if api.nvim_get_mode().mode == "n" then
			api.nvim_feedkeys(vim.keycode("a<Cmd>lua require('m8').suggest()<CR>"), "n", false)
		else
			M.suggest()
		end
		return
	elseif action and action ~= "status" then
		say("Use :M8 status, suggest, provider codex|claude, or auto on|off", vim.log.levels.WARN)
		return
	end
	say(M.status())
end

function M.setup(opts)
	local settings = vim.tbl_deep_extend("force", {}, defaults, opts or {})
	assert(settings.provider == "codex" or settings.provider == "claude", "Unknown m8 provider")
	assert(type(settings.models) == "table", "m8 models must be a table")
	for name, model in pairs(settings.models) do
		assert((name == "codex" or name == "claude") and type(model) == "string" and model ~= "", "Invalid m8 model")
	end
	for action, lhs in pairs(settings.keymaps or {}) do
		assert(defaults.keymaps[action] and (lhs == false or type(lhs) == "string"), "Invalid m8 keymap")
	end
	assert(
		type(settings.auto) == "boolean" and settings.debounce_ms >= 0 and settings.timeout_ms > 0,
		"Invalid m8 settings"
	)
	M.dismiss()
	config, last_status = settings, nil
	api.nvim_set_hl(0, "M8Suggestion", { link = "Comment", default = true })
	api.nvim_create_user_command("M8", command, {
		nargs = "*",
		complete = function(_, line)
			if line:match("provider%s+") then
				return { "codex", "claude" }
			elseif line:match("auto%s+") then
				return { "on", "off" }
			end
			return { "suggest", "provider", "auto", "status" }
		end,
	})
	local group = api.nvim_create_augroup("m8", { clear = true })
	api.nvim_create_autocmd({ "TextChangedI", "TextChangedP" }, { group = group, callback = changed })
	api.nvim_create_autocmd("CursorMovedI", {
		group = group,
		callback = function()
			if active and not context.current(active.pos) then
				M.dismiss()
			end
		end,
	})
	api.nvim_create_autocmd(
		{ "InsertLeave", "BufLeave", "WinLeave", "VimLeavePre" },
		{ group = group, callback = M.dismiss }
	)
	for lhs, callback in pairs(mappings) do
		if vim.fn.maparg(lhs, "i", false, true).callback == callback then
			vim.keymap.del("i", lhs)
		end
	end
	mappings = {}
	if config.keymaps then
		for action, lhs in pairs(config.keymaps) do
			if lhs and vim.fn.maparg(lhs, "i") == "" then
				vim.keymap.set("i", lhs, M[action], { desc = "m8 " .. action })
				mappings[lhs] = M[action]
			end
		end
	end
end

return M
