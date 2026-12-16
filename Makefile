.PHONY: test lint

test:
	@# The files run at the same time: each works in its own temp dir. Output is printed in file order.
	@d="$$(mktemp -d)"; fail=0; \
	for t in tests/*.sh; do [ -e "$$t" ] || continue; bash "$$t" > "$$d/$$(basename "$$t")" 2>&1 & echo "$$! $$t" >> "$$d/pids"; done; \
	while read -r pid t; do wait "$$pid" || fail=1; echo "== $$t"; cat "$$d/$$(basename "$$t")"; done < "$$d/pids"; \
	rm -rf "$$d"; exit $$fail

lint:
	shellcheck bin/* extras/bin-wrapper tests/*.sh
	@# Claude Code replaces $$0, $$1, ... in a command or skill file with the invocation's arguments
	@if grep -nE '\$$[0-9]' commands/*.md skills/*/SKILL.md; then echo 'lint: a positional $$N in a command or skill file is replaced with an argument at load time; write it another way'; exit 1; fi
