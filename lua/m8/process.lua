-- jobstart uses ordinary stdio pipes, including for Bun-based Claude builds
-- whose output is empty over the socketpair used by vim.system on Linux.
local M = {}

function M.stop(id)
	if not id then
		return
	end
	local ok, pid = pcall(vim.fn.jobpid, id)
	if not ok or pid <= 0 then
		return
	end
	-- jobstop() immediately hides the channel from jobpid() and takes two
	-- seconds to escalate. Retain the job identity through our grace period.
	if vim.fn.has("win32") == 1 then
		pcall(vim.fn.jobstop, id)
		return
	end
	vim.uv.kill(pid, 15)
	vim.defer_fn(function()
		local alive, current = pcall(vim.fn.jobpid, id)
		if alive and current == pid then
			vim.uv.kill(pid, 9)
		end
	end, 200)
end

-- Resolve once at the deadline even if a child ignores TERM or holds a pipe open.
function M.run(argv, cwd, input, timeout, done, env)
	local finished, timer, id
	local function finish(output, err, kind)
		if finished then
			return
		end
		finished = true
		if timer and not timer:is_closing() then
			timer:close()
		end
		done(output, err, kind)
	end
	local out = ""
	local ok
	ok, id = pcall(vim.fn.jobstart, argv, {
		cwd = cwd,
		env = env,
		stdout_buffered = true,
		on_stdout = function(_, data)
			out = table.concat(data, "\n")
		end,
		on_exit = function(_, code)
			if finished then
				return
			end
			if code >= 129 and code <= 192 then
				finish(nil, argv[1] .. " stopped by signal " .. (code - 128), "signal")
			elseif code ~= 0 then
				-- Never echo stderr. Some clients include the entire prompt.
				finish(nil, ("%s exited %d. Check :checkhealth m8"):format(argv[1], code), "exit")
			else
				finish(out)
			end
		end,
	})
	if not ok or id <= 0 then
		finish(nil, "Cannot start " .. argv[1], "spawn")
		return
	end
	vim.uv.update_time()
	timer = vim.defer_fn(function()
		if finished then
			return
		end
		M.stop(id)
		finish(nil, argv[1] .. " timed out", "timeout")
	end, timeout)
	local sent = pcall(vim.fn.chansend, id, input)
	pcall(vim.fn.chanclose, id, "stdin")
	if not sent then
		M.stop(id)
		finish(nil, "Cannot write to " .. argv[1], "spawn")
	end
	return function()
		if not finished then
			M.stop(id)
			finish(nil, "Cancelled", "cancelled")
		end
	end
end

-- Health/setup only. Never display or retain account identifiers or raw CLI output.
function M.probe(argv, stderr)
	local out = ""
	local function read(_, lines)
		out = out .. table.concat(lines, "\n")
	end
	local ok, id = pcall(vim.fn.jobstart, argv, {
		stdout_buffered = true,
		stderr_buffered = true,
		on_stdout = read,
		on_stderr = stderr and read or nil,
	})
	if not ok or id <= 0 then
		return nil
	end
	pcall(vim.fn.chanclose, id, "stdin")
	local code = vim.fn.jobwait({ id }, 3000)[1]
	if code < 0 then
		M.stop(id)
	end
	if code == 0 then
		return vim.trim(out)
	end
end
return M
