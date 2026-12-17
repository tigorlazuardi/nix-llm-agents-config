import assert from "node:assert/strict";
import lazyTools from "./index.ts";
// A real subagent child either inherits PI_SUBAGENT_ID or carries the hc launch flag;
// the parent assertions below need the clean parent environment, so stay deterministic.
const ambientSubagentId = process.env.PI_SUBAGENT_ID;
delete process.env.PI_SUBAGENT_ID;

const hcFlagIndex = process.argv.indexOf("--hc-agent-profile");
if (hcFlagIndex !== -1) process.argv.splice(hcFlagIndex, 2);

type Group = "browser" | "herdr" | "sudo";
const core = ["read", "bash", "bash_bg", "agent_bg", "jobs", "monitor", "ask_user_question", "rename_herdr_tab", "todo", "agent_send", "list_peers", "web_search", "fetch_content", "get_search_content"];
const grouped: Record<Group, string[]> = {
  browser: ["browser_open"],
  herdr: ["herdr_layout"],
  sudo: ["sudo_run"],
};
const paths: Record<string, string> = {
  read: "<builtin:read>",
  bash: "/nix/store/pi-bg/index.ts",
  bash_bg: "/nix/store/pi-bg/index.ts",
  ask_user_question: "/nix/store/@juicesharp/rpiv-ask-user-question/src/index.ts",
  rename_herdr_tab: "/nix/store/pi-herdr-rename/index.ts",
  browser_open: "/nix/store/browser-goblin/index.ts",
  hc_subagent: "/nix/store/@johnnywu/pi-herdr-agents/extensions/hc-tools.ts",
  hc_send: "/nix/store/@johnnywu/pi-herdr-agents/extensions/hc-tools.ts",
  web_search: "/nix/store/pi-web-access/index.ts",
  fetch_content: "/nix/store/pi-web-access/index.ts",
  get_search_content: "/nix/store/pi-web-access/index.ts",
  source_check: "/nix/store/pi-web-access/index.ts",
  mcp: "/nix/store/pi-mcp-adapter/index.ts",
  mcpScript: "/nix/store/pi-mcp-adapter/index.ts",
  mcp__jira__jira_get_issue: "/nix/store/pi-mcp-adapter/index.ts",
  mcp__signoz__signoz_create_alert: "/nix/store/pi-mcp-adapter/index.ts",
  mcp__neon__run_sql: "/nix/store/pi-mcp-adapter/index.ts",
  herdr_layout: "/nix/store/pi-herdr/index.ts",
  sudo_run: "/nix/store/@xynogen/pix-sudo/src/index.ts",
  jobs: "/nix/store/pi-bg/index.ts",
  agent_bg: "/nix/store/pi-bg/index.ts",
  monitor: "/nix/store/pi-bg/index.ts",
  agent_send: "/nix/store/pi-messaging-relay-extension/index.ts",
  list_peers: "/nix/store/pi-messaging-relay-extension/index.ts",
  dev_journal: "/config/extensions/dev-journal/index.ts",
  host_artifact: "/config/extensions/artifact-preview/index.ts",
  recall: "/nix/store/pi-blackhole/index.js",
  todo: "/nix/store/@xynogen/pix-todo/src/todo.ts",
};
const tools = Object.entries(paths).map(([name, path]) => ({ name, description: "", sourceInfo: { path } }));
// Eager tools: no group claims these, so they are never deferred, activated, or gated by load_tools.
const eager = ["hc_subagent", "hc_send", "source_check", "mcp", "mcpScript", "dev_journal", "host_artifact", "recall", "mcp__jira__jira_get_issue", "mcp__signoz__signoz_create_alert", "mcp__neon__run_sql"];


type Harness = {
  active: string[];
  loader: { execute: (_id: string, params: { group: Group }) => Promise<unknown> };
  sessionStart: (event: { reason: string }) => void;
  toolCall: (event: { toolName: string }) => { block: boolean; reason?: string } | undefined;
};

function harness(initialActive: string[]): Harness {
  const state: Harness = {
    active: initialActive,
    loader: undefined as never,
    sessionStart: undefined as never,
    toolCall: undefined as never,
  };
  lazyTools({
    registerTool(definition: typeof state.loader) {
      state.loader = definition;
      tools.push({ name: "load_tools", description: "", sourceInfo: { path: "/config/extensions/lazy-tools/index.ts" } });
    },
    on(event: string, handler: (payload?: unknown) => unknown) {
      if (event === "session_start") state.sessionStart = handler as Harness["sessionStart"];
      if (event === "tool_call") state.toolCall = handler as Harness["toolCall"];
    },
    getAllTools: () => tools,
    getActiveTools: () => state.active,
    setActiveTools(names: string[]) {
      state.active = names;
    },
  } as never);
  assert(state.loader && state.sessionStart && state.toolCall);
  return state;
}

// --- Fresh session: deferred tools hidden, model cannot call them at all.
const fresh = harness([...core, ...eager, ...Object.values(grouped).flat()]);
fresh.sessionStart({ reason: "startup" });
assert.deepEqual(fresh.active, [...core.filter((name) => name !== "agent_bg"), ...eager, "load_tools"]);
// Every deferred group tool is hidden at session_start.
for (const tools of Object.values(grouped)) {
  for (const tool of tools) assert(!fresh.active.includes(tool));
}
// Group markers are disjoint: the herdr group only unlocks /pi-herdr/ tools.
const herdrOnly = harness([...core, ...eager, ...Object.values(grouped).flat()]);
herdrOnly.sessionStart({ reason: "startup" });
const herdrLoad = (await herdrOnly.loader.execute("x", { group: "herdr" })) as {
  details: { added: string[] };
};
assert.deepEqual([...herdrLoad.details.added].sort(), ["herdr_layout"]);
for (const tool of grouped.browser) assert(!herdrOnly.active.includes(tool));
for (const group of Object.keys(grouped) as Group[]) {
  await fresh.loader.execute("x", { group });
  for (const tool of grouped[group]) assert(fresh.active.includes(tool));
  for (const tool of core) if (tool !== "agent_bg") assert(fresh.active.includes(tool));
  for (const tool of eager) assert(fresh.active.includes(tool));
}
// Loaded tools are unlocked: gate must not block them.
assert(!fresh.toolCall({ toolName: "browser_open" })?.block);
assert(!fresh.toolCall({ toolName: "bash" })?.block);
// Eager tools (research, MCP, journal, artifact, recall) are never gated.
for (const name of eager) assert(!fresh.toolCall({ toolName: name })?.block);

// --- Reload: transcript-restored tools stay active but gated until load_tools.
const reloaded = harness([...core.filter((name) => name !== "agent_bg"), "browser_open", "source_check", "load_tools"]);
reloaded.sessionStart({ reason: "reload" });
assert(reloaded.active.includes("browser_open"));
assert(reloaded.active.includes("load_tools"));
const blockedBrowser = reloaded.toolCall({ toolName: "browser_open" });
assert.equal(blockedBrowser?.block, true);
assert.match(blockedBrowser?.reason ?? "", /load_tools/);
assert.match(blockedBrowser?.reason ?? "", /browser/);
await reloaded.loader.execute("x", { group: "browser" });
assert(!reloaded.toolCall({ toolName: "browser_open" })?.block);
// Other groups stay gated after loading only one group; eager tools never are.
assert.equal(reloaded.toolCall({ toolName: "herdr_layout" })?.block, true);
assert(!reloaded.toolCall({ toolName: "source_check" })?.block);
// A deferred herdr tool is rejected with the "load_tools first" reason.
const blockedHerdr = reloaded.toolCall({ toolName: "herdr_layout" });
assert.equal(blockedHerdr?.block, true);
assert.match(blockedHerdr?.reason ?? "", /load_tools/);
assert.match(blockedHerdr?.reason ?? "", /herdr/);
// Web lookup tools are never gated.
for (const name of ["web_search", "fetch_content", "get_search_content"]) {
  assert(fresh.active.includes(name));
  assert(!reloaded.toolCall({ toolName: name })?.block);
}

// --- Resume: same gating contract as reload.
const resumed = harness([...core.filter((name) => name !== "agent_bg"), "browser_open", "load_tools"]);
resumed.sessionStart({ reason: "resume" });
assert(resumed.active.includes("browser_open"));
assert.equal(resumed.toolCall({ toolName: "browser_open" })?.block, true);
await resumed.loader.execute("x", { group: "browser" });
assert(!resumed.toolCall({ toolName: "browser_open" })?.block);

// --- Subagent children: keep exactly the tool set Pi launched them with.
process.env.PI_SUBAGENT_ID = "subagent-1";
const childActive = ["read", "bash", "agent_bg", "hc_subagent", "caller_ping", "load_tools"];
const child = harness(childActive);
child.sessionStart({ reason: "startup" });
// Only the permanently hidden tools are dropped; nothing is added.
assert(!child.active.includes("agent_bg"));
assert.deepEqual(child.active, childActive.filter((name) => name !== "agent_bg"));
await child.loader.execute("x", { group: "herdr" });
assert.deepEqual(child.active, childActive.filter((name) => name !== "agent_bg"));
assert(!child.active.includes("browser_open"));
assert(!child.toolCall({ toolName: "browser_open" })?.block);
delete process.env.PI_SUBAGENT_ID;

// hc children carry --hc-agent-profile on argv instead of PI_SUBAGENT_ID.
process.argv.push("--hc-agent-profile", "{}");
try {
  const hcChild = harness(childActive);
  hcChild.sessionStart({ reason: "startup" });
  assert.deepEqual(hcChild.active, childActive.filter((name) => name !== "agent_bg"));
  await hcChild.loader.execute("x", { group: "herdr" });
  assert.deepEqual(hcChild.active, childActive.filter((name) => name !== "agent_bg"));
} finally {
  const index = process.argv.indexOf("--hc-agent-profile");
  if (index !== -1) process.argv.splice(index, 2);
}

if (ambientSubagentId !== undefined) process.env.PI_SUBAGENT_ID = ambientSubagentId;
