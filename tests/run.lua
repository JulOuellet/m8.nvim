-- Every case gets a fresh 80x24 embedded Neovim. The child can only see
-- deterministic fake CLIs. No external test framework or network is required.
local total, failed, checks = 0, 0, 0
local child
local function rpc(method, ...)
	return vim.rpcrequest(child, method, ...)
end
function lua(code, ...)
	return rpc("nvim_exec_lua", code, { ... })
end
function eq(actual, expected)
	checks = checks + 1
	assert(vim.deep_equal(actual, expected), "expected " .. vim.inspect(expected) .. ", got " .. vim.inspect(actual))
end
function wait_for(code)
	local ok = vim.wait(2200, function()
		return lua("return " .. code)
	end, 5)
	assert(ok, "timed out waiting for " .. code .. " (" .. lua("return M.status()") .. ")")
end
function keys(s)
	rpc("nvim_input", s)
	-- Let pending typeahead and main-loop events run before inspecting state.
	wait_for("vim.fn.getchar(1)==0")
end
function screen(row)
	return lua(
		[[vim.cmd.redraw()
		local s=""
		for i=1,70 do s=s..vim.fn.screenstring(...,i) end
		return vim.trim(s)]],
		row
	)
end
function case(name, run)
	total = total + 1
	local dir = vim.fn.tempname()
	vim.fn.mkdir(dir, "p", 448)
	local ok, err = xpcall(function()
		child = vim.fn.jobstart({ vim.v.progpath, "--embed", "--clean", "-n", "-i", "NONE" }, { rpc = true })
		rpc("nvim_ui_attach", 80, 24, { rgb = true })
		lua(
			[[
			D=...
			vim.env.M8_SLEEP=vim.fn.exepath("sleep")
			vim.env.PATH=D
			vim.env.M8_TESTDIR=D
			vim.env.XDG_STATE_HOME=D.."/state"
			vim.opt.rtp:prepend(vim.fn.getcwd())
			vim.cmd("runtime plugin/m8.lua")
			A=vim.api
			M=require("m8")
			P=require("m8.providers")
			C=require("m8.context")
			R={}
			function fake(name,script)
				local path=D.."/"..name
				vim.fn.writefile(vim.split("#!/bin/sh\n"..script,"\n"),path)
				assert(vim.fn.setfperm(path,"rwx------")==1)
			end
			function stub(opts)
				P.request=function(provider,_,ctx,_,done)
					local r={provider=provider,ctx=ctx,done=done}
					table.insert(R,r)
					return function() r.cancelled=true end
				end
				M.setup(opts)
				A.nvim_buf_set_name(0,D.."/example.lua")
			end
			function mark()
				local marks=A.nvim_buf_get_extmarks(0,A.nvim_get_namespaces().m8,0,-1,{details=true})
				return marks[1] and marks[1][4].virt_text[1][1]
			end
			function respond(text,why) R[#R].done({text=text,why=why}) end
			function line() return A.nvim_get_current_line() end
		]],
			dir
		)
		run()
		eq(lua("return vim.v.errmsg"), "")
	end, debug.traceback)
	if child and child > 0 then
		pcall(vim.fn.jobstop, child)
		vim.fn.jobwait({ child }, 1000)
	end
	if ok then
		print("ok " .. name)
	else
		failed = failed + 1
		io.stderr:write("FAIL " .. name .. "\n" .. err .. "\n")
	end
end

for _, suite in ipairs({ "editor", "chat", "ask", "edit", "usage", "setup", "providers", "codex" }) do
	dofile("tests/" .. suite .. ".lua")
end
print(("m8: %d cases, %d checks, %d failed"):format(total, checks, failed))
vim.cmd(failed > 0 and "cquit 1" or "qa!")
