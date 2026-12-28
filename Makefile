.PHONY: test fmt fmt-check

test:
	nvim --clean --headless -i NONE -n -c 'luafile tests/run.lua'

fmt:
	stylua lua tests examples

fmt-check:
	stylua --check lua tests examples
