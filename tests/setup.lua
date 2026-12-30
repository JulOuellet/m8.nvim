case("plugin loads without setup, completion and no CLI", function()
	eq(lua("return vim.fn.exists(':M8')"), 2)
	eq(lua("return vim.fn.getcompletion('M8 pro','cmdline')"), { "provider" })
	eq(lua("return vim.fn.getcompletion('M8 provider cl','cmdline')"), { "claude" })
	eq(lua("return vim.fn.getcompletion('M8 auto of','cmdline')"), { "off" })
	eq(lua("return #vim.fn.getcompletion('M8 status ','cmdline')"), 0)
	keys("i<M-s>")
	wait_for("M.status():find('missing from PATH')")
	eq(lua("return mark() or false"), false)
end)

case("Normal and Insert defaults work without setup", function()
	for key, name in pairs({ a = "ask", c = "chat", e = "edit", q = "question", n = "new", u = "usage", x = "context" }) do
		local map = lua([[return vim.fn.maparg("<leader>m"..(...),"n",false,true)]], key)
		eq(map.rhs, "<Plug>(m8-" .. name .. ")")
		eq(vim.startswith(map.desc, "m8 · "), true)
		eq(lua([[return vim.fn.maparg("<leader>m"..(...),"i")]], key), "")
	end
	eq(lua([[return vim.fn.maparg("<M-a>","n")]]), "")
	eq(lua([[return vim.fn.maparg("<M-c>","n")]]), "")
	eq(lua([[return vim.fn.maparg("<M-c>","i")]]), "<Plug>(m8-chat)")
	keys("\\mu")
	wait_for("#A.nvim_list_wins()==2")
	keys("q")
	keys("i<M-c>")
	wait_for([[vim.bo.buftype=="prompt"]])
end)

case("custom leader, per-mode overrides and skipped defaults survive setup", function()
	lua([[
	vim.g.mapleader=" "
	vim.keymap.set("n","<Space>au","foreign")
	M.setup({prefix="<leader>a", keymaps={ask={n="<leader>?",i=false}, edit=false}})
	]])
	eq(lua([[return vim.fn.maparg("<Bslash>ma","n")]]), "")
	eq(lua([[return vim.fn.maparg("<Space>ac","n")]]), "<Plug>(m8-chat)")
	eq(lua([[return vim.fn.maparg("<Space>?","n")]]), "<Plug>(m8-ask)")
	eq(lua([[return vim.fn.maparg("<Space>aa","n")]]), "")
	eq(lua([[return vim.fn.maparg("<M-a>","i")]]), "")
	eq(lua([[return vim.fn.maparg("<Space>ae","n")]]), "")
	eq(lua([[return vim.fn.maparg("<Space>au","n")]]), "foreign")
	eq(lua([[return require("m8.keymaps").skipped]]), { "<leader>au (n, usage)" })
	lua([[M.setup({keymaps={chat={i="<M-b>"}}})]])
	eq(lua([[return vim.fn.maparg("<Space>ac","n")]]), "")
	eq(lua([[return vim.fn.maparg("<Space>mc","n")]]), "<Plug>(m8-chat)")
	eq(lua([[return vim.fn.maparg("<M-b>","i")]]), "<Plug>(m8-chat)")
	eq(lua([[return #require("m8.keymaps").skipped]]), 0)
end)

case("explicit shortcuts take priority over defaults", function()
	lua([[M.setup({keymaps={question="<leader>ma"}})]])
	eq(lua([[return vim.fn.maparg("<leader>ma","n")]]), "<Plug>(m8-question)")
	eq(lua([[return vim.fn.maparg("<M-a>","i")]]), "<Plug>(m8-ask)")
	eq(lua([[return require("m8.keymaps").skipped]]), { "<leader>ma (n, ask)" })
end)

case("commands dispatch the same actions as the mappings", function()
	for _, name in ipairs({ "ask", "chat", "edit", "question", "new", "usage", "context" }) do
		eq(
			lua(
				[[local action=...
			local called=false
			M[action]=function() called=true end
			vim.cmd("M8 "..action)
			return called]],
				name
			),
			true
		)
	end
end)

case("disabling shortcuts preserves Plug actions and custom mappings", function()
	lua([[
	vim.keymap.set("n","<leader>ma","<Plug>(m8-ask)",{desc="My ask"})
	M.setup({keymaps=false})
	vim.keymap.set("n","<leader>e","<Plug>(m8-edit)")
	]])
	eq(lua([[return vim.fn.maparg("<leader>ma","n",false,true).desc]]), "My ask")
	eq(lua([[return vim.fn.maparg("<leader>me","n")]]), "")
	eq(lua([[return vim.fn.maparg("<M-l>","i")]]), "")
	keys("\\e")
	wait_for([[vim.bo.buftype=="nofile" and C.insert()]])
end)

case("validate options and scope runtime choices", function()
	for _, opts in ipairs({
		"{provder='x'}",
		"{timeout_ms=-1}",
		"{provider='x'}",
		"{prefix=''}",
		"{prefix=false}",
		"{keymaps={ask={n=''}}}",
		"{keymaps={usage={i='<M-u>'}}}",
		"{keymaps={ask={v=false}}}",
		"{keymaps={typo='x'}}",
		"{models={claude=1}}",
	}) do
		eq(lua("return (pcall(M.setup," .. opts .. "))"), false)
	end
	lua([[M.setup({provider="codex"});vim.cmd("M8 provider claude");vim.cmd("M8 auto on")]])
	eq(lua("local x=require('m8.config').options;return {x.provider,x.auto}"), { "codex", false })
end)

case("global mapping cleanup respects local and third-party overrides", function()
	lua([[vim.keymap.set("i","<Tab>","exists");M.setup({keymaps={accept="<Tab>"}})]])
	eq(lua("return vim.fn.maparg('<Tab>','i')"), "exists")
	eq(lua("return #require('m8.keymaps').skipped"), 1)
	lua(
		[[vim.keymap.set("i","<M-s>","local",{buffer=0});vim.keymap.set("i","<M-w>","foreign");M.setup({keymaps=false})]]
	)
	eq(lua("return vim.fn.maparg('<M-s>','i')"), "local")
	lua([[vim.cmd("enew!")]])
	eq(lua("return vim.fn.maparg('<M-s>','i')"), "")
	eq(lua("return vim.fn.maparg('<M-w>','i')"), "foreign")
end)

case("Plug mapping resolves the reloaded module", function()
	lua([[package.loaded["m8"]=nil;M=require("m8");M.setup();M.suggest=function() reloaded=true end]])
	keys("i<M-s>")
	wait_for("reloaded")
end)

case("sensitive filenames, symlink directories, exclusions and byte limits", function()
	for _, name in ipairs({
		".env.local",
		"prod.env",
		"file.key",
		"prod.env.bak",
		"C:\\Users\\me\\.ssh\\key",
		"/x/.aws/config",
	}) do
		eq(lua("return not not C.sensitive(...)", name), true)
	end
	lua(
		[[vim.fn.writefile({"dummy"},D.."/.env");assert(vim.uv.fs_symlink(D.."/.env",D.."/alias"));A.nvim_buf_set_name(0,D.."/alias")]]
	)
	eq(lua("return C.allowed(0)"), false)
	lua(
		[[vim.fn.mkdir(D.."/.ssh");assert(vim.uv.fs_symlink(D.."/.ssh",D.."/link"));A.nvim_buf_set_name(0,D.."/link/new")]]
	)
	eq(lua("return C.allowed(0)"), false)
	lua([[A.nvim_buf_set_name(0,D.."/ok.lua");M.setup({exclude=function() return true end})]])
	eq(lua("return C.allowed(0)"), false)
	lua([[M.setup();A.nvim_buf_set_lines(0,0,-1,false,{string.rep("x",7000),"λ",string.rep("y",3000)})]])
	eq(lua("return C.capture(C.position())==nil"), true)
	eq(lua("A.nvim_win_set_cursor(0,{2,0});return C.capture(C.position()).suffix"), "λ")
end)

case("setup picker chooses a signed-in CLI without running a model", function()
	lua([=[fake("claude", [[case "$1" in
--version) echo '2.1.358' ;;
auth) echo '{"loggedIn":true}' ;;
*) exit 42 ;;
esac]])
	vim.ui.select=function(items,opts,accept)
		for _,item in ipairs(items) do
			if item.adapter.name=="claude" then
				label=opts.format_item(item)
				accept(item)
				return
			end
		end
	end
	vim.cmd("M8 setup")]=])
	eq(lua("return label"), "claude · signed in")
	eq(lua("return require('m8.state').provider"), "claude")
end)

case("buffer opt-out and failing exclusion predicate prevent provider calls", function()
	lua([[stub();vim.b.m8_disable=true]])
	keys("i<M-s>")
	eq(lua("return #R"), 0)
	lua([[vim.b.m8_disable=nil;M.setup({exclude=function() error("broken") end});M.suggest()]])
	eq(lua("return #R"), 0)
end)

case("routing honors provider switches without crossing model names", function()
	lua(
		[[M.setup({routes={ask={provider="claude",model="sonnet",effort="high"}, completion={provider="codex",model="fast"}}})
	S=require("m8.state")]]
	)
	eq(lua([[return {S.route("chat")}]]), { "claude", "sonnet", "high" })
	eq(lua([[return {S.route("completion")}]]), { "codex", "fast" })
	lua([[M.provider("codex")]])
	eq(lua([[return {S.route("ask")}]]), { "codex" })
	lua([[M.provider("auto")]])
	eq(lua([[return {S.route("edit")}]]), { "claude", "sonnet", "high" })
	eq(lua([[return (pcall(M.setup,{routes={ask={modle="typo"}}}))]]), false)
end)
