# hc subagents replace legacy herdr-agents

Status: accepted

## Decision

Remove the legacy `pi-herdr-agents` 3.7.2 plugin and render the managed agent definitions (`implementer`, `standards-reviewer`, `deep-reviewer`) into the strict `pi-hc-agents` frontmatter format. Local extensions treat hc children (the `--hc-agent-profile` launch flag) as child sessions and track hc child lifecycles through `hc_subagent`/`hc_renew` spawn results and `hc-message` reports.

## Why

- Tooling around this configuration moved to Herdr Core; keeping two subagent plugins with incompatible agent frontmatter would keep only the intersection of both formats.
- `pi-hc-agents` gives children `hc_send`/`hc_agents` and guards delegation limits (`maxDepth`, `allowedAgents`, `tools`) fail-closed on unknown fields.

## Accepted risk: project over global role shadowing

`pi-agent-profiles` `loadAgentDefinitions` loads the global agents directory first and `<cwd>/.pi/agents` second into a name-keyed map, so a project file shadows the **Managed configuration** role of the same name, as legacy 3.7.2 did. A repository's `.pi/agents/<name>.md` can still choose a delegated child's `models`, `tools`, `systemPrompt`, and `maxDepth`. The strict parser does not change that precedence; open untrusted repositories with managed agents only where this is acceptable.

## Consequences

- `checks.nix` asserts the rendered hc profile text and `tests/pi-hc-agents-profile-self-check.mjs` parses the fixtures with the bundled hc parser, verifies project shadowing, and verifies legacy `model:` files are rejected.
- `drain-watchdog` and `lazy-tools` no longer know legacy `subagent*` tools or `subagent_result` notices; children are detected by `--hc-agent-profile` and completion is an `hc-message` from a tracked child address.
- Machine-local drain templates are expressed in hc terms.
