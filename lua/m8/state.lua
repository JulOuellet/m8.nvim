-- Session choices stay independent of the user's setup table.
local M = {}
function M.reset(options)
	M.provider = require("m8.providers").resolve(options.provider)
	M.auto = options.auto
	M.failures = 0
	M.last = nil
	M.last_request = nil
	M.used = false
	M.resume_at = nil
	M.cache = {}
end
M.reset(require("m8.config").options)
return M
