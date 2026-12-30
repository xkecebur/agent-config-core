#!/usr/bin/env bash
# Validate the repository: module frontmatter, build reproducibility, and hook behaviour.
#
# Hooks are tested against real triggers, not merely executed. A guard that exits 0 without
# doing anything is exactly the failure mode this script exists to catch.
#
# Usage: scripts/validate.sh

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

pass=0
fail=0

ok() {
	printf '  ok    %s\n' "$1"
	pass=$((pass + 1))
}

no() {
	printf '  FAIL  %s\n' "$1"
	fail=$((fail + 1))
}

check() { # check <condition-result> <ok-message> <fail-message>
	if [ "$1" -eq 0 ]; then
		ok "$2"
	else
		no "$3"
	fi
}

echo "modules"
for f in core/modules/*.md; do
	name=$(basename "$f" .md)

	if ! head -1 "$f" | grep -q '^---$'; then
		no "$name: missing frontmatter"
		continue
	fi

	fm=$(sed -n '2,/^---$/p' "$f")
	declared=$(printf '%s' "$fm" | grep -m1 '^name:' | sed 's/^name:[[:space:]]*//')
	desc=$(printf '%s' "$fm" | grep -m1 '^description:' | sed 's/^description:[[:space:]]*//')
	errors=0

	if [ "$declared" != "$name" ]; then
		no "$name: frontmatter name is '$declared'"
		errors=1
	fi
	# Agent Skills spec: 1-64 chars, lowercase alphanumeric and hyphens, no leading or
	# trailing hyphen, no consecutive hyphens, and must match the directory name.
	# The agent-skills adapter emits these names verbatim, so a violation here ships a
	# skill that compliant clients are entitled to reject.
	if ! printf '%s' "$name" | grep -qE '^[a-z0-9]+(-[a-z0-9]+)*$'; then
		no "$name: not a valid Agent Skills name (lowercase, digits, single hyphens)"
		errors=1
	elif [ "${#name}" -gt 64 ]; then
		no "$name: name is ${#name} chars - Agent Skills allows 64"
		errors=1
	fi
	if [ -z "$desc" ]; then
		no "$name: missing description"
		errors=1
	elif [ "${#desc}" -lt 80 ]; then
		no "$name: description too short to be a useful retrieval signal"
		errors=1
	elif [ "${#desc}" -gt 1024 ]; then
		# 1024 is the Agent Skills hard limit, not a preference. Descriptions also cost
		# context on every request, so shorter is better well before the ceiling.
		no "$name: description is ${#desc} chars - Agent Skills allows 1024"
		errors=1
	elif ! printf '%s' "$desc" | grep -qi 'use when'; then
		no "$name: description does not say when to load it"
		errors=1
	fi

	if [ "$errors" -eq 0 ]; then
		ok "$name"
	fi
done

echo
echo "build"
if ./scripts/build.sh >/dev/null 2>&1; then
	count=$(find dist -type f | wc -l | tr -d ' ')
	check "$([ "$count" -gt 0 ] && echo 0 || echo 1)" \
		"build produced $count files" "build produced nothing"

	# Registering an adapter in render.py but forgetting build.sh's default list is a
	# silent failure: the build still succeeds, that agent just never gets generated.
	# -B: importing render.py must not litter scripts/ with a __pycache__ directory.
	adapters=$(python3 -B -c "import sys; sys.path.insert(0, 'scripts'); import render; print(' '.join(render.ADAPTERS))")
	for agent in $adapters; do
		if [ -d "dist/$agent" ] && [ -n "$(find "dist/$agent" -type f -print -quit)" ]; then
			ok "adapter $agent generated output"
		else
			no "adapter $agent registered but produced nothing"
		fi
	done

	# The agent-skills adapter appends glob metadata to the description, so a module that
	# passes the source-side limit can still ship an over-length skill. Check what is
	# actually emitted, not what was written by hand.
	over=0
	for f in dist/agent-skills/.agents/skills/*/SKILL.md; do
		[ -e "$f" ] || continue
		d=$(sed -n '2,/^---$/p' "$f" | grep -m1 '^description:' | sed 's/^description:[[:space:]]*//')
		if [ "${#d}" -gt 1024 ]; then
			no "$(basename "$(dirname "$f")"): rendered description is ${#d} chars - Agent Skills allows 1024"
			over=1
		fi
	done
	[ "$over" -eq 0 ] && ok "rendered Agent Skills descriptions within the 1024 limit"
else
	no "build failed"
fi

echo
echo "install"
# install.sh is the first command a new user runs against a fresh clone, and nothing here
# exercised it until a missing executable bit shipped. Both failures below are invisible in
# a working tree that already has the bits set locally.
if git rev-parse --git-dir >/dev/null 2>&1; then
	# The mode lives in the index, not on disk: a local chmod fixes your own clone and
	# leaves everyone else's broken. Check the class, not just install.sh.
	badmode=0
	while IFS= read -r f; do
		[ -f "$f" ] || continue
		head -1 "$f" | grep -q '^#!' || continue
		mode=$(git ls-files -s -- "$f" | cut -d' ' -f1)
		if [ "$mode" != "100755" ]; then
			no "$f: has a shebang but is committed as $mode, not 100755"
			badmode=1
		fi
	done < <(git ls-files)
	[ "$badmode" -eq 0 ] && ok "every committed script with a shebang is executable"
else
	echo "  skip  executable bits (not a git checkout)"
fi

# End-to-end: a clean target must receive every file the adapter generated. stdin is closed
# because install.sh prompts on conflicts, and a prompt in CI would hang rather than fail.
instdir=$(mktemp -d)
if ./scripts/install.sh claude-code "$instdir" </dev/null >/dev/null 2>&1; then
	want=$(find dist/claude-code -type f | wc -l | tr -d ' ')
	got=$(find "$instdir" -type f | wc -l | tr -d ' ')
	if [ "$got" -eq "$want" ]; then
		ok "install.sh copied $got files into a clean target"
	else
		no "install.sh copied $got of $want files"
	fi
else
	no "install.sh failed on a clean target"
fi
rm -rf "$instdir"

echo
echo "hooks"
if ! command -v jq >/dev/null 2>&1; then
	no "jq not installed - hooks cannot run"
	echo
	echo "$pass passed, $fail failed"
	exit 1
fi

tmp=$(mktemp -d)
trap 'rm -r "$tmp" 2>/dev/null' EXIT

# Formatter: unformatted Go must come back formatted.
if command -v gofmt >/dev/null 2>&1; then
	printf 'package main\nfunc main(){\nx:=1\n_=x\n}\n' >"$tmp/t.go"
	echo "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$tmp/t.go\"}}" |
		./hooks/format-file.sh >/dev/null 2>&1
	if grep -q "$(printf '\t')" "$tmp/t.go"; then
		ok "format-file.sh formats Go"
	else
		no "format-file.sh did not format Go"
	fi
else
	echo "  skip  format-file.sh (gofmt not installed)"
fi

# Destructive guard: dangerous commands ask, harmless ones pass through.
decision=$(echo '{"tool_name":"Bash","tool_input":{"command":"terraform destroy"}}' |
	./hooks/guard-destructive.sh | jq -r '.hookSpecificOutput.permissionDecision // empty')
if [ "$decision" = "ask" ]; then
	ok "guard-destructive.sh asks on terraform destroy"
else
	no "guard-destructive.sh returned '$decision' instead of 'ask'"
fi

decision=$(echo '{"tool_name":"Bash","tool_input":{"command":"ls -la"}}' |
	./hooks/guard-destructive.sh | jq -r '.hookSpecificOutput.permissionDecision // empty')
if [ -z "$decision" ]; then
	ok "guard-destructive.sh passes harmless commands"
else
	no "guard-destructive.sh blocked 'ls -la'"
fi

# A match early in a very long command must still be seen. Piping into `grep -q` under
# pipefail loses it: grep exits first, the writer gets SIGPIPE, and that reads as no match.
long=$(jq -nc '{tool_name:"Bash",tool_input:{command:("terraform destroy\n" + ("# padding\n" * 40000))}}')
decision=$(./hooks/guard-destructive.sh <<<"$long" | jq -r '.hookSpecificOutput.permissionDecision // empty')
if [ "$decision" = "ask" ]; then
	ok "guard-destructive.sh asks when the command is very long"
else
	no "guard-destructive.sh missed a match in a very long command"
fi

# Module loader: run it against a fake HOME so the result does not depend on this machine.
lm="$tmp/lm"
mkdir -p "$lm/tmp"
missing=0
while read -r kind _ module _; do
	case "$kind" in "" | "#"*) continue ;; esac
	if [ ! -f "core/modules/$module.md" ]; then
		no "load-modules.conf names unknown module '$module'"
		missing=1
	fi
	mkdir -p "$lm/.claude/skills/$module" && : >"$lm/.claude/skills/$module/SKILL.md"
done <hooks/load-modules.conf
[ "$missing" -eq 0 ] && ok "load-modules.conf names only existing modules"

lm_case() { # lm_case <label> <expected decision> <payload>
	local got
	got=$(HOME="$lm" TMPDIR="$lm/tmp" ./hooks/load-modules.sh <<<"$3" |
		jq -r '.hookSpecificOutput | .permissionDecision // (if .additionalContext then "remind" else empty end)')
	if [ "$got" = "$2" ]; then
		ok "load-modules.sh $1"
	else
		no "load-modules.sh $1: got '$got', expected '$2'"
	fi
}
printf '{"name":"Skill","input":{"skill":"java-backend"}}\n' >"$lm/loaded.jsonl"

lm_case "holds a Java read until the module is loaded" deny \
	'{"session_id":"a","tool_name":"Read","tool_input":{"file_path":"/p/A.java"}}'
lm_case "passes once the module is loaded" "" \
	"{\"session_id\":\"b\",\"transcript_path\":\"$lm/loaded.jsonl\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"/p/A.java\"}}"
lm_case "only reminds a subagent" remind \
	'{"session_id":"a","agent_id":"x","tool_name":"Read","tool_input":{"file_path":"/p/A.java"}}'
lm_case "ignores file names inside a heredoc body" "" \
	'{"session_id":"c","tool_name":"Bash","tool_input":{"command":"cat <<EOF\nA.java\nEOF"}}'
lm_case "ignores unrelated work" "" \
	'{"session_id":"d","tool_name":"Bash","tool_input":{"command":"git status"}}'
lm_case "ignores an ordinary prompt" "" \
	'{"session_id":"e","hook_event_name":"UserPromptSubmit","prompt":"Set the git timeout to 30s"}'
lm_case "recognises a problem report" remind \
	'{"session_id":"f","hook_event_name":"UserPromptSubmit","prompt":"Why is checkout failing?"}'
lm_case "holds the first call after a problem report" deny \
	'{"session_id":"f","tool_name":"Bash","tool_input":{"command":"ls"}}'
lm_case "fails open on a malformed payload" "" 'not json'

# A module that never loads must not trap the session: age the last hold twice, then pass.
for _ in 1 2; do
	printf '%s 0\n' "$(cut -d' ' -f1 "$lm"/tmp/load-modules-*/a.main.java-backend.hold)" >"$lm/aged"
	cp "$lm/aged" "$(echo "$lm"/tmp/load-modules-*/a.main.java-backend.hold)"
	HOME="$lm" TMPDIR="$lm/tmp" ./hooks/load-modules.sh >/dev/null \
		<<<'{"session_id":"a","tool_name":"Read","tool_input":{"file_path":"/p/A.java"}}'
done
lm_case "gives up holding after two rounds" "" \
	'{"session_id":"a","tool_name":"Read","tool_input":{"file_path":"/p/A.java"}}'

# Secret guard: a real secret must be denied, a clean tree must pass.
# The token below is randomly generated, not a documentation sample - gitleaks allowlists
# well-known examples such as AKIAIOSFODNN7EXAMPLE and would report a false pass.
if command -v gitleaks >/dev/null 2>&1; then
	(
		cd "$tmp" || exit 1
		git init -q .
		git config user.email test@example.com
		git config user.name test
		echo hello >readme.txt
		git add readme.txt
		git commit -qm init
	) >/dev/null 2>&1

	printf 'TOKEN=ghp_A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8\n' >"$tmp/.env" # gitleaks:allow
	(cd "$tmp" && git add .env) >/dev/null 2>&1

	decision=$(cd "$tmp" && echo '{"tool_name":"Bash","tool_input":{"command":"git commit -m x"}}' |
		"$ROOT/hooks/guard-secrets.sh" | jq -r '.hookSpecificOutput.permissionDecision // empty')
	if [ "$decision" = "deny" ]; then
		ok "guard-secrets.sh denies a staged secret"
	else
		no "guard-secrets.sh returned '$decision' for a staged secret"
	fi

	(cd "$tmp" && git rm -q --cached .env) >/dev/null 2>&1
	decision=$(cd "$tmp" && echo '{"tool_name":"Bash","tool_input":{"command":"git commit -m x"}}' |
		"$ROOT/hooks/guard-secrets.sh" | jq -r '.hookSpecificOutput.permissionDecision // empty')
	if [ -z "$decision" ]; then
		ok "guard-secrets.sh passes a clean tree"
	else
		no "guard-secrets.sh blocked a clean tree"
	fi
else
	echo "  skip  guard-secrets.sh (gitleaks not installed)"
fi

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
