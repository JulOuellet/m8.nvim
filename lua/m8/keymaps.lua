local api = vim.api
local M = {}

-- Normal defaults are suffixes. Insert defaults and user overrides are full keys.
local actions = {
	ask = { n = "a", i = "<M-a>", desc = "Ask for an answer or edit" },
	chat = { n = "c", i = "<M-c>", desc = "Toggle conversation" },
	edit = { n = "e", desc = "Request an edit" },
	question = { n = "q", desc = "Ask a question" },
	new = { n = "n", desc = "Start a new conversation" },
	usage = { n = "u", desc = "Show session usage" },
	context = { n = "x", desc = "Inspect project context" },
	suggest = { i = "<M-s>", desc = "Request a suggestion" },
	accept = { i = "<M-l>", desc = "Accept suggestion" },
	accept_word = { i = "<M-w>", desc = "Accept one word" },
	why = { i = "<M-?>", desc = "Explain suggestion" },
	dismiss = { i = "<M-]>", desc = "Dismiss suggestion" },
}

local function valid_key(value)
	return value == false or (type(value) == "string" and value:find("%S") ~= nil)
end

function M.validate(keymaps)
	for name, value in pairs(keymaps or {}) do
		local action = actions[name]
		if not action then
			error("m8: unknown keymaps entry " .. tostring(name))
		end
		local field = "keymaps." .. name
		if type(value) == "table" then
			for mode, key in pairs(value) do
				if (mode ~= "n" and mode ~= "i") or not action[mode] then
					error("m8: unsupported mode for " .. field .. " " .. tostring(mode))
				end
				vim.validate(field .. "." .. mode, key, valid_key, "a non-empty string or false")
			end
		else
			vim.validate(field, value, valid_key, "a non-empty string or false")
		end
	end
end

local function plug(name)
	return "<Plug>(m8-" .. name:gsub("_", "-") .. ")"
end

local installed = { i = {}, n = {} }

local function clear(mode)
	-- Query globals directly. maparg() can see a buffer-local override.
	local occupied = {}
	for _, map in ipairs(api.nvim_get_keymap(mode)) do
		local key = vim.keycode(map.lhs)
		local previous = installed[mode][key]
		if previous and map.rhs == previous.rhs and map.desc == previous.desc then
			vim.keymap.del(mode, map.lhs)
		else
			occupied[key] = true
		end
	end
	installed[mode] = {}
	return occupied
end

local function register(mode, opts)
	local occupied = clear(mode)
	local defaults = {}
	local function bind(name, lhs)
		if not lhs then
			return
		end
		local key = vim.keycode(lhs)
		if occupied[key] then
			table.insert(M.skipped, lhs .. " (" .. mode .. ", " .. name .. ")")
			return
		end
		local target = plug(name)
		local desc = "m8 · " .. actions[name].desc
		vim.keymap.set(mode, lhs, target, { desc = desc })
		installed[mode][key] = { rhs = target, desc = desc }
		occupied[key] = true
	end

	for name, action in vim.spairs(actions) do
		if action[mode] then
			vim.keymap.set(mode, plug(name), function()
				require("m8")[name]()
			end, { desc = "m8 · " .. action.desc })
			local lhs = opts.keymaps and opts.keymaps[name]
			if type(lhs) == "table" then
				lhs = lhs[mode]
			end
			if lhs == nil then
				defaults[name] = (mode == "n" and opts.prefix or "") .. action[mode]
			else
				bind(name, lhs)
			end
		end
	end
	-- A configured shortcut wins even when it reuses another action's default.
	for name, lhs in vim.spairs(defaults) do
		bind(name, lhs)
	end
end

function M.register(opts)
	M.skipped = {}
	register("i", opts)
	register("n", opts)
end
return M
