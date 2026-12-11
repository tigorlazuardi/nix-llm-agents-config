import { readFileSync, realpathSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { basename, dirname, isAbsolute, join, relative, resolve, sep } from "node:path";

/**
 * Basic detector: `cd` / `pushd` targets that leave the allowed directories.
 *
 * Not a sandbox. Only literal targets (plus `~`, `$HOME`, `${HOME}`) are
 * resolved; anything with `$var`, `$(...)` or globs is skipped. Relative
 * targets resolve against the previous `cd` in source order. `git -C`, absolute
 * paths in other commands, `env -C`, etc. are NOT covered.
 * ponytail: fixed to cd/pushd; extend when another escape hatch shows up in
 * real sessions.
 */

type Part = { type: string; value?: string; parts?: Part[]; param?: { value?: string } };
type Word = { parts?: Part[] };
type Node = { type?: string; words?: Word[] };

const CD_COMMANDS = new Set(["cd", "pushd"]);

// eslint-disable-next-line @typescript-eslint/no-explicit-any
function walk(node: unknown, out: any[] = []): any[] {
	if (Array.isArray(node)) {
		for (const n of node) walk(n, out);
	} else if (node && typeof node === "object") {
		out.push(node);
		for (const v of Object.values(node as Record<string, unknown>)) {
			if (v && typeof v === "object") walk(v, out);
		}
	}
	return out;
}

/** Literal text of a word; undefined when it depends on runtime values. */
function literalOf(parts: Part[] | undefined, home: string): string | undefined {
	let text = "";
	for (const part of parts ?? []) {
		if (part.type === "Literal" || part.type === "SglQuoted") {
			text += part.value ?? "";
		} else if (part.type === "DblQuoted") {
			const inner = literalOf(part.parts, home);
			if (inner === undefined) return undefined;
			text += inner;
		} else if (part.type === "ParamExp" && part.param?.value === "HOME") {
			text += home;
		} else {
			return undefined;
		}
	}
	if (text === "~") return home;
	if (text.startsWith("~/")) return join(home, text.slice(2));
	return text;
}

/** Resolved, symlink-followed; missing tails re-attached to the nearest existing ancestor. */
export function realpathOrNearest(target: string): string {
	const tail: string[] = [];
	let current = target;
	for (;;) {
		try {
			const real = realpathSync(current);
			return tail.length === 0 ? real : join(real, ...tail);
		} catch {
			const parent = dirname(current);
			if (parent === current) return target;
			tail.unshift(basename(current));
			current = parent;
		}
	}
}

export function isInside(root: string, candidate: string): boolean {
	const rel = relative(root, candidate);
	return rel === "" || (rel !== ".." && !rel.startsWith(`..${sep}`) && !isAbsolute(rel));
}

/** Resolved cd/pushd destinations in source order, deduplicated. */
export function cdTargets(body: unknown, cwd: string, home = homedir()): string[] {
	const targets: string[] = [];
	let current = realpathOrNearest(resolve(cwd));
	for (const node of walk(body) as Node[]) {
		if (node.type !== "SimpleCommand") continue;
		const words = node.words ?? [];
		const name = literalOf(words[0]?.parts, home);
		if (name === undefined || !CD_COMMANDS.has(name)) continue;

		// First non-flag argument; `--` ends flags. Bare `-` (OLDPWD) is skipped.
		let arg: string | undefined;
		let flags = true;
		let unresolvable = false;
		for (const word of words.slice(1)) {
			const text = literalOf(word.parts, home);
			if (text === undefined) {
				unresolvable = true;
				break;
			}
			if (flags && text === "--") {
				flags = false;
				continue;
			}
			if (flags && text.startsWith("-") && text !== "-") continue;
			arg = text;
			break;
		}
		if (unresolvable || arg === "-") continue;
		if (arg === undefined) {
			if (name === "pushd") continue; // pushd alone swaps stack entries
			arg = home; // bare `cd` goes home
		}
		const dest = realpathOrNearest(resolve(current, arg));
		current = dest;
		if (!targets.includes(dest)) targets.push(dest);
	}
	return targets;
}

/** Baseline roots: workspace, temp dir, agent dir. */
export function baselineRoots(cwd: string): string[] {
	return [cwd, tmpdir(), agentDir()].map((p) => realpathOrNearest(resolve(p)));
}

function agentDir(): string {
	return process.env.PI_CODING_AGENT_DIR ?? join(homedir(), ".pi", "agent");
}

/**
 * `external_directory` allow patterns from pi-permission-system's global
 * config.json / config.local.json (same single source the plugin gates with).
 * ponytail: global files only, plain JSON; read project config / JSONC when a
 * second consumer needs it. Unreadable or malformed files yield no patterns.
 */
export function readAllowedPatterns(dir = agentDir()): string[] {
	const patterns: string[] = [];
	for (const name of ["config.json", "config.local.json"]) {
		try {
			const file = join(dir, "extensions", "pi-permission-system", name);
			const rules = JSON.parse(readFileSync(file, "utf8"))?.permission?.external_directory;
			if (rules && typeof rules === "object") {
				for (const [pattern, action] of Object.entries(rules)) {
					if (action === "allow") patterns.push(pattern);
				}
			}
		} catch {
			// absent or malformed: no extra allowances
		}
	}
	return patterns;
}

/**
 * Plugin wildcard semantics: `*` is greedy and crosses `/`, leading `~` expands.
 * A directory also matches as `dir/` so `/nix/store/*` covers `cd /nix/store`.
 */
export function matchesAllowed(patterns: readonly string[], target: string, home = homedir()): boolean {
	return patterns.some((pattern) => {
		const expanded = pattern === "~" || pattern.startsWith("~/") ? home + pattern.slice(1) : pattern;
		const source = expanded
			.split("*")
			.map((part) => part.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"))
			.join(".*");
		const regex = new RegExp(`^${source}$`, "s");
		return regex.test(target) || regex.test(`${target}/`);
	});
}
