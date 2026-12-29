-- A stateful peer. Reject any second input on a dirty conversation.
local dir = vim.env.M8_TESTDIR
local function log(name, line)
	vim.fn.writefile({ line }, dir .. "/" .. name, "a")
end
local function emit(msg)
	io.write(vim.json.encode(msg), "\n")
	io.flush()
end
local function reply(id, text)
	emit({ type = "stream_event", event = { delta = { text = '{"text":"hel' } } })
	emit({
		type = "result",
		subtype = "success",
		user_message_uuid = id,
		result = vim.json.encode({ text = text }),
		usage = { input_tokens = 17, output_tokens = 2 },
		total_cost_usd = 0.007,
	})
end
local pid = tostring(vim.fn.getpid())
local active, mode
log("workers", pid)
for line in io.lines() do
	local msg = vim.json.decode(line)
	if msg.type == "control_request" then
		assert(msg.request.subtype == "interrupt")
		if mode ~= "noack" then
			local ack = { type = "control_response", response = { request_id = msg.request_id, subtype = "success" } }
			if mode == "limited" then
				emit(ack)
			end
			reply(active, "stale")
			if mode ~= "limited" then
				emit(ack)
			end
		end
	elseif msg.message.content == "/clear" then
		assert(active)
		log("resets", pid)
		if mode == "exit" then
			break
		end
		if mode ~= "unconfirmed" then
			emit({
				type = "conversation_reset",
				trigger = "clear",
				user_message_uuid = mode == "mismatch" and active or msg.uuid,
			})
		end
		if mode ~= "hang" then
			emit({ type = "result", subtype = "success", is_error = mode == "failed", user_message_uuid = msg.uuid })
		end
		active = nil
	else
		assert(not active, "received another prompt before /clear")
		mode = vim.json.decode(msg.message.content).prefix
		active = assert(msg.uuid)
		log("requests", pid .. " " .. mode)
		if mode == "limited" then
			emit({ type = "system", subtype = "api_retry", error_status = 429 })
		elseif mode ~= "slow" and mode ~= "noack" then
			reply(active, "hello")
		end
	end
end
