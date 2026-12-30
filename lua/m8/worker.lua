-- One JSON-lines connection owns the process and its timers. Adapters own
-- the wire protocol. An adapter that implements abandon() must isolate late
-- replies itself. Otherwise a cancellation retires the entire connection.
local process = require("m8.process")
local M = {}
local IDLE_MS = 5 * 60 * 1000
local RESPAWN_MS = 10000
M.__index = M
function M.new()
	return setmetatable({ retry_at = {} }, M)
end

local function stop_timer(t)
	if t and not t:is_closing() then
		t:close()
	end
end

local function now()
	return vim.uv.hrtime() / 1e6
end

function M:close()
	local w = self.current
	self.current = nil
	if w then
		stop_timer(w.barrier)
		if w.turn then
			stop_timer(w.turn.timer)
		end
		stop_timer(w.idle)
		process.stop(w.id)
	end
end

-- Called when leaving a buffer. A stateful worker holds a conversation about
-- that buffer. Isolated Codex threads can safely outlive it.
function M:leave(buf)
	if self.current and self.current.stateful and self.current.buf == buf then
		self:close()
	end
end

local function reusable(self, name, opts)
	return self.current
		and self.current.name == name
		and self.current.model == opts.model
		and self.current.effort == opts.effort
		and (not self.current.stateful or self.current.buf == vim.api.nvim_get_current_buf())
end

-- True when warming would be pointless, either because a worker is up or
-- because the last one died on its own moments ago.
function M:settled(name, opts)
	return reusable(self, name, opts) or (now() < (self.retry_at[name] or 0))
end

local function rest(self, w)
	stop_timer(w.idle)
	w.idle = vim.defer_fn(function()
		if self.current == w and not w.turn then
			self:close()
		end
	end, IDLE_MS)
end

-- Decode the "text" field while the reply is still streaming. Only complete
-- JSON string prefixes are rendered, and never accepted.
local function streamer(preview)
	local partial, shown, closed = "", nil, false
	return function(fragment)
		if closed or type(fragment) ~= "string" or #partial > 8192 then
			return
		end
		partial = partial .. fragment
		local body = partial:match('^%s*{%s*"text"%s*:%s*"(.*)')
		if not body then
			return
		end
		-- A single chunk can contain the closing quote and the next field.
		local escaped = false
		for i = 1, #body do
			local char = body:byte(i)
			if char == 34 and not escaped then
				body = body:sub(1, i - 1)
				closed = true
				break
			end
			escaped = char == 92 and not escaped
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
end

-- While an adapter resets its session the next request stays here, unsent.
-- Only an unsent request can move to another process.
local function dispatch(w)
	local turn = w.turn
	if not turn or not turn.input or w.barrier then
		return
	end
	local input = turn.input
	turn.input = nil
	if not pcall(w.ask, input, turn.options) then
		w.fail("Cannot write to worker", "spawn")
	end
end

-- Adapter methods: ask(input, options), receive(message), optional start() and abandon().
-- send() writes a frame. delta() previews it. finish() resolves one turn.
-- fail() retires the connection and fails any active turn.
local function connect(self, adapter, opts, cwd)
	local w = adapter.worker(opts)
	local carry = ""
	local ok, id = pcall(vim.fn.jobstart, w.argv, {
		cwd = cwd,
		env = adapter.env and adapter.env(opts),
		on_stdout = function(_, data)
			if self.current ~= w then
				return
			end
			data[1] = carry .. data[1]
			carry = table.remove(data) or ""
			if #carry > 1024 * 1024 then
				w.fail("Worker response too large", "invalid")
				return
			end
			for _, line in ipairs(data) do
				if self.current ~= w then
					break
				end
				if #line > 1024 * 1024 then
					w.fail("Worker response too large", "invalid")
					break
				end
				local decoded, msg = pcall(vim.json.decode, line)
				if decoded and type(msg) == "table" and not pcall(w.receive, msg) then
					w.fail("Incompatible worker protocol", "exit")
				end
			end
		end,
		on_exit = function(_, code)
			if self.current == w then
				w.id = nil
				self.retry_at[adapter.name] = now() + RESPAWN_MS
				w.fail(adapter.name .. " worker exited " .. code, code >= 129 and code <= 192 and "signal" or "exit")
			end
		end,
	})
	if not ok or id <= 0 then
		return
	end
	w.id = id
	w.name = adapter.name
	w.model, w.effort = opts.model, opts.effort
	w.buf = vim.api.nvim_get_current_buf()
	function w.send(message)
		assert(vim.fn.chansend(id, vim.json.encode(message) .. "\n") > 0)
	end
	-- Resolve the live request but keep the process.
	function w.finish(result, err, kind, report)
		local turn = w.turn
		if self.current ~= w or not turn or turn.input then
			return
		end
		w.turn = nil
		stop_timer(turn.timer)
		rest(self, w)
		turn.done(result, err, kind, report)
	end
	-- The connection itself is no longer trustworthy.
	function w.fail(reason, kind)
		if self.current ~= w then
			return
		end
		local turn = w.turn
		w.turn = nil
		self:close()
		if turn and turn.input then
			local fresh = connect(self, adapter, opts, cwd)
			if fresh then
				fresh.turn = turn
				dispatch(fresh)
				return
			end
		end
		if turn then
			stop_timer(turn.timer)
			turn.done(nil, reason, kind)
		end
	end
	-- A reset must either finish promptly or retire this worker.
	function w.hold(ms)
		local timer
		timer = vim.defer_fn(function()
			if self.current == w and w.barrier == timer then
				w.fail(adapter.name .. " session reset timed out", "timeout")
			end
		end, ms)
		w.barrier = timer
	end
	function w.ready()
		stop_timer(w.barrier)
		w.barrier = nil
		dispatch(w)
	end
	function w.delta(fragment)
		if w.turn and not w.turn.input and w.turn.stream then
			w.turn.stream(fragment)
		end
	end
	self.current = w
	if w.start and not pcall(w.start) then
		self:close()
		return
	end
	return w
end

-- Start the process ahead of the first request. This sends no source text.
function M:warm(adapter, opts, cwd)
	if self:settled(adapter.name, opts) then
		return
	end
	self:close()
	local w = connect(self, adapter, opts, cwd)
	if w then
		rest(self, w)
	else
		self.retry_at[adapter.name] = now() + RESPAWN_MS
	end
end

function M:request(adapter, opts, cwd, input, timeout, done, preview)
	if not reusable(self, adapter.name, opts) or self.current.turn then
		self:close()
	end
	local w = self.current or connect(self, adapter, opts, cwd)
	if not w then
		done(nil, "Cannot start " .. adapter.name, "spawn")
		return
	end
	stop_timer(w.idle)
	local turn = { done = done, input = input, options = opts, stream = preview and streamer(preview) }
	w.turn = turn
	-- The original deadline and cancel handle follow an unsent turn across
	-- a failed reset. Never retry a request after writing it to the CLI.
	turn.timer = vim.defer_fn(function()
		if self.current and self.current.turn == turn then
			self:close()
			done(nil, adapter.name .. " timed out", "timeout")
		end
	end, timeout)
	dispatch(w)
	return function()
		local owner = self.current
		if not owner or owner.turn ~= turn then
			return
		end
		owner.turn = nil
		stop_timer(turn.timer)
		rest(self, owner)
		if not turn.input and (not owner.abandon or not pcall(owner.abandon)) then
			self:close()
		end
	end
end
return M
