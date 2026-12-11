import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { matchesAllowed } from "./cd-guard.ts";
import bashLoopGuard, { findUntilLoop, inspectCommand } from "./index.ts";

// --- until-loops are always blocked (rule 1) --------------------------------
for (const command of [
	"until grep -q ready log; do sleep 1; done",
	"until grep -q ready log; do sleep 1; done; echo next",
	"echo start; until curl -sf localhost:3000; do sleep 2; done",
	"until false; do :; done",
	"\nuntil [ -f /tmp/x ]; do sleep 1; done",
	"foo & until x; do :; done",
	"! until x; do :; done",
	"(until x; do :; done)",
	"echo 'a' && until x; do :; done",
	"until$(true) x; do :; done",
	"until $(curl -sf localhost:3000); do sleep 1; done",
	"until( ) { :; }",
	"tail -f x | until read line; do :; done",
]) {
	const finding = await inspectCommand(command);
	assert.equal(finding.blocked, true, `missed: ${command}`);
	assert.equal(finding.rule, "until", `wrong rule for: ${command}`);
}

// --- tautological loops without a bound (rule 2) ----------------------------
for (const command of [
	"while true; do sleep 60; done",
	"while :; do :; done",
	"while 1; do echo spin; done",
	"for ((;;)); do :; done",
	"(while true; do :; done)",
	"x=$(while :; do :; done)",
]) {
	const finding = await inspectCommand(command);
	assert.equal(finding.blocked, true, `missed: ${command}`);
	assert.equal(finding.rule, "tautology", `wrong rule for: ${command}`);
}

// --- tautological loops WITH a bound exit pass ------------------------------
for (const command of [
	"while :; do line=$(read); [ -z \"$line\" ] && break; done",
	"while true; do sleep 1; if [ -f f ]; then exit 0; fi; done",
]) {
	assert.equal((await inspectCommand(command)).blocked, false, `false positive: ${command}`);
}

// Tautological echo-only loop: no bound, no sleep → still rule 2.
{
	const finding = await inspectCommand("while true; do echo waiting; done");
	assert.equal(finding.blocked, true);
	assert.equal(finding.rule, "tautology");
}

// --- sleep-polling loops without a bound (rule 3) ---------------------------
for (const command of [
	"while ! grep -q done f.log; do sleep 1; done",
	"i=0; while [ ! -f f ]; do sleep 2; done",
	"cat f | while read x; do sleep 1; done",
	"n=0; while [ ! -f f ]; do n=$((n+1)); sleep 1; done", // counter never read by cond = still unbounded
]) {
	const finding = await inspectCommand(command);
	assert.equal(finding.blocked, true, `missed: ${command}`);
	assert.equal(finding.rule, "polling", `wrong rule for: ${command}`);
}

// --- bounded/counted/finite loops pass --------------------------------------
for (const command of [
	"i=0; while [ $i -lt 10 ]; do i=$((i+1)); sleep 0.1; done", // counter
	"n=0; while [ ! -f f ] && [ $n -lt 60 ]; do n=$((n+1)); sleep 1; done", // counter read in cond
	"while read -r line; do echo x; done < f", // finite input
	"cat f | while read x; do :; done", // finite stream
	"for i in 1 2 3; do sleep 1; done",
	"for ((i=0; i<10; i++)); do sleep 1; done",
	"while :; do line=$(read); [ -z \"$line\" ] && break; done",
	"while true; do sleep 1; if [ -f f ]; then exit 0; fi; done",
	"timeout 30 bash -c 'while :; do sleep 1; done'", // inner quoted; bash -c child
	"sleep 5",
]) {
	assert.equal((await inspectCommand(command)).blocked, false, `false positive: ${command}`);
}

// --- tail -f (rule 4) --------------------------------------------------------
for (const command of [
	"tail -f /var/log/app.log",
	"tail -F a.log",
	"tail -f a.log | grep error",
]) {
	const finding = await inspectCommand(command);
	assert.equal(finding.blocked, true, `missed: ${command}`);
	assert.equal(finding.rule, "tail-f", `wrong rule for: ${command}`);
}

for (const command of [
	"tail -n 50 f.log",
	"ls -f",
	"echo tail",
	"timeout 60 tail -f a.log",
	"tail -5 f.log | grep x", // tail first stage, file operand
	"grep x f | grep y", // pipes without tail pass
	"echo $(cat f | wc -l)",
	"cat f | tail -5", // pipe-tail rule removed: finite sources must pass
	"git log --oneline | tail -20",
]) {
	assert.equal((await inspectCommand(command)).blocked, false, `false positive: ${command}`);
}

// --- prose, flags, heredocs that merely contain loop keywords pass ----------
for (const command of [
	"grep --until=5 file",
	"echo until done",
	"echo 'waiting until ready' # prose in quotes after word",
	"git log --until 2024-01-01",
	"echo $((x)) | grep until= ",
	"jq '.until' f.json",
	"echo \"don't stop until\"",
	"a|b|c",
	"cat <<EOF\nuntil grep x f.log\ndone\nEOF",
]) {
	assert.equal((await inspectCommand(command)).blocked, false, `false positive: ${command}`);
}

// --- regex fallback only: still catches until in garbage input --------------
assert.match(findUntilLoop("until $(curl -sf localhost:3000); do sleep 1; done") ?? "", /until/);
assert.equal(findUntilLoop("sleep 5"), null);

// --- Handler: harness the extension, gate only bash/bash_bg -----------------
type ToolCallResult = { block: boolean; reason?: string } | undefined;
type Ctx = {
	cwd: string;
	hasUI: boolean;
	ui: { select(title: string, options: string[]): Promise<string | undefined> };
	sessionManager: { getBranch(): unknown[] };
};
type Handler = (event: { toolName: string; input: unknown }, ctx: Ctx) => Promise<ToolCallResult>;
let handler: Handler | undefined;
bashLoopGuard({
	on(event: string, h: never) {
		if (event === "tool_call") handler = h as Handler;
	},
} as never);
assert(handler);

const workspace = mkdtempSync(join(homedir(), ".cdguard-ws-"));
// Detach the temp baseline from HOME (nix sandbox puts HOME under TMPDIR).
mkdirSync(join(workspace, "tmp"));
process.env.TMPDIR = join(workspace, "tmp");
const outside = mkdtempSync(join(homedir(), ".cdguard-out-"));
const prompts: string[] = [];
let answer: string | undefined = "Deny";
const branch: unknown[] = [];
const ctx = (hasUI = true): Ctx => ({
	cwd: workspace,
	hasUI,
	ui: {
		async select(title, options) {
			prompts.push(title);
			return answer === "session" ? options[1] : answer === "once" ? options[0] : answer;
		},
	},
	sessionManager: { getBranch: () => branch },
});
const bashCall = (command: string) => handler!({ toolName: "bash", input: { command } }, ctx());
const bgCall = (command: string) => handler!({ toolName: "bash_bg", input: { command } }, ctx());

const untilBlocked = await bashCall("until grep -q ready log; do sleep 1; done");
assert.equal(untilBlocked?.block, true);
assert.match(untilBlocked?.reason ?? "", /until/);
assert.match(untilBlocked?.reason ?? "", /background job/);

const tautBlocked = await bashCall("while true; do sleep 60; done");
assert.equal(tautBlocked?.block, true);
assert.match(tautBlocked?.reason ?? "", /counter \+ break|background job/);

const pollBlocked = await bashCall("while ! grep -q done f.log; do sleep 1; done");
assert.equal(pollBlocked?.block, true);
assert.match(pollBlocked?.reason ?? "", /sleep-polling|timeout/);

const tailBlocked = await bashCall("tail -f /var/log/app.log");
assert.equal(tailBlocked?.block, true);
assert.match(tailBlocked?.reason ?? "", /monitor|background job/);

assert.equal((await bashCall("journalctl -u x | tail -50 --no-pager"))?.block, undefined); // pipe-tail rule removed

assert.equal((await bashCall("echo hi"))?.block, undefined);
assert.equal((await bashCall("timeout 60 bash -c 'while :; do sleep 1; done'"))?.block, undefined);
assert.equal((await bgCall("while :; do [ -n \"$x\" ] && break; done"))?.block, undefined);
assert.equal((await bgCall("until x; do :; done"))?.block, true);

// Non-bash tools pass even with loop text.
assert.equal(
	(await handler!({ toolName: "monitor", input: { command: "until x; do :; done" } }, ctx()))?.block,
	undefined,
);
// Missing/malformed input passes (own tool's problem, not this gate).
assert.equal((await handler!({ toolName: "bash", input: {} }, ctx()))?.block, undefined);
assert.equal((await handler!({ toolName: "bash", input: { command: 42 } }, ctx()))?.block, undefined);

// --- cd/pushd escape prompts (rule 5) ---------------------------------------
mkdirSync(join(workspace, "sub"));
const expectNoPrompt = async (command: string) => {
	prompts.length = 0;
	assert.equal((await bashCall(command))?.block, undefined, `blocked: ${command}`);
	assert.equal(prompts.length, 0, `prompted: ${command}`);
};
for (const command of [
	"cd sub && ls",
	"cd ./sub; cd ..",
	`cd ${workspace}/sub`,
	`cd ${tmpdir()}`,
	"cd $SOMEVAR",
	"cd $(mktemp -d)",
	"cd -",
	"pushd",
	'echo "cd /etc"',
	"ls ../..",
	"cd sub && cd ..",
]) {
	await expectNoPrompt(command);
}

for (const command of [
	"cd ..",
	"cd /etc && ls",
	`cd ${outside}`,
	"cd ~",
	"cd",
	'cd "$HOME/.ssh"',
	"cd -P -- /etc",
	"pushd /etc",
	"(cd /etc; ls)",
	"cd sub && cd ../..",
]) {
	prompts.length = 0;
	answer = "Deny";
	const denied = await bashCall(command);
	assert.equal(denied?.block, true, `missed cd escape: ${command}`);
	assert.match(denied?.reason ?? "", /declined/);
	assert.equal(prompts.length, 1, `prompt count: ${command}`);
}

// Allow once: passes, next call prompts again.
answer = "once";
prompts.length = 0;
assert.equal((await bashCall(`cd ${outside}`))?.block, undefined);
assert.equal((await bashCall(`cd ${outside}`))?.block, undefined);
assert.equal(prompts.length, 2);

// Allow session: prompts once, then remembered (same handler instance).
answer = "session";
prompts.length = 0;
assert.equal((await bashCall(`cd ${outside}/nested`))?.block, undefined);
assert.equal((await bashCall(`cd ${outside}/nested/deeper`))?.block, undefined);
assert.equal(prompts.length, 1);

// Allow patterns from pi-permission-system's external_directory are honoured.
{
	const agent = join(workspace, "agent");
	mkdirSync(join(agent, "extensions", "pi-permission-system"), { recursive: true });
	writeFileSync(
		join(agent, "extensions", "pi-permission-system", "config.json"),
		JSON.stringify({
			permission: {
				external_directory: { "*": "ask", "/etc/*": "allow", "~/.cdguard-nope/*": "deny" },
			},
		}),
	);
	const savedAgentDir = process.env.PI_CODING_AGENT_DIR;
	process.env.PI_CODING_AGENT_DIR = agent;
	answer = "Deny";
	for (const command of ["cd /etc", "cd /etc/ssl", "pushd /etc"]) {
		prompts.length = 0;
		assert.equal((await bashCall(command))?.block, undefined, `blocked: ${command}`);
		assert.equal(prompts.length, 0, `prompted: ${command}`);
	}
	// A deny pattern and the "*" ask catch-all grant nothing.
	prompts.length = 0;
	assert.equal((await bashCall(`cd ${outside}`))?.block, true);
	assert.equal(prompts.length, 1);
	assert.equal(matchesAllowed(["/nix/store/*"], "/nix/store/abc-x/lib"), true);
	assert.equal(matchesAllowed(["/nix/store/*"], "/nix/storefoo"), false);
	assert.equal(matchesAllowed(["~/.local/state/herdr-core/*/files/*"], `${homedir()}/.local/state/herdr-core/default/files/t1z`), true);
	assert.equal(matchesAllowed(["~/.local/state/herdr-core/*/files/*"], `${homedir()}/.ssh`), false);
	if (savedAgentDir === undefined) delete process.env.PI_CODING_AGENT_DIR;
	else process.env.PI_CODING_AGENT_DIR = savedAgentDir;
}

// No UI: blocks without asking.
{
	prompts.length = 0;
	const r = await handler!({ toolName: "bash", input: { command: "cd /etc" } }, ctx(false));
	assert.equal(r?.block, true);
	assert.match(r?.reason ?? "", /no one can be asked/);
	assert.equal(prompts.length, 0);
}

// bash_bg is covered too; other tools are not.
answer = "Deny";
assert.equal((await bgCall("cd /etc"))?.block, true);
assert.equal((await handler!({ toolName: "read", input: { command: "cd /etc" } }, ctx()))?.block, undefined);

rmSync(workspace, { recursive: true, force: true });
rmSync(outside, { recursive: true, force: true });
console.log("bash-loop-guard self-check passed");

