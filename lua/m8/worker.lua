-- One optional JSON-lines connection. A cancelled turn retires its entire
-- connection so output from stale requests cannot cross the next boundary.
local process = require("m8.process")
local M = {}
local current

local function stop_timer(t)
	if t and not t:is_closing() then
		t:close()
	end
end

function M.close()
	local w = current
	current = nil
	if w then
		stop_timer(w.timer)
		stop_timer(w.idle)
		process.stop(w.id)
	end
end

local function connect(adapter, opts, cwd)
	local w = adapter.worker(opts)
	local carry = ""
	local ok, id = pcall(vim.fn.jobstart, w.argv, {
		cwd = cwd,
		on_stdout = function(_, data)
			if current ~= w then
				return
			end
			data[1] = carry .. data[1]
			carry = table.remove(data) or ""
			if #carry > 1024 * 1024 then
				w.fail("Worker response too large", "invalid")
				return
			end
			for _, line in ipairs(data) do
				if current ~= w or not w.busy then
					break
				end
				local decoded, msg = pcall(vim.json.decode, line)
				if decoded and type(msg) == "table" and not pcall(w.receive, msg) then
					w.fail("Incompatible worker protocol", "exit")
				end
			end
		end,
		on_exit = function(_, code)
			if current == w then
				w.id = nil
				w.fail(adapter.name .. " worker exited " .. code, "exit")
			end
		end,
	})
	if not ok or id <= 0 then
		return
	end
	w.id = id
	w.name = adapter.name
	w.buf = vim.api.nvim_get_current_buf()
	w.opts = opts
	function w.send(message)
		vim.fn.chansend(id, vim.json.encode(message) .. "\n")
	end
	return w
end

function M.request(adapter, opts, cwd, input, timeout, done, preview)
	if current and (current.name ~= adapter.name or current.buf ~= vim.api.nvim_get_current_buf() or current.busy) then
		M.close()
	end
	current = current or connect(adapter, opts, cwd)
	local w = current
	if not w then
		done(nil, "Cannot start " .. adapter.name, "spawn")
		return
	end
	stop_timer(w.idle)
	w.input = input
	w.busy = true
	local partial, shown = "", nil
	function w.delta(fragment)
		if not preview or not fragment or #partial > 8192 then
			return
		end
		partial = partial .. fragment
		-- Render only syntactically complete JSON string prefixes. Never accept
		-- an unfinished turn, even when its first line is already visible.
		local body = partial:match('^%s*{%s*"text"%s*:%s*"(.*)')
		if not body then
			return
		end
		-- A single chunk can contain the closing quote and the next field.
		local escaped = false
		for i = 1, #body do
			local char = body:sub(i, i)
			if char == '"' and not escaped then
				body = body:sub(1, i - 1)
				break
			end
			escaped = char == "\\" and not escaped
		end
		local ok, text = pcall(vim.json.decode, '"' .. body .. '"')
		if ok and type(text) == "string" and not text:find("[%z\1-\8\11-\31\127]") then
			local first = text:match("^[^\n]+")
			if first and #first <= 4096 and first ~= shown then
				shown = first
				preview(first)
			end
		end
	end
	function w.fail(reason, kind)
		if current ~= w then
			return
		end
		M.close()
		if w.busy then
			done(nil, reason, kind)
		end
	end
	function w.finish(result)
		if current ~= w or not w.busy then
			return
		end
		w.busy = false
		w.input = nil
		stop_timer(w.timer)
		w.idle = vim.defer_fn(function()
			if current == w and not w.busy then
				M.close()
			end
		end, 60000)
		done(result)
	end
	local deadline
	deadline = vim.defer_fn(function()
		if w.timer == deadline and w.busy then
			w.fail(adapter.name .. " timed out", "timeout")
		end
	end, timeout)
	w.timer = deadline
	if not pcall(w.ask) then
		w.fail("Cannot write to worker", "spawn")
	end
	return function()
		if current == w and w.timer == deadline and w.busy then
			M.close()
		end
	end
end
return M
