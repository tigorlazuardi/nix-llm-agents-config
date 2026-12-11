---
name: hc-worktree-agents
description: 'Worktree session: start a Pi session with a prompt in a new git worktree via hc. Also covers non-Pi hc terminals (dev server, build, watcher). Use when the user asks for a worktree, a parallel Pi session, or a background process in hc.'
allowed-tools: Bash
---

# hc worktree agents

Run `hc --skill` first: the official hc manual, source of truth for every `hc` command. This skill adds only local conventions. Requires `$HC_TERMINAL_ID` (Pi inside an hc terminal); when unset, tell the user and stop.

## Worktree session

1. `git worktree add -b <branch> ~/.herdr/worktrees/<repo>/<branch> <base>`; base is the default branch unless the user names one.
2. `hc_subagent` with `name`, `cwd` = the worktree, `task` = the user's prompt, `tab: "new"`; add `agent` when the user names one.
3. Continue other work or end the turn; the child reports via `hc_send`.
4. Done when `hc_subagent` returns with `first_message.sent` true. Otherwise `hc_read` the child and fix before resending.
5. After merge or abandon, on the user's word: `hc_rm`, then `git worktree remove <path>` (the branch stays).

## Non-Pi terminals

`hc_read`, `hc_stop` and `hc_rm` reach Pi children only. Drive dev servers, builds and watchers with `hc run --bg`, `hc wait`, `hc read`, `hc kill` through bash, as `hc --skill` describes. Own only terminals you started; `hc ls` lists everyone's.
