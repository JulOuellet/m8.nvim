.PHONY: test fmt fmt-check help-tags

test:
	nvim --clean --headless -i NONE -n -c 'luafile tests/run.lua'

fmt:
	stylua lua tests examples plugin

fmt-check:
	stylua --check lua tests examples plugin

help-tags:
	nvim --clean --headless -i NONE -c "helptags doc" -c "qa!"
