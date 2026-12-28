-- Run inside a real Neovim event loop so Insert mode and autocmds behave normally.
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.opt.swapfile = false
vim.opt.showmode = false
local api = vim.api
local m8 = require("m8")
local providers = require("m8.providers")
local context = require("m8.context")
local ns = api.nvim_get_namespaces().m8
local count = 0

local function eq(actual, expected)
	assert(vim.deep_equal(actual, expected), "Expected " .. vim.inspect(expected) .. ", got " .. vim.inspect(actual))
	count = count + 1
end

local function pause(ms)
	coroutine.yield(ms or 15)
end

local function wait_for(check)
	for _ = 1, 100 do
		if check() then
			return
		end
		pause()
	end
	error("Timed out waiting for state. " .. m8.status())
end

local function type_keys(keys)
	api.nvim_input(keys)
	pause()
end

local function ghost()
	local marks = api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })
	local details = marks[1] and marks[1][4]
	if details and details.virt_text_pos == "inline" then
		return details.virt_text[1][1]
	end
end

local function run()
	local dir = vim.fn.tempname()
	vim.fn.mkdir(dir, "p", 448)
	-- Only deterministic stand-ins can run in this test, even on a logged-in machine.
	vim.env.PATH = dir
	local shell = vim.fn.exepath("/bin/sh")
	if shell == "" then
		shell = vim.o.shell
	end
	for _, name in ipairs({ "codex", "claude" }) do
		vim.fn.writefile({
			"#!" .. shell,
			[[while IFS= read -r line; do last=$line; done]],
			[[printf '%s\n' "$last" > "$M8_CAPTURE"]],
			[[printf '%s\n' "$@" > "$M8_ARGS"]],
			[[printf '%s\n' "$M8_RESULT"]],
		}, dir .. "/" .. name)
		vim.fn.setfperm(dir .. "/" .. name, "rwx------")
	end
	vim.env.M8_CAPTURE = dir .. "/context"
	vim.env.M8_ARGS = dir .. "/args"
	vim.env.M8_RESULT = vim.json.encode({ text = "alpha + beta\nend", why = "Sum both inputs" })
	local notices = {}
	vim.notify = function(message)
		table.insert(notices, message)
	end
	vim.keymap.set("i", "<Tab>", "existing")
	m8.setup({ keymaps = { accept = "<Tab>" } })
	eq(vim.fn.maparg("<Tab>", "i"), "existing")
	m8.setup({ models = { claude = "haiku" } })
	eq(vim.fn.exists(":M8"), 2)
	eq(providers.decode("bad"), nil)
	eq(providers.decode('```json\n{"text":"ok"}\n```').text, "ok")
	eq(providers.decode(vim.json.encode({ text = string.rep("x\n", 42) })), nil)
	eq(providers.decode('{"text":"a\\u001b"}'), nil)
	eq(providers.decode(vim.json.encode({ text = string.rep("a", 4097) })), nil)
	eq(providers.decode('{"text":"  ok  "}').text, "  ok  ")
	api.nvim_buf_set_name(0, dir .. "/.env.local")
	eq(context.allowed(0), false)
	api.nvim_buf_set_name(0, dir .. "/sample.lua")
	vim.bo.filetype = "lua"
	api.nvim_buf_set_lines(0, 0, -1, false, { string.rep("x", 7000), "λ", string.rep("y", 3000) })
	eq(context.capture(context.position()), nil)
	api.nvim_win_set_cursor(0, { 2, 0 })
	eq(context.capture(context.position()), { language = "lua", prefix = "", suffix = "λ" })
	api.nvim_buf_set_lines(0, 0, -1, false, { "-- λ", "return ()", "-- tail" })
	api.nvim_win_set_cursor(0, { 2, 7 })
	vim.cmd("M8 suggest")
	wait_for(ghost)
	eq(ghost(), "alpha + beta")
	eq(api.nvim_get_current_line(), "return ()")
	local captured = vim.json.decode(vim.fn.readfile(vim.env.M8_CAPTURE)[1])
	eq(captured, { language = "lua", prefix = "-- λ\nreturn (", suffix = ")\n-- tail" })
	local cmd = vim.fn.readfile(vim.env.M8_ARGS)
	eq(cmd[1], "exec")
	eq(vim.tbl_contains(cmd, "read-only"), true)
	m8.why()
	eq(notices[#notices], "m8 · Sum both inputs")
	type_keys("<M-w>")
	eq(api.nvim_get_current_line(), "return (alpha)")
	eq(ghost(), " + beta")
	type_keys("<M-l>")
	eq(ghost(), nil)
	eq(api.nvim_buf_get_lines(0, 0, -1, false), { "-- λ", "return (alpha + beta", "end)", "-- tail" })
	eq(api.nvim_win_get_cursor(0), { 3, 3 })
	vim.cmd("M8 provider claude")
	vim.env.M8_RESULT = vim.json.encode({ text = "猫" })
	type_keys("<M-s>")
	wait_for(ghost)
	eq(ghost(), "猫")
	local args = vim.fn.readfile(vim.env.M8_ARGS)
	eq(vim.tbl_contains(args, "haiku"), true)
	eq(vim.tbl_contains(args, "--restricted"), true)
	eq(args[vim.fn.index(args, "--tools") + 2], "")
	type_keys("<M-]>")
	eq(ghost(), nil)
	vim.env.M8_RESULT = "Invalid output"
	m8.suggest()
	wait_for(function()
		return m8.status():match("Expected a JSON object")
	end)
	eq(ghost(), nil)
	local requests = {}
	providers.request = function(provider, _, input, _, done)
		local r = { provider = provider, input = input, done = done }
		table.insert(requests, r)
		return function()
			r.cancelled = true
		end
	end
	m8.suggest()
	vim.cmd("M8 provider codex")
	eq(requests[1].cancelled, true)
	m8.suggest()
	requests[2].done({ text = "fresh" })
	requests[1].done({ text = "stale" })
	eq(ghost(), "fresh")
	type_keys("<Left>")
	eq(ghost(), nil)
	m8.suggest()
	type_keys("x")
	eq(requests[3].cancelled, true)
	requests[3].done({ text = "late" })
	eq(ghost(), nil)
	m8.setup({ auto = true, debounce_ms = 100 })
	type_keys("x")
	type_keys("x")
	eq(#requests, 3)
	wait_for(function()
		return #requests == 4
	end)
	eq(requests[4].provider, "codex")
	requests[4].done({ text = "\n  next()" })
	eq(m8.accept_word(), true)
	eq(ghost(), "()")
	type_keys("<Esc>")
	eq(ghost(), nil)
	type_keys("a")
	m8.suggest()
	type_keys("<Esc>")
	eq(requests[5].cancelled, true)
	type_keys("a")
	type_keys("y")
	wait_for(function()
		return #requests == 6
	end)
	requests[6].done(nil, "provider offline")
	eq(m8.status():find("auto off", 1, true) ~= nil, true)
	type_keys("<Esc>")
	m8.setup({ keymaps = false })
	eq(vim.fn.maparg("<M-s>", "i"), "")
	print(("m8 passed %d assertions"):format(count))
end

local task = coroutine.create(run)
local function step()
	local ok, delay = coroutine.resume(task)
	if not ok then
		io.stderr:write(debug.traceback(task, tostring(delay)) .. "\n")
		vim.cmd("cquit 1")
	elseif coroutine.status(task) == "dead" then
		vim.cmd("qa!")
	else
		vim.defer_fn(step, delay)
	end
end
vim.schedule(step)
