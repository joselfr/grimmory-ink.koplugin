# Grimmory for KOReader: development tools.
# Tests run on the PC with LuaJIT (the same interpreter as KOReader).

LUAJIT ?= luajit
PLUGIN := grimmory-ink.koplugin
DIST   := dist
KINDLE ?= /run/media/$(USER)/Kindle

.PHONY: help check test kotest screenshots zip install clean

help:
	@echo "make check    checks the syntax of every Lua file"
	@echo "make test     runs the unit tests (client, library, progress, layouts, controller)"
	@echo "make kotest   plays a full scenario in the REAL KOReader (virtual screen, writes blocked)"
	@echo "make screenshots   walks through every screen against a FAKE server and saves pictures"
	@echo "make zip      builds $(DIST)/$(PLUGIN).zip"
	@echo "make install  copies the plugin to the mounted Kindle ($(KINDLE)) and verifies the copy"
	@echo "make clean    removes $(DIST)/"

check:
	@set -e; for f in $$(find $(PLUGIN) tests -name '*.lua' | sort); do \
		$(LUAJIT) -b "$$f" /dev/null && echo "  ok   $$f"; \
	done

test: check
	@$(LUAJIT) tests/run.lua

kotest: test
	@KOTEST_TIMEOUT=$${KOTEST_TIMEOUT:-420} sh tests/ko/run.sh $${KOTEST_DIR:-/tmp/grimmory-kotest}

# Pictures of every screen, against the invented catalogue of tests/fakeserver (no real library).
# SHOTS_W / SHOTS_H / SHOTS_DPI / SHOTS_SET=short / SHOTS_LANG=fr are passed to tests/ko/shots.sh.
screenshots: test
	@sh tests/ko/shots.sh $${SHOTS_DIR:-/tmp/grimmory-shots}

zip: test
	@mkdir -p $(DIST)
	@rm -f $(DIST)/$(PLUGIN).zip
	@python3 -I -m zipfile -c $(DIST)/$(PLUGIN).zip $(PLUGIN)
	@python3 -I -m zipfile -l $(DIST)/$(PLUGIN).zip | tail -n +1 | head -30
	@echo "-> $(DIST)/$(PLUGIN).zip"

# The Kindle must be mounted (USB cable, KOReader closed). The device settings
# (settings/grimmory_ink.lua) are left untouched.
install: test
	@test -d "$(KINDLE)/koreader/plugins" || { echo "Kindle not mounted on $(KINDLE)"; exit 1; }
	@rm -rf "$(KINDLE)/koreader/plugins/$(PLUGIN)"
	@cp -r --no-preserve=mode,ownership $(PLUGIN) "$(KINDLE)/koreader/plugins/"
	@sync
	@diff -r $(PLUGIN) "$(KINDLE)/koreader/plugins/$(PLUGIN)" && echo "Plugin installed and verified on $(KINDLE)"

clean:
	@rm -rf $(DIST)
