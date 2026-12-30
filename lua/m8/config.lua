---@class m8.Route
---@field provider? string
---@field model? string|false
---@field effort? string|false

---@class m8.Config
---@field routes? {completion?:m8.Route, ask?:m8.Route, chat?:m8.Route, edit?:m8.Route}
---@field history_bytes? integer Additional bytes of recent turns per interactive request.
---@field provider? string "auto" picks the first available CLI, preferring Codex.
---@field models? table<string,string|false> Set false to use a CLI default.
---@field effort? table<string,string|false>
---@field auto? boolean
---@field debounce_ms? integer
---@field min_interval_ms? integer
---@field timeout_ms? integer
---@field cache_size? integer
---@field persistent? boolean Keep one warm CLI process instead of starting one per request.
---@field exclude? fun(buf:integer, path:string):boolean Additional exclusions.
---@field prefix? string Normal-mode prefix, default "<leader>m".
---@field keymaps? table<string,string|false|{n?:string|false,i?:string|false}>|false
local M = {}

local defaults = {
	provider = "auto",
	routes = {},
	history_bytes = 16384,
	models = {},
	effort = {},
	auto = false,
	debounce_ms = 350,
	min_interval_ms = 1000,
	timeout_ms = 30000,
	cache_size = 8,
	persistent = true,
	prefix = "<leader>m",
	keymaps = {},
	exclude = function()
		return false
	end,
}

local function known(t, name, where)
	if t[name] == nil then
		error("m8: unknown " .. where .. " " .. tostring(name), 3)
	end
end

---@param opts? m8.Config
function M.parse(opts)
	if opts == nil then
		opts = {}
	end
	vim.validate("m8 options", opts, "table")
	local providers = require("m8.providers")
	for k, v in pairs(opts) do
		known(defaults, k, "option")
		if k == "keymaps" and v == false then
			-- All default shortcuts are disabled. <Plug> targets remain available.
		elseif type(defaults[k]) == "number" then
			local min = k == "timeout_ms" and 1 or 0
			vim.validate(k, v, function(n)
				return type(n) == "number" and n % 1 == 0 and n >= min and n <= 2147483647
			end, "an integer >= " .. min)
		else
			vim.validate(k, v, type(defaults[k]))
		end
	end
	local config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts)
	if config.provider ~= "auto" then
		known(providers.registry, config.provider, "provider")
	end
	vim.validate("prefix", config.prefix, function(prefix)
		return prefix:find("%S") ~= nil
	end, "a non-empty prefix")
	require("m8.keymaps").validate(config.keymaps)
	for _, field in ipairs({ "effort", "models" }) do
		for key, value in pairs(config[field] or {}) do
			known(providers.registry, key, field .. " entry")
			vim.validate(field .. "." .. key, value, function(x)
				return x == false or (type(x) == "string" and x:find("%S") ~= nil)
			end, "a non-empty string or false")
		end
	end
	for name, route in pairs(config.routes) do
		known({ completion = true, ask = true, chat = true, edit = true }, name, "route")
		vim.validate("routes." .. name, route, "table")
		for field, value in pairs(route) do
			known({ provider = true, model = true, effort = true }, field, "route option")
			if field == "provider" then
				known(providers.registry, value, "route provider")
			else
				vim.validate("routes." .. name .. "." .. field, value, function(v)
					return v == false or (type(v) == "string" and v:find("%S") ~= nil)
				end, "a non-empty string or false")
			end
		end
	end
	return config
end
M.options = vim.deepcopy(defaults)
return M
