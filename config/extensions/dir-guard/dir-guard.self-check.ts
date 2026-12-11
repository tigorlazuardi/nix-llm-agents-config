import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import dirGuard, { matchesAllowed, resolveToolPath } from "./index.ts";

// --- pattern matching ---------------------------------------------------------
assert.equal(matchesAllowed(["/nix/store/*"], "/nix/store/abc-x/lib"), true);
assert.equal(matchesAllowed(["/nix/store/*"], "/nix/store"), true);
assert.equal(matchesAllowed(["/nix/store/*"], "/nix/storefoo"), false);
const herdr = "~/.local/state/herdr-core/*/files/*";
assert.equal(matchesAllowed([herdr], `${homedir()}/.local/state/herdr-core/default/files/t1z/a.png`), true);
assert.equal(matchesAllowed([herdr], `${homedir()}/.local/state/herdr-core/default/other/a.png`), false);
assert.equal(matchesAllowed([herdr], `${homedir()}/.ssh/id_rsa`), false);
assert.equal(matchesAllowed([], "/etc"), false);

// --- harness ------------------------------------------------------------------
type Result = { block: boolean; reason?: string } | undefined;
type Ctx = {
	cwd: string;
	hasUI: boolean;
	ui: { select(title: string, options: string[]): Promise<string | undefined> };
};
type Handler = (event: { toolName: string; input: unknown }, ctx: Ctx) => Promise<Result>;
let handler: Handler | undefined;
const register = () =>
	dirGuard({
		on: (e: string, fn: never) => {
			if (e === "tool_call") handler = fn as Handler;
		},
	} as never);
register();

const workspace = mkdtempSync(join(homedir(), ".dirguard-ws-"));
mkdirSync(join(workspace, "tmp"));
process.env.TMPDIR = join(workspace, "tmp");
const outside = mkdtempSync(join(homedir(), ".dirguard-out-"));
const agent = join(workspace, "agent");
mkdirSync(agent);
process.env.PI_CODING_AGENT_DIR = agent;

const prompts: string[] = [];
let answer = "Deny";
const ctx = (hasUI = true): Ctx => ({
	cwd: workspace,
	hasUI,
	ui: {
		async select(title, options) {
			prompts.push(title);
			return answer === "session" ? options[1] : answer === "once" ? options[0] : answer;
		},
	},
});
const call = (toolName: string, path: unknown, c = ctx()) => handler!({ toolName, input: { path } }, c);

// Inside the boundary: no prompt.
for (const [tool, path] of [
	["read", "file.txt"],
	["write", join(workspace, "new/deep/file.txt")],
	["edit", "./sub/../a.txt"],
	["read", `@${workspace}/x`],
	["ls", join(workspace, "tmp")],
	["read", join(agent, "settings.json")],
	["grep", undefined],
	["find", ""],
	["bash", "/etc/passwd"], // not a gated tool
	["mcp", outside],
] as const) {
	prompts.length = 0;
	assert.equal((await call(tool, path))?.block, undefined, `blocked: ${tool} ${path}`);
	assert.equal(prompts.length, 0, `prompted: ${tool} ${path}`);
}

// Outside: prompts; Deny blocks, for every gated tool.
for (const tool of ["read", "write", "edit", "ls", "grep", "find"]) {
	prompts.length = 0;
	answer = "Deny";
	const r = await call(tool, join(outside, "f.txt"));
	assert.equal(r?.block, true, `missed: ${tool}`);
	assert.match(r?.reason ?? "", /declined/);
	assert.equal(prompts.length, 1);
}
for (const path of ["../x", "/etc/passwd", "~/.ssh/id_rsa"]) {
	answer = "Deny";
	assert.equal((await call("read", path))?.block, true, `missed: ${path}`);
}

// A symlink inside the workspace pointing out does not walk through.
symlinkSync(outside, join(workspace, "link"));
assert.equal((await call("read", "link/secret"))?.block, true);

// Allow once prompts every time; allow session prompts once per directory.
answer = "once";
prompts.length = 0;
assert.equal((await call("read", join(outside, "a")))?.block, undefined);
assert.equal((await call("read", join(outside, "a")))?.block, undefined);
assert.equal(prompts.length, 2);
answer = "session";
prompts.length = 0;
assert.equal((await call("read", join(outside, "b")))?.block, undefined);
assert.equal((await call("read", join(outside, "c")))?.block, undefined);
assert.equal(prompts.length, 1);

// Allow patterns from dir-guard.json skip the prompt (fresh handler = fresh grants).
register();
writeFileSync(join(agent, "dir-guard.json"), JSON.stringify({ allow: [`${outside}/*`] }));
answer = "Deny";
prompts.length = 0;
assert.equal((await call("read", join(outside, "deep/er/f")))?.block, undefined);
assert.equal(prompts.length, 0);
assert.equal((await call("read", "/etc/passwd"))?.block, true);

// Malformed config degrades to no allowances.
writeFileSync(join(agent, "dir-guard.json"), "{nope");
assert.equal((await call("read", join(outside, "f")))?.block, true);

// No UI: blocks without asking.
prompts.length = 0;
const headless = await call("read", "/etc/passwd", ctx(false));
assert.equal(headless?.block, true);
assert.match(headless?.reason ?? "", /no one can be asked/);
assert.equal(prompts.length, 0);

assert.equal(resolveToolPath("~", workspace, "/h"), "/h");

rmSync(workspace, { recursive: true, force: true });
rmSync(outside, { recursive: true, force: true });
console.log("dir-guard self-check passed");
