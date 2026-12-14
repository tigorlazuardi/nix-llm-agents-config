# nix-llm-agents-config

Declarative, versioned configuration for AI coding agents, managed as infrastructure rather than hand-edited dotfiles. A Nix flake exports a [Home Manager](https://github.com/nix-community/home-manager) module that provisions the [Pi coding agent](https://github.com/earendil-works/pi) with the same settings, skills, prompts, sub-agent roles, extensions and pinned third-party plugins on every machine. Plugins are built from exact npm/git revisions with locked dependency closures, so a setup is reproducible, reviewable in a diff, and rolled back by reverting a commit. Secrets and runtime state (auth, sessions, caches) stay local and never enter Git or the Nix store.

## Layout

| Path | Contents |
| --- | --- |
| `flake.nix` | Flake entry point: exports `homeManagerModules.default`, `checks`, formatter. Systems: `x86_64-linux`, `aarch64-darwin`. |
| `modules/` | Home Manager module (`pi-coding-agent.nix`) layered on the native `programs.pi-coding-agent` options; sub-agent role wiring; optional relay service. |
| `packages/` | Nix derivations (plus locked `package-lock.json` files) that package each plugin with its full runtime closure. |
| `pi-plugins.json` | Plugin registry: package, exact version/revision, source, hashes. Input to the updater. |
| `config/` | Managed content: `AGENTS.md` (global agent instructions), `agents/`, `prompts/`, `skills/`, `rules/`, `extensions/`, `templates/`, `models.json`. |
| `checks.nix`, `tests/` | `nix flake check` assertions and self-check scripts. |
| `scripts/`, `.github/workflows/` | Checked update automation. |
| `docs/`, `plans/`, `GLOSSARY.md` | ADRs, specs/reports, domain glossary. |

## What is managed

- **Agent harness:** Pi, pinned via this flake's `nixpkgs-unstable` input. Settings, keybindings and model/provider definitions are set as overridable defaults (`lib.mkDefault`).
- **Plugins (30+ pinned packages):** tool replacements, MCP adapter, web access, usage/context reporting, sub-agent orchestration, compaction, sensitive-data guard, and others. Each is built offline-capable from a locked closure.
- **Skills (18):** reusable instruction sets, e.g. `git-commit`, `coding-standards`, `telemetry-planning`, `frontend-guidelines`, `report-authoring`, `pi-extensions`.
- **Prompts (11):** slash-command workflows such as `plan`, `debug`, `review`, `test`, `supervise`, `direct`, `drain`.
- **Sub-agent roles:** `implementer`, `standards-reviewer`, `deep-reviewer`, with project-over-global resolution (see `docs/adr/0001-*`).
- **Hooks / guard extensions (12 local):** loop and `cd` guards for shell commands, directory guard, `.env` loader, glossary loader, lazy tool loading, project `.mcp.json` support, idle compaction, an unattended ticket-drain watchdog, artifact preview, and a dev journal. Each ships with a `*.self-check.ts`.
- **Rules and templates:** writing-for-agents rules; schema-validated contracts for unattended drain runs.

## Usage

Add the flake as an input and import the module in your Home Manager configuration:

```nix
{
  inputs.llm-agents-config.url = "github:tigorlazuardi/nix-llm-agents-config";
  # ...
  home-manager.users.<you> = {
    imports = [ inputs.llm-agents-config.homeManagerModules.default ];
  };
}
```

Importing the module enables `programs.pi-coding-agent` by default. Override anything with normal Home Manager options. Provider API keys are referenced by runtime file path (`programs.pi-coding-agent.apiKeyFiles.<provider>`), so any secret manager can supply them. Pin a commit to freeze a setup; revert the pin to roll back.

Contributing: `nix fmt` and `nix flake check`.

Note: `config/models.json` holds the author's own provider/model routing and is meant to be overridden by consumers.

## Engineering highlights

- **Agent config as infrastructure-as-code.** Prompts, skills, guard hooks and plugin versions are reviewed, tested and versioned like any other service config.
- **Reproducible plugin packaging.** Exact version and hash per plugin, complete dependency closure, no reliance on mutable `node_modules` or the agent's internal store layout.
- **Safe secret boundary.** Secrets are runtime file references; a check asserts values never reach the Nix store.
- **Tested configuration.** `nix flake check` evaluates the module and asserts managed outputs, option validation, plugin loading and the guard extensions' self-checks.
- **Checked automatic updates.** Input and per-plugin updates run through the same checks, commit independently, and never force-push (`scripts/daily-update.sh`).
- **Agent safety guardrails.** Hooks block runaway shell loops and out-of-scope directory access; the module separates managed configuration from machine-local runtime state.
- **Portable by construction.** Paths derive from `home.homeDirectory`; `x86_64-linux` and `aarch64-darwin` are targeted. Skills and prompts are plain Markdown and reusable by other agent harnesses, but the Nix module itself currently targets Pi only.

## Status

Personal project, actively used and evolving. No stability guarantee on the module's option surface.
