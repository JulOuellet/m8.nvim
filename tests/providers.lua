local function install(name, script)
	lua("fake(...)", name, script)
end

case("CLI discovery, health and explicit preference", function()
	install(
		"claude",
		[[case "$1" in
	--version) echo '2.1.358 (Claude Code)' ;;
	auth) echo '{"loggedIn":true}' ;;
	esac]]
	)
	lua("M.setup()")
	eq(lua("return require('m8.state').provider"), "claude")
	eq(lua("return require('m8.health').inspect('claude').status"), "signed in")
	eq(lua("return require('m8.health').inspect('codex').status"), "missing")
	lua([[vim.cmd("M8 provider codex")]])
	eq(lua("return M.status():find('Missing CLI')~=nil"), true)
	install(
		"codex",
		[[case "$1" in
	--version) echo 'codex-cli 0.180.0' ;;
	login) echo 'Logged in using ChatGPT' >&2 ;;
	esac]]
	)
	eq(lua("return require('m8.health').inspect('codex').status"), "signed in")
	eq(lua("return P.resolve('auto')"), "codex")
end)

case("bounded JSON, code fences and Claude envelope", function()
	for _, output in ipairs({
		"bad",
		'{"text":"a\\u001b"}',
		vim.json.encode({ text = string.rep("a", 4097) }),
		vim.json.encode({ text = string.rep("a\n", 42) }),
		"Sure! {}",
	}) do
		eq(lua("return P.decode(...)==nil", output), true)
	end
	for _, output in ipairs({
		'{"text":" ok "}',
		'```json\n{"text":" ok "}\n```',
		'```\n{"text":" ok "}\n```',
		'{"structured_output":{"text":" ok "}}',
	}) do
		eq(lua("return P.decode(...).text", output), " ok ")
	end
end)

local record = [[
printf '%s\n' "$@" > "$PATH/argv"
while IFS= read -r line; do last=$line; done
printf '%s\n' "$last" > "$PATH/input"
]]
local function exec_reply(value)
	local item = { type = "agent_message", text = vim.json.encode(value) }
	return record
		.. ("printf '%%s\n' '%s' '%s'"):format(
			vim.json.encode({ type = "item.completed", item = item }),
			vim.json.encode({
				type = "turn.completed",
				usage = { input_tokens = 12, cached_input_tokens = 3, output_tokens = 4 },
			})
		)
end

case("actual subprocess argv, stdin, schema, models and structured output", function()
	install("codex", exec_reply({ text = "reply" }))
	install(
		"claude",
		record
			.. [[printf '%s\n' '{"type":"result","usage":{"input_tokens":2,"output_tokens":5,"cache_read_input_tokens":3,"cache_creation_input_tokens":4},"total_cost_usd":0.015,"result":"```json\n{\"text\":\"猫\"}\n```"}']]
	)
	lua([[M.setup({persistent=false,models={codex="demo"},effort={codex="medium"}})]])
	keys("ireturn <M-s>")
	wait_for("mark()=='reply'")
	eq(lua([[local s=require("m8.usage").get("codex");return {s.reports,s.input,s.output,s.prices}]]), { 1, 12, 4, 0 })
	local args = lua([[return vim.fn.readfile(D.."/argv")]])
	for _, flag in ipairs({ "exec", "--json", "read-only", "--output-schema", "--ignore-user-config", "demo", "medium" }) do
		eq(vim.tbl_contains(args, flag), true)
	end
	eq(lua([[return vim.json.decode(vim.fn.readfile(D.."/input")[1]).prefix]]), "return ")
	eq(
		lua(
			[[local args=vim.fn.readfile(D.."/argv");return vim.fn.filereadable(args[vim.fn.index(args,"--output-schema")+2])]]
		),
		1
	)
	lua([[M.provider("claude");M.suggest()]])
	wait_for("mark()=='猫'")
	eq(
		lua([[local s=require("m8.usage").get("claude");return {s.reports,s.input,s.output,s.prices,s.usd}]]),
		{ 1, 9, 5, 1, 0.015 }
	)
	local ca = lua([[return vim.fn.readfile(D.."/argv")]])
	for _, flag in ipairs({
		"haiku",
		"--restricted",
		"--system-prompt",
		"--no-session-persistence",
		"--disable-slash-commands",
	}) do
		eq(vim.tbl_contains(ca, flag), true)
	end
	eq(vim.tbl_contains(ca, "--bare"), false)
	eq(ca[vim.fn.index(ca, "--tools") + 2], "")
	keys("<M-]>")
	wait_for("mark()==nil")
end)

local function process(script, ms)
	install("codex", script)
	lua(
		[[
		M.setup({provider="codex",persistent=false})
		start=vim.uv.hrtime()
		count=0
		cancel=P.request("codex",nil,{},...,function(_,reason,kind)
			count=count+1
			elapsed=(vim.uv.hrtime()-start)/1e6
			failure=kind
			message=reason
		end)
	]],
		ms
	)
end

case("nonzero exit redacts stderr", function()
	process([[echo 'sensitive prompt' >&2;exit 1]], 1000)
	wait_for("count>0")
	eq(lua("return failure"), "exit")
	eq(lua([[return message:find("sensitive")==nil]]), true)
end)

case("signal exit is distinct from malformed output", function()
	process("kill -9 $$", 1000)
	wait_for("count>0")
	eq(lua("return failure"), "signal")
end)

case("deadline wins over a process trapping TERM", function()
	process(
		[[trap 'exit 143' TERM
"$M8_SLEEP" 1 & wait]],
		70
	)
	wait_for("count>0")
	eq(lua("return failure"), "timeout")
end)

case("uncooperative child is stopped and completion fires once", function()
	process(
		[[trap '' TERM
echo $$ > "$M8_TESTDIR/pid"
exec "$M8_SLEEP" 3]],
		500
	)
	wait_for("count>0")
	eq(lua("return failure"), "timeout")
	eq(lua("return elapsed<1000"), true)
	wait_for([[not vim.uv.kill(tonumber(vim.fn.readfile(D.."/pid")[1]),0)]])
	eq(lua("return (vim.uv.hrtime()-start)/1e6 < 1350"), true)
	eq(lua("return count"), 1)
end)

case("explicit cancellation resolves once", function()
	process([[exec "$M8_SLEEP" 2]], 500)
	lua("cancel();cancel()")
	wait_for("count>0")
	eq(lua("return {failure,count}"), { "cancelled", 1 })
end)

-- Stand-ins hold the reply to any source containing "slow" until interrupted,
-- then emit it late, so that a leaked stale reply would be visible.
local codex = [=[
echo $$ >> "$PATH/workers"
reply() {
	for n in 4 17; do
		echo "{\"method\":\"thread/tokenUsage/updated\",\"params\":{\"threadId\":\"$1\",\"tokenUsage\":{\"total\":{\"inputTokens\":$n,\"outputTokens\":2}}}}"
	done
	echo "{\"method\":\"item/agentMessage/delta\",\"params\":{\"threadId\":\"$1\",\"delta\":\"{\\\"text\\\":\\\"hel\"}}"
	echo "{\"method\":\"item/completed\",\"params\":{\"threadId\":\"$1\",\"item\":{\"type\":\"agentMessage\",\"text\":\"{\\\"text\\\":\\\"$2\\\"}\"}}}"
	echo "{\"method\":\"turn/completed\",\"params\":{\"threadId\":\"$1\",\"turn\":{\"status\":\"completed\"}}}"
}
while IFS= read -r msg; do
	id=${msg#*\"id\":}; id=${id%%[,\}]*}
	th=${msg#*\"threadId\":\"}; th=${th%%\"*}
	case "$msg" in
	*'"method":"initialize"'*) echo "{\"id\":$id,\"result\":{}}" ;;
	*thread/start*) n=$((n+1)); echo "{\"id\":$id,\"result\":{\"thread\":{\"id\":\"t$n\"}}}" ;;
	*turn/start*)
		echo "{\"id\":$id,\"result\":{\"turn\":{\"id\":\"u\"}}}"
		case "$msg" in
		*slow*) ;;
		*limited*) echo "{\"method\":\"error\",\"params\":{\"threadId\":\"$th\",\"willRetry\":true,\"error\":{\"codexErrorInfo\":{\"responseStreamDisconnected\":{\"httpStatusCode\":429}}}}}" ;;
		*) reply "$th" hello ;;
		esac ;;
	*turn/interrupt*) echo "{\"id\":$id,\"result\":{}}"; reply "$th" stale ;;
	esac
done
]=]

local claude = [=[
printf '%s\n' "$@" > "$PATH/argv"
exec "$M8_NVIM" --clean --headless -i NONE -n -l "$M8_FIXTURE"
]=]

local function worker(name)
	install(name, name == "codex" and codex or claude)
	lua(
		[[
		M.setup({provider=...,persistent=true})
		vim.env.M8_NVIM=vim.v.progpath
		vim.env.M8_FIXTURE=vim.fn.getcwd().."/tests/fixtures/claude.lua"
		function lines(name)
			local path=D.."/"..name
			return vim.fn.filereadable(path)==1 and #vim.fn.readfile(path) or 0
		end
		events={}
		function ask(prefix,timeout,after)
			return P.request(require("m8.state").provider,nil,{prefix=prefix or ""},timeout or 4000,function(res,err,kind)
				table.insert(events,res and res.text or kind or err)
				if after then after() end
			end,function(text) table.insert(events,text) end)
		end
	]],
		name
	)
end
for _, name in ipairs({ "codex", "claude" }) do
	case(name .. " worker streams partials, is reused and stops on setup", function()
		worker(name)
		lua("ask()")
		wait_for("#events>=2")
		lua("ask()")
		wait_for("#events>=4")
		eq(lua("return events"), { "hel", "hello", "hel", "hello" })
		eq(lua([[return #vim.fn.readfile(D.."/workers")]]), 1)
		lua("M.setup()")
		wait_for([[not vim.uv.kill(tonumber(vim.fn.readfile(D.."/workers")[1]),0)]])
	end)

	case(name .. " worker survives cancellation without leaking the stale reply", function()
		worker(name)
		lua([[ask("slow")();ask("slow")()]])
		lua([[cancel=ask("slow")]])
		if name == "claude" then
			wait_for('lines("requests")>=2')
		else
			lua("vim.wait(80)")
		end
		lua("cancel();cancel();ask()")
		wait_for("#events>=2")
		lua("vim.wait(80)")
		eq(lua("return events"), { "hel", "hello" })
		eq(lua([[return #vim.fn.readfile(D.."/workers")]]), 1)
	end)

	case(name .. " worker reports a rate limit at once and stays usable", function()
		worker(name)
		lua([[ask("limited")]])
		wait_for("#events==1")
		lua("ask()")
		wait_for("#events>=3")
		eq(lua("return events"), { "limited", "hel", "hello" })
		eq(lua([[return #vim.fn.readfile(D.."/workers")]]), 1)
	end)
end

case("a crashing worker is not respawned on every InsertEnter", function()
	install("codex", 'echo $$ >> "$PATH/workers"; exit 3')
	lua([[M.setup({provider="codex",auto=true,persistent=true});A.nvim_buf_set_name(0,D.."/example.lua")]])
	keys("i<Esc>")
	lua("vim.wait(100)")
	keys("i<Esc>i<Esc>")
	lua("vim.wait(100)")
	eq(lua([[return #vim.fn.readfile(D.."/workers")]]), 1)
end)

for _, name in ipairs({ "codex", "claude" }) do
	case(name .. " warms without sending source and respects buffer lifetime", function()
		install(
			name,
			[=[
			echo $$ >> "$PATH/workers"
			while IFS= read -r msg; do
				printf '%s\n' "$msg" >> "$PATH/input"
			done
		]=]
		)
		lua([[M.setup({provider=...,persistent=true});A.nvim_buf_set_name(0,D.."/example.lua")]], name)
		keys("i<Esc>")
		lua("vim.wait(80)")
		eq(lua([[return vim.fn.filereadable(D.."/workers")]]), 0)
		lua([[vim.cmd("M8 auto on");vim.b.m8_disable=true]])
		keys("i<Esc>")
		lua("vim.wait(80)")
		eq(lua([[return vim.fn.filereadable(D.."/workers")]]), 0)
		lua([[vim.b.m8_disable=nil;A.nvim_buf_set_lines(0,0,-1,false,{"PRIVATE_MARKER"})]])
		keys("i<Esc>i<Esc>")
		wait_for([[vim.fn.filereadable(D.."/workers")==1]])
		lua([[vim.cmd("enew!")]])
		lua("vim.wait(300)")
		eq(lua([[return vim.uv.kill(tonumber(vim.fn.readfile(D.."/workers")[1]),0)==0]]), name == "codex")
		eq(lua([[return #vim.fn.readfile(D.."/workers")]]), 1)
		eq(
			lua(
				[[return vim.fn.filereadable(D.."/input")==0 or not table.concat(vim.fn.readfile(D.."/input")):find("PRIVATE_MARKER")]]
			),
			true
		)
	end)
end

case("Claude resets a warm process between every suggestion", function()
	worker("claude")
	for i = 1, 21 do
		lua("ask()")
		wait_for("#events>=" .. 2 * i)
	end
	wait_for('lines("resets")==21')
	eq(lua('return lines("workers")'), 1)
	local args = lua('return vim.fn.readfile(D.."/argv")')
	for _, flag in ipairs({ "--restricted", "--strict-mcp-config", "--no-session-persistence", "--system-prompt" }) do
		eq(vim.tbl_contains(args, flag), true)
	end
	eq(args[vim.fn.index(args, "--tools") + 2], "")
	eq(vim.tbl_contains(args, "--disable-slash-commands"), false)
end)

for _, mode in ipairs({ "unconfirmed", "mismatch", "failed", "exit", "noack" }) do
	case("Claude replaces an unsafe session before the next input: " .. mode, function()
		worker("claude")
		lua(
			[[
			local mode=...
			if mode=="noack" then
				ask(mode)()
				ask("second")
			else
				ask(mode,nil,function() ask("second") end)
			end
		]],
			mode
		)
		local expected = mode == "noack" and 2 or 4
		wait_for("#events>=" .. expected)
		eq(lua('return lines("workers")'), 2)
		eq(lua('return lines("requests")'), 2)
		eq(lua("return events[#events]"), "hello")
	end)
end

case("Claude retains the cancel handle after replacing a worker", function()
	worker("claude")
	lua([[ask("unconfirmed",nil,function() cancel=ask("slow") end)]])
	wait_for('lines("requests")==2')
	lua([[cancel();ask("final")]])
	wait_for("#events==4")
	eq(lua("return events"), { "hel", "hello", "hel", "hello" })
	eq(lua('return lines("workers")'), 2)
end)

case("Claude cancels queued source and respects its original deadline", function()
	worker("claude")
	lua([[ask("hang")]])
	wait_for('lines("resets")==1')
	lua([[ask("discard")();ask("expired",60)]])
	wait_for("#events==3")
	eq(lua("return events"), { "hel", "hello", "timeout" })
	eq(lua('return lines("requests")'), 1)
end)

case("one-shot Ask sends the cursor line and requests the edit schema", function()
	install("codex", exec_reply({ type = "edit", replace = "old", text = "first\nsecond", why = "expanded" }))
	lua([[M.setup({persistent=false,provider="codex"})]])
	keys("iold<M-a>")
	wait_for([[vim.bo.buftype=="nofile"]])
	keys("expand this<CR>")
	wait_for("mark()=='- '")
	eq(lua([[return vim.json.decode(vim.fn.readfile(D.."/input")[1]).cursor_line]]), "old")
	eq(
		lua([[
		local args=vim.fn.readfile(D.."/argv")
		local path=args[vim.fn.index(args,"--output-schema")+2]
		return vim.json.decode(vim.fn.readfile(path)[1]).required
	]]),
		{ "text", "why", "replace", "type" }
	)
	keys("<M-l>")
	wait_for("line()=='second'")
	keys("<Esc>u")
	eq(lua([[return A.nvim_buf_get_lines(0,0,-1,false)]]), { "old" })
end)

for _, provider in ipairs({ "codex", "claude" }) do
	case(provider .. " counts one usage summary per worker turn", function()
		worker(provider)
		keys("i<M-s>")
		wait_for([[mark()=="hello"]])
		keys("<M-l><M-s>")
		wait_for([[mark()=="hello"]])
		eq(
			lua(
				[[local s=require("m8.usage").get(...);return {s.manual,s.reports,s.input,s.output,s.prices}]],
				provider
			),
			{ 2, 2, 34, 4, provider == "claude" and 2 or 0 }
		)
	end)
end

case("interactive requests leave the warm completion worker intact", function()
	worker("codex")
	lua([[ask()]])
	wait_for("#events==2")
	lua([[P.request("codex", "other", {instruction="explain"}, 3000, function() finished=true end)]])
	wait_for("finished")
	lua([[ask()]])
	wait_for("#events==4")
	eq(lua('return lines("workers")'), 2)
end)
