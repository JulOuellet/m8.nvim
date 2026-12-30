local api = vim.api
local M = {}

local function plug(action)
	return "<Plug>(m8-" .. action:gsub("_", "-") .. ")"
end

local function normalize(lhs)
	return api.nvim_replace_termcodes(lhs, true, true, true)
end

local function globals(mode)
	local maps = {}
	for _, map in ipairs(api.nvim_get_keymap(mode)) do
		maps[normalize(map.lhs)] = map
	end
	return maps
end

local function register(mode, actions, opts)
	local maps = globals(mode)
	-- Query global mappings directly. maparg() can see a buffer-local override.
	for _, map in pairs(maps) do
		if map.desc == "m8 default" and map.rhs and vim.startswith(map.rhs, "<Plug>(m8-") then
			vim.keymap.del(mode, map.lhs)
			maps[normalize(map.lhs)] = nil
		end
	end
	for action in pairs(actions) do
		local target = plug(action)
		vim.keymap.set(mode, target, function()
			require("m8")[action]()
		end, { desc = "m8 " .. action })
		local lhs = opts and opts[action]
		if lhs then
			local key = normalize(lhs)
			if maps[key] then
				table.insert(M.skipped, lhs .. " (" .. mode .. ", " .. action .. ")")
			else
				vim.keymap.set(mode, lhs, target, { desc = "m8 default" })
				maps[key] = true
			end
		end
	end
end
function M.register(opts)
	M.skipped = {}
	register("i", require("m8.config").keys, opts)
	register("n", { ask = true, chat = true }, opts)
end
return M
