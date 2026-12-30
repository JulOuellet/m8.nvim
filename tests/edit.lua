local function ask(lines, row, col, instruction)
	lua(
		[[
		stub()
		local code,row,col=...
		A.nvim_buf_set_lines(0,0,-1,false,code)
		A.nvim_win_set_cursor(0,{row,col})
		function contents() return A.nvim_buf_get_lines(0,0,-1,false) end
		function marks() return A.nvim_buf_get_extmarks(0,A.nvim_get_namespaces().m8,0,-1,{details=true}) end
	]],
		lines,
		row,
		col
	)
	keys("<M-a>")
	wait_for([[vim.bo.buftype=="nofile" and C.insert()]])
	keys(instruction .. "<CR>")
	wait_for("#R==1")
end
local function propose(original, text)
	lua(
		[[local original,text=...;R[#R].done(P.decode({type="edit",replace=original,text=text,why="requested edit"},true))]],
		original,
		text
	)
end

case("Ask replaces a surrounding C block and previews only changed lines", function()
	local code = {
		"int main(int argc, char **argv) {",
		"    if (argc > 1) {",
		"        puts(argv[1]);",
		"    }",
		"    return 0;",
		"}",
	}
	ask(code, 3, 12, "loop over every argument")
	propose(table.concat(code, "\n", 2, 4), "    for (int i = 1; i < argc; i++) {\n        puts(argv[i]);\n    }")
	eq(lua("return contents()"), code)
	eq(screen(2), "-     if (argc > 1) {")
	eq(screen(3), "-         puts(argv[1]);")
	eq(screen(4), "+     for (int i = 1; i < argc; i++) {")
	eq(screen(5), "+         puts(argv[i]);")
	eq(screen(6), "}")
	keys("<M-w>")
	eq(lua("return contents()"), code)
	keys("<M-?>")
	wait_for("#A.nvim_list_wins()==2")
	keys("<M-l>")
	wait_for("#marks()==0 and #A.nvim_list_wins()==1")
	eq(
		lua("return contents()"),
		{ code[1], "    for (int i = 1; i < argc; i++) {", "        puts(argv[i]);", code[4], code[5], code[6] }
	)
	eq(lua([[local s=require("m8.usage").get("codex");return {s.ask,s.accepted,s.shown}]]), { 1, 1, 1 })
	keys("<Esc>u")
	eq(lua("return contents()"), code)
end)

case("Ask anchors repeated source at the cursor and can delete lines", function()
	ask({ "same", "middle", "same", "tail" }, 3, 0, "delete this")
	propose("same", "")
	eq(screen(1), "same")
	eq(screen(3), "- same")
	keys("<M-l>")
	wait_for("#marks()==0")
	eq(lua("return contents()"), { "same", "middle", "tail" })
end)

case("Ask preserves the cursor line when inserting before and after it", function()
	ask({ "first", "call();", "last" }, 2, 3, "wrap this with logging")
	propose("call();", "start();\ncall();\nstop();")
	eq(screen(2), "+ start();")
	eq(screen(3), "call();")
	eq(screen(4), "+ stop();")
	keys("<M-l>")
	wait_for("#marks()==0")
	eq(lua("return contents()"), { "first", "start();", "call();", "stop();", "last" })
	keys("<Esc>u")
	eq(lua("return contents()"), { "first", "call();", "last" })
end)

case("Ask refuses an unrelated, ambiguous, unchanged or missing target", function()
	local code = { "other", "same", "same", "same" }
	ask(code, 3, 0, "replace this")
	for _, original in ipairs({ "other", "same\nsame", "sam", "wrong" }) do
		propose(original, "wrong result")
		eq(lua("return #marks()"), 0)
		eq(lua("return M.accept()"), false)
		keys("<M-a>")
		wait_for([[vim.bo.buftype=="nofile"]])
		keys("replace this<CR>")
		wait_for("#R>1 and #marks()>0")
	end
	propose("same", "same")
	eq(lua("return #marks()"), 0)
	eq(lua("return contents()"), code)
	eq(lua([[return P.decode({type="edit",text="oops"},true)==nil]]), true)
	eq(lua([[return P.decode({text="oops",replace="same"})==nil]]), true)
end)

case("Ask discards a diff after further typing and on dismissal", function()
	ask({ "abc" }, 1, 1, "rewrite")
	propose("abc", "first\nsecond")
	keys("<M-]>")
	eq(lua("return #marks()"), 0)
	eq(lua("return line()"), "abc")
	keys("<M-a>")
	wait_for([[vim.bo.buftype=="nofile"]])
	keys("rewrite<CR>")
	wait_for("#R==2")
	propose("abc", "first\nsecond")
	keys("f")
	wait_for("#marks()==0")
	keys("<M-l>")
	eq(lua("return line()"), "abfc")
end)

case("Ask wraps a single line even at the file boundaries", function()
	ask({ "print('猫')" }, 1, 7, "wrap this call")
	eq(lua("return R[1].ctx.cursor_line"), "print('猫')")
	propose("print('猫')", "begin()\nprint('猫')\nfinish()")
	eq(screen(1), "+ begin()")
	eq(screen(2), "print('猫')")
	eq(screen(3), "+ finish()")
	keys("<M-l>")
	wait_for("#marks()==0")
	eq(lua("return contents()"), { "begin()", "print('猫')", "finish()" })
end)

case("Ask brings additions below a low cursor into view", function()
	local code = {}
	for i = 1, 48 do
		code[i] = "line " .. i
	end
	ask(code, 46, 0, "expand this line")
	lua([[vim.fn.winrestview({topline=46-A.nvim_win_get_height(0)+1})]])
	propose("line 46", "one\ntwo\nthree")
	local bottom = lua("return A.nvim_win_get_height(0)")
	eq(screen(bottom), "+ three")
	eq(lua("return contents()"), code)
end)
