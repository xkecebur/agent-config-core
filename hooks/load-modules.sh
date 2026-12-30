#!/usr/bin/env bash
# PreToolUse (Read|Edit|Write|Bash) and UserPromptSubmit hook: make the agent load the
# module that covers the work at hand.
#
# Selecting a module by its description is left to the model, and the model skips it. A
# reminder injected as context was skipped too. So a matching tool call is held back
# (denied with instructions) until the module is loaded, then goes through unchanged.
#
# Rules live in load-modules.conf next to this script; override with LOAD_MODULES_CONF.
#
# It fails open, always: a missing dependency, bad payload, or unknown module lets the call
# through, and a module is held for at most MAX_ROUNDS rounds so a session cannot get stuck.
# This is a routing aid, not a security control.

set -uo pipefail

MAX_ROUNDS=2
ROUND_SECONDS=10      # parallel calls from one turn count as a single round
MAX_PROMPT_CHARS=2000 # the request comes first; a long paste after it is mostly noise

conf="${LOAD_MODULES_CONF:-$(dirname "${BASH_SOURCE[0]}")/load-modules.conf}"
[ -r "$conf" ] && command -v jq >/dev/null 2>&1 || exit 0

payload=$(cat)
IFS=$'\t' read -r session agent transcript tool event < <(
	jq -r '[.session_id // "", .agent_id // "main", .transcript_path // "-",
		.tool_name // "-", .hook_event_name // "PreToolUse"] | @tsv' <<<"$payload" 2>/dev/null
)
[ -n "${session:-}" ] || exit 0

state_dir="${TMPDIR:-/tmp}/load-modules-$(id -u)"
[ -d "$state_dir" ] || mkdir -m 700 "$state_dir" 2>/dev/null
# Refuse a directory someone else created under a shared /tmp.
[ -O "$state_dir" ] || exit 0
prefix="$state_dir/${session//[^[:alnum:]-]/_}.${agent//[^[:alnum:]-]/_}"
now=$(date +%s)

is_installed() {
	[ -f "$HOME/.claude/skills/$1/SKILL.md" ] ||
		[ -f "${CLAUDE_PROJECT_DIR:-$PWD}/.claude/skills/$1/SKILL.md" ]
}

# A subagent does not inherit what its parent loaded, so only the main thread can check.
is_loaded() {
	[ "$agent" = main ] && [ -f "$transcript" ] &&
		grep -Eq "\"skill\":[[:space:]]*\"([a-z0-9-]+:)?$1\"|<command-name>/?$1</command-name>" "$transcript"
}

# --- UserPromptSubmit: remember that the prompt itself calls for a module ---------------

if [ "$event" = UserPromptSubmit ]; then
	prompt=$(jq -r --argjson n "$MAX_PROMPT_CHARS" '(.prompt // "")[0:$n]' <<<"$payload" 2>/dev/null)
	case "$prompt" in
	"" | /* | "<"*) exit 0 ;; # empty, slash command, or harness notification
	esac

	wanted=""
	while read -r kind _ module pattern; do
		[ "$kind" = prompt ] || continue
		rest="$pattern && "
		matched=yes
		while [ -n "$rest" ]; do
			grep -Eiq -- "${rest%% && *}" <<<"$prompt" || matched=no
			rest="${rest#* && }"
		done
		[ "$matched" = yes ] || continue
		is_installed "$module" || continue
		is_loaded "$module" && continue
		: >"$prefix.$module.required" 2>/dev/null || continue
		case " $wanted " in *" $module "*) ;; *) wanted="$wanted $module" ;; esac
	done <"$conf"
	[ -n "$wanted" ] || exit 0

	jq -n --arg m "${wanted# }" '{
		hookSpecificOutput: {
			hookEventName: "UserPromptSubmit",
			additionalContext: ("This request is covered by these skills: " + $m + ". Load them with the Skill tool before the first tool call; other calls are held until then.")
		}
	}'
	exit 0
fi

# --- PreToolUse: hold or remind ----------------------------------------------------------

target=$(jq -r '.tool_input.file_path // .tool_input.command // empty' <<<"$payload" 2>/dev/null)
[ -n "$target" ] || exit 0

# Heredoc bodies are data, not files being touched: keep only what precedes them.
if [ "$tool" = Bash ]; then
	target=$(awk '{ print } /<<-?[[:space:]]*["'\'']?[A-Za-z_]/ { exit }' <<<"$target")
fi

# A name must end here, so "Foo.java" matches but "foo.javascript" does not.
name_end='([^[:alnum:]_.$-]|$)'

hold=""
remind=""
consider() { # consider <module> <explore|edit>
	local module=$1 when=$2 enforce=no rounds=0 last=0
	case " $hold $remind " in *" $module "*) return ;; esac
	is_installed "$module" || return
	is_loaded "$module" && return

	# Subagents may not have the Skill tool, so they are only ever reminded.
	if [ "$agent" = main ]; then
		case "$when:$tool" in explore:* | edit:Edit | edit:Write) enforce=yes ;; esac
	fi

	if [ "$enforce" = yes ]; then
		[ -f "$prefix.$module.hold" ] && read -r rounds last <"$prefix.$module.hold"
		if [ $((now - ${last:-0})) -ge "$ROUND_SECONDS" ]; then
			[ "${rounds:-0}" -lt "$MAX_ROUNDS" ] || return
			echo "$((rounds + 1)) $now" >"$prefix.$module.hold" 2>/dev/null || return
		fi
		hold="$hold $module"
	elif [ ! -e "$prefix.$module.reminded" ]; then
		: >"$prefix.$module.reminded" 2>/dev/null || return
		remind="$remind $module"
	fi
}

if [ "$agent" = main ]; then
	for marker in "$prefix".*.required; do
		[ -e "$marker" ] || continue
		module="${marker#"$prefix".}"
		consider "${module%.required}" explore
	done
fi

while read -r kind when module pattern; do
	case "$kind" in
	file) grep -Eq -- "($pattern)$name_end" <<<"$target" && consider "$module" "$when" ;;
	command) [ "$tool" = Bash ] && grep -Eq -- "$pattern" <<<"$target" && consider "$module" "$when" ;;
	esac
done <"$conf"

if [ -n "$hold" ]; then
	jq -n --arg m "${hold# }" '{
		hookSpecificOutput: {
			hookEventName: "PreToolUse",
			permissionDecision: "deny",
			permissionDecisionReason: ("Held by the module-loading hook; this is not a permission refusal. Call the Skill tool now for each of: " + $m + ". Then repeat this exact call. This applies to investigation as well as to edits.")
		}
	}'
elif [ -n "$remind" ]; then
	jq -n --arg m "${remind# }" '{
		hookSpecificOutput: {
			hookEventName: "PreToolUse",
			additionalContext: ("Skills covering this work are not loaded yet: " + $m + ". Load each one that fits the task. Skip only when the match is incidental.")
		}
	}'
fi
exit 0
