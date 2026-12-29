local M = {
	name = "claude",
	version = "2.1.358",
	model = "haiku",
	effort = "low",
	system_prompt = true,
	login = { "claude", "auth", "login" },
	auth = { "claude", "auth", "status", "--json" },
	install = "https://code.claude.com/docs/en/setup",
}

function M.authenticated(out)
	local ok, data = pcall(vim.json.decode, out)
	return ok and type(data) == "table" and data.loggedIn == true
end

-- At low effort, thinking takes longer than writing the insertion itself.
function M.env(opts)
	return opts.effort == "low" and { CLAUDE_CODE_DISABLE_THINKING = "1" } or nil
end

-- Skip the structured-output tool round trip. providers.decode() checks the reply.
function M.command(opts, stream)
	local argv = {
		"claude",
		"--print",
		"--no-session-persistence",
		"--restricted",
		"--strict-mcp-config",
		"--tools",
		"",
		"--system-prompt",
		opts.prompt,
		"--output-format",
		stream and "stream-json" or "json",
	}
	if stream then
		-- Only this path needs /clear. Source is always a serialized JSON object.
		vim.list_extend(argv, { "--input-format", "stream-json", "--verbose", "--include-partial-messages" })
	else
		table.insert(argv, "--disable-slash-commands")
	end
	if opts.model then
		vim.list_extend(argv, { "--model", opts.model })
	end
	if opts.effort then
		vim.list_extend(argv, { "--effort", opts.effort })
	end
	return argv
end

-- Claude reports uncached input separately from cache reads and writes.
local function report(msg)
	local u = msg.usage
	local result = { usd = msg.total_cost_usd }
	if type(u) == "table" and type(u.input_tokens) == "number" then
		local reads, writes = u.cache_read_input_tokens or 0, u.cache_creation_input_tokens or 0
		if type(reads) == "number" and type(writes) == "number" then
			result.input = u.input_tokens + reads + writes
			result.output = u.output_tokens
		end
	end
	return result
end

function M.parse(out)
	local ok, msg = pcall(vim.json.decode, out)
	if ok and type(msg) == "table" and msg.type == "result" then
		return msg, report(msg)
	end
	return out
end

-- A successful command result alone is insufficient. Claude also reports
-- success when /clear is unavailable. Match both events to our command.
local RESET_MS = 1500

-- Correlation IDs for Claude's stream-json protocol (UUID v4).
local function uuid()
	local hex = vim.text.hexencode(vim.uv.random(16)):lower()
	local variant = 8 + tonumber(hex:sub(17, 17), 16) % 4
	return ("%s-%s-4%s-%x%s-%s"):format(
		hex:sub(1, 8),
		hex:sub(9, 12),
		hex:sub(14, 16),
		variant,
		hex:sub(18, 20),
		hex:sub(21)
	)
end

function M.worker(opts)
	local w = { argv = M.command(opts, true), stateful = true }
	-- At most one source message is in flight. An interrupt has to drain
	-- its own result and acknowledgement before /clear can run.
	local active, interrupt, reset

	local function user(id, content)
		w.send({ type = "user", uuid = id, message = { role = "user", content = content } })
	end
	local function clear()
		active, interrupt = nil, nil
		reset = { id = uuid() }
		user(reset.id, "/clear")
	end
	local function rejected()
		w.fail("Claude did not confirm session reset", "invalid")
	end
	local function handle_reset(msg)
		if msg.user_message_uuid ~= reset.id then
			return
		end
		if msg.type == "conversation_reset" and msg.trigger == "clear" then
			reset.confirmed = true
		elseif msg.type == "result" then
			if not reset.confirmed or msg.is_error or msg.subtype ~= "success" then
				return rejected()
			end
			reset = nil
			w.ready()
		end
	end
	local function handle_interrupt(msg)
		local response = msg.response
		if msg.type == "control_response" and response and response.request_id == interrupt.id then
			if response.subtype ~= "success" then
				return rejected()
			end
			interrupt.ack = true
		elseif msg.type == "result" and msg.user_message_uuid == active then
			interrupt.result = true
		end
		if interrupt.ack and interrupt.result then
			clear()
		end
	end

	function w.ask(input)
		active = uuid()
		user(active, input)
	end
	function w.abandon()
		w.hold(RESET_MS)
		interrupt = { id = uuid() }
		w.send({ type = "control_request", request_id = interrupt.id, request = { subtype = "interrupt" } })
	end
	function w.receive(msg)
		if msg.type == "control_request" then
			w.fail("Unexpected Claude permission request", "exit")
		elseif reset then
			handle_reset(msg)
		elseif interrupt then
			handle_interrupt(msg)
		elseif not active or (msg.user_message_uuid and msg.user_message_uuid ~= active) then
			return
		elseif msg.type == "result" then
			w.hold(RESET_MS)
			w.finish(msg, nil, nil, report(msg))
			clear()
		elseif msg.type == "stream_event" and msg.event and msg.event.delta then
			w.delta(msg.event.delta.text)
		elseif msg.type == "system" and msg.subtype == "api_retry" and msg.error_status == 429 then
			w.abandon()
			w.finish(nil, "claude is rate limited", "limited")
		end
	end
	return w
end
return M
