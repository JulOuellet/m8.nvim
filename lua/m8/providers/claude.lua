local M = {
	name = "claude",
	version = "2.1.358",
	model = "haiku",
	effort = "low",
	login = { "claude", "auth", "login" },
	auth = { "claude", "auth", "status", "--json" },
	install = "https://code.claude.com/docs/en/setup",
}

function M.authenticated(out)
	local ok, data = pcall(vim.json.decode, out)
	return ok and type(data) == "table" and data.loggedIn == true
end

function M.command(opts, stream)
	local argv = {
		"claude",
		"--print",
		"--no-session-persistence",
		"--restricted",
		"--strict-mcp-config",
		"--disable-slash-commands",
		"--tools",
		"",
		"--output-format",
		stream and "stream-json" or "json",
		"--json-schema",
		opts.schema,
	}
	if stream then
		vim.list_extend(argv, { "--input-format", "stream-json", "--verbose", "--include-partial-messages" })
	end
	if opts.model then
		vim.list_extend(argv, { "--model", opts.model })
	end
	if opts.effort then
		vim.list_extend(argv, { "--effort", opts.effort })
	end
	return argv
end

function M.worker(opts)
	local w = { argv = M.command(opts, true), stateful = true }
	function w.ask(input)
		w.send({ type = "user", message = { role = "user", content = opts.prompt .. input } })
	end
	function w.receive(msg)
		if msg.type == "stream_event" and msg.event and msg.event.delta then
			local d = msg.event.delta
			w.delta(d.partial_json or d.text)
		elseif msg.type == "result" then
			w.finish(msg)
		elseif msg.type == "control_request" then
			w.fail("Unexpected Claude permission request", "exit")
		end
	end
	return w
end
return M
