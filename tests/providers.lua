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
case("actual subprocess argv, stdin, schema, models and structured output", function()
	install("codex", record .. [[echo '{"text":"reply"}']])
	install("claude", record .. [[echo '{"type":"result","structured_output":{"text":"猫"}}']])
	lua([[M.setup({models={codex="demo"},effort={codex="medium"}})]])
	keys("ireturn <M-s>")
	wait_for("mark()=='reply'")
	local args = lua([[return vim.fn.readfile(D.."/argv")]])
	for _, flag in ipairs({ "exec", "read-only", "--output-schema", "--ignore-user-config", "demo", "medium" }) do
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
	local ca = lua([[return vim.fn.readfile(D.."/argv")]])
	for _, flag in ipairs({ "haiku", "--restricted", "--json-schema", "--no-session-persistence" }) do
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
local claude = [[
echo $$ >> "$PATH/workers"
while IFS= read -r msg; do
	echo '{"type":"stream_event","event":{"delta":{"partial_json":"{\"text\":\"hel"}}}'
	echo '{"type":"result","structured_output":{"text":"hello"}}'
done
]]
for _, name in ipairs({ "codex", "claude" }) do
	case(name .. " persistent session streams partials, reuses the process and retires it", function()
		install(name, name == "codex" and codex or claude)
		lua(
			[[
			M.setup({provider=...,persistent=true})
			events={}
			function ask()
				P.request(require("m8.state").provider,nil,{},1000,function(res,err)
					table.insert(events,res and res.text or err)
				end,function(text) table.insert(events,text) end)
			end
			ask()
		]],
			name
		)
		wait_for("#events>=2")
		lua("ask()")
		wait_for("#events>=4")
		eq(lua("return events"), { "hel", "hello", "hel", "hello" })
		eq(lua([[return #vim.fn.readfile(D.."/workers")]]), 1)
		lua("M.setup()")
		wait_for([[not vim.uv.kill(tonumber(vim.fn.readfile(D.."/workers")[1]),0)]])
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
