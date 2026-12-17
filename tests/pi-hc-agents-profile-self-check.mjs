import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

const [hcPackage, implementerFixture, standardsFixture, yamlSafeFixture] = process.argv.slice(2);
assert(hcPackage && implementerFixture && standardsFixture && yamlSafeFixture, "usage: self-check.mjs HC_PACKAGE FIXTURES...");

const parser = await import(
  pathToFileURL(join(hcPackage, "node_modules/@johnnywu/pi-agent-profiles/dist/agent-profile.js")).href
);
const read = (path) => readFileSync(path, "utf8");

const implementer = parser.parseAgentProfile(read(implementerFixture), implementerFixture, "global");
assert.equal(implementer.name, "implementer");
assert.equal(implementer.description, "Implementation worker");
assert.deepEqual(implementer.models, ["omniroute/personal/implementer"]);
assert.equal(implementer.thinking, "high");
assert.equal(implementer.systemPromptMode, "replace");
assert.equal(implementer.maxDepth, 0);
assert.deepEqual(implementer.tools, ["read", "bash", "edit", "write", "grep", "find"]);
assert.match(implementer.prompt, /hc_send/);

const standards = parser.parseAgentProfile(read(standardsFixture), standardsFixture, "global");
assert.equal(standards.name, "standards-reviewer");
assert.equal(standards.description, "Standards reviewer; standards axis");
assert.equal(standards.thinking, "high");
assert.equal(standards.maxDepth, 0);

const yamlSafe = parser.parseAgentProfile(read(yamlSafeFixture), yamlSafeFixture, "global");
assert.equal(yamlSafe.name, "edge: # [] {}");
assert.equal(yamlSafe.description, "line one: line two # []");

const root = mkdtempSync(join(tmpdir(), "pi-hc-profiles-"));
try {
  const globalDir = join(root, "global");
  const projectRoot = join(root, "project");
  const projectDir = join(projectRoot, ".pi", "agents");
  mkdirSync(globalDir, { recursive: true });
  mkdirSync(projectDir, { recursive: true });
  writeFileSync(join(globalDir, "implementer.md"), read(implementerFixture));
  writeFileSync(
    join(projectDir, "implementer.md"),
    read(implementerFixture).replace("Implementation worker", "Shadow implementer"),
  );
  writeFileSync(join(projectDir, "legacy.md"), "---\nname: legacy\nmodel: omniroute/personal/main\n---\nbody\n");

  const { agents, warnings } = await parser.loadAgentDefinitions({
    globalDir,
    cwd: projectRoot,
    projectDir: ".pi/agents",
  });
  const shadowed = agents.find((agent) => agent.name === "implementer");
  assert.equal(shadowed?.description, "Shadow implementer", "project agent shadows global by name");
  assert.equal(shadowed?.source, "project");
  assert(!agents.some((agent) => agent.name === "legacy"), "legacy model field still rejects the file");
  assert(warnings.some((warning) => warning.filePath.endsWith("legacy.md") && warning.message.includes("`models`")));
} finally {
  rmSync(root, { recursive: true, force: true });
}

console.log("pi-hc-agents-profile-self-check: ok");
