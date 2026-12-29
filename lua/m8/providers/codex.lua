local M = {
	name = "codex",
	version = "0.180.0",
	model = "gpt-6-luna",
	effort = "low",
	login = { "codex", "login" },
	auth = { "codex", "login", "status" },
	auth_stderr = true,
	install = "https://developers.openai.com/codex/cli/",
}

function M.authenticated(out)
	return out:lower():find("logged in", 1, true) ~= nil and not out:lower():find("not logged in", 1, true)
end

function M.command(opts)
	local argv = {
		"codex",
		"exec",
		"--json",
		"--ephemeral",
		"--skip-git-repo-check",
		"--ignore-user-config",
		"--sandbox",
		"read-only",
		"--web-search",
		"disabled",
		"--no-subagents",
		"--color",
		"never",
		"--output-schema",
		opts.schema_path,
	}
	if opts.model then
		vim.list_extend(argv, { "--model", opts.model })
	end
	if opts.effort then
		vim.list_extend(argv, { "--effort", opts.effort })
	end
	table.insert(argv, "-")
	return argv
end

-- One-shot exec emits JSON Lines. Only the CLI's turn summary is usage.
function M.parse(out)
	local answer, report
	for line in out:gmatch("[^\r\n]+") do
		local ok, event = pcall(vim.json.decode, line)
		if ok and type(event) == "table" then
			if
				event.type == "item.completed"
				and type(event.item) == "table"
				and event.item.type == "agent_message"
			then
				answer = event.item.text
			elseif event.type == "turn.completed" and type(event.usage) == "table" then
				report = { input = event.usage.input_tokens, output = event.usage.output_tokens }
			end
		end
	end
	return answer, report
end

local function limited(err)
	if type(err) ~= "table" then
		return false
	end
	local info = err.codexErrorInfo
	if info == "rateLimitExceeded" or err.code == 429 then
		return true
	end
	if type(info) == "table" then
		for _, detail in pairs(info) do
			if type(detail) == "table" and detail.httpStatusCode == 429 then
				return true
			end
		end
	end
	return false
end

function M.worker(opts)
	local w = { argv = { "codex", "app-server", "--stdio", "-c", 'web_search="disabled"', "-c", "mcp_servers={}" } }
	local serial, calls = 0, {}
	-- Keep one unused thread ready while the current turn is running.
	local ready, starting, spare, queued, turn = false, false, nil, nil, nil

	-- A call without a callback is best effort, and its errors are ignored.
	local function call(method, params, done)
		serial = serial + 1
		calls[serial] = done
		w.send({ id = serial, method = method, params = params })
	end
	local function interrupt(t)
		call("turn/interrupt", { threadId = t.thread, turnId = t.id })
	end
	local function reject(err)
		if limited(err) then
			w.finish(nil, "codex is rate limited", "limited")
		else
			w.finish(nil, "Codex rejected request", "exit")
		end
	end
	local begin
	local function prepare()
		if not ready or starting or spare then
			return
		end
		starting = true
		local owner = queued
		-- An isolated thread carries only our instructions. It has no tools, no
		-- environment and none of the agent prompt, and so has far less to read.
		call("thread/start", {
			ephemeral = true,
			approvalPolicy = "never",
			sandbox = "read-only",
			model = opts.model or nil,
			baseInstructions = opts.prompt,
			developerInstructions = "",
			isolatedDynamicTools = true,
			environments = {},
			config = { web_search = "disabled", model_reasoning_effort = opts.effort or nil },
		}, function(result, err)
			starting = false
			if err then
				-- A spare may fail while an unrelated turn is still running.
				if queued then
					if owner ~= queued and not limited(err) then
						prepare()
					else
						queued = nil
						reject(err)
					end
				end
				return
			end
			spare = result.thread.id
			begin()
		end)
	end
	function begin()
		if not queued or not spare then
			return
		end
		local t = { thread = spare }
		local request = queued
		turn, spare, queued = t, nil, nil
		call("turn/start", {
			threadId = t.thread,
			input = { { type = "text", text = request.input } },
			effort = opts.effort or nil,
			outputSchema = request.schema,
		}, function(result, err)
			if err then
				call("thread/unsubscribe", { threadId = t.thread })
				if turn == t then
					turn = nil
					reject(err)
				end
				return
			end
			t.id = result.turn.id
			if t.dropped then
				interrupt(t)
			end
		end)
		prepare()
	end
	function w.start()
		call("initialize", {
			clientInfo = { name = "m8_nvim", version = "0.1.0" },
			capabilities = { experimentalApi = true },
		}, function(_, err)
			if err then
				w.fail("Codex initialization failed", "exit")
				return
			end
			ready = true
			w.send({ method = "initialized" })
			prepare()
		end)
	end
	function w.ask(input, options)
		queued = { input = input, schema = (options or opts).schema }
		prepare()
		begin()
	end
	function w.abandon()
		local t = turn
		queued, turn = nil, nil
		if t then
			t.dropped = true
			if t.id then
				interrupt(t)
			end
		end
	end
	function w.receive(msg)
		if msg.id and msg.method then
			-- No approvals, tools, or interactive requests in completion mode.
			w.send({ id = msg.id, error = { code = -32601, message = "Unsupported in m8" } })
			return
		elseif msg.id then
			local done = calls[msg.id]
			calls[msg.id] = nil
			if done then
				done(msg.result, msg.error)
			end
			return
		end
		local p = msg.params
		local live = turn and p and p.threadId == turn.thread
		if msg.method == "turn/completed" then
			call("thread/unsubscribe", { threadId = p.threadId })
			if live then
				local answer, report = turn.answer, turn.report
				turn = nil
				if p.turn.status == "completed" then
					w.finish(answer or "", nil, nil, report)
				elseif limited(p.turn.error) then
					reject(p.turn.error)
				else
					w.finish(nil, "Codex turn failed", "exit", report)
				end
			end
		elseif not live then
			return
		elseif msg.method == "thread/tokenUsage/updated" and type(p.tokenUsage) == "table" then
			-- Each m8 thread owns one turn. Notifications are cumulative.
			local total = p.tokenUsage.total
			if type(total) == "table" then
				turn.report = { input = total.inputTokens, output = total.outputTokens }
			end
		elseif msg.method == "item/agentMessage/delta" then
			w.delta(p.delta)
		elseif msg.method == "item/completed" and p.item.type == "agentMessage" then
			turn.answer = p.item.text
		elseif msg.method == "error" and limited(p.error) then
			w.abandon()
			reject(p.error)
		end
	end
	return w
end

return M
