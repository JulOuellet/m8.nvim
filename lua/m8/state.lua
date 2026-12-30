-- Session choices stay independent of the user's setup table.
local M = {}
function M.reset(options)
	M.override = nil
	M.provider = require("m8.providers").resolve(options.provider)
	M.auto = options.auto
	M.failures = 0
	M.last = nil
	M.last_request = nil
	M.used = false
	M.resume_at = nil
	M.cache = {}
end
-- A session override wins over configured routes. A model pinned to a
-- different provider must never be sent to the newly selected CLI.
function M.route(kind)
	local cfg = require("m8.config").options
	local route = cfg.routes[kind] or (kind ~= "completion" and cfg.routes.ask) or {}
	local name = M.override or route.provider or M.provider
	if route.provider and name ~= route.provider then
		route = {}
	end
	local model, effort = route.model, route.effort
	if model == nil then
		model = cfg.models[name]
	end
	if effort == nil then
		effort = cfg.effort[name]
	end
	return name, model, effort
end
M.reset(require("m8.config").options)
return M
