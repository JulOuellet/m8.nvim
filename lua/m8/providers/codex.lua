local M = {
	name = "codex",
	version = "0.180.0",
	model = "gpt-5.6-luna",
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

function M.worker(opts)
	local w = { argv = { "codex", "app-server", "--stdio", "-c", 'web_search="disabled"', "-c", "mcp_servers={}" } }
	local initialized, serial, thread, answer, input
	local function call(method, params)
		serial = (serial or 0) + 1
		w.send({ id = serial, method = method, params = params })
	end
	local function start()
		call("thread/start", {
			ephemeral = true,
			approvalPolicy = "never",
			sandbox = "read-only",
			model = opts.model or nil,
			config = { web_search = "disabled", model_reasoning_effort = opts.effort or nil },
		})
	end
	function w.ask(source)
		input = source
		thread, answer = nil, nil
		if initialized then
			start()
		else
			call("initialize", { clientInfo = { name = "m8_nvim", version = "0.1.0" } })
		end
	end
	function w.receive(msg)
		if msg.id and msg.method then
			-- No approvals, tools, or interactive requests in completion mode.
			w.send({ id = msg.id, error = { code = -32601, message = "Unsupported in m8" } })
		elseif msg.id and msg.id == serial then
			if msg.error then
				w.fail("Codex rejected request", "exit")
				return
			end
			if not initialized then
				initialized = true
				w.send({ method = "initialized" })
				start()
			elseif not thread then
				thread = msg.result.thread.id
				call("turn/start", {
					threadId = thread,
					input = { { type = "text", text = input } },
					effort = opts.effort or nil,
					outputSchema = vim.json.decode(opts.schema),
				})
			end
		elseif thread and msg.params and msg.params.threadId == thread then
			local p = msg.params
			if msg.method == "item/agentMessage/delta" then
				w.delta(p.delta)
			elseif msg.method == "item/completed" and p.item.type == "agentMessage" then
				answer = p.item.text
			elseif msg.method == "turn/completed" then
				if p.turn.status ~= "completed" then
					w.fail("Codex turn failed", "exit")
					return
				end
				call("thread/unsubscribe", { threadId = thread })
				local result = answer
				thread, answer, input = nil, nil, nil
				w.finish(result or "")
			end
		end
	end
	return w
end

return M
