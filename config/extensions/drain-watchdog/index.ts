/**
 * drain-watchdog: pure decision core + the #30/#32 live effect layer.
 *
 * Every function above the factory is deterministic and side-effect free: no
 * network, no clock, no subprocesses, no pi-API calls at runtime — this module
 * is the single pure seam the self-check asserts against (plans/drain-watchdog
 * flow.html sections 0-6, 10). The default export at the bottom is the pi
 * extension factory: the `/watchdog` command, the watchdog_target/complete/handoff/sync/done/stop
 * model tools (main sessions only), the ARMED tick loop, nudges via steer,
 * state/audit session entries, and every timer. Timers are created only
 * on arm, provider error, or restore (never in the factory body), and child sessions never reach any of it.
 *
 * Semantics locked by the design:
 *  - Esc/abort moves a running phase to PAUSED; PAUSED only leaves via `resume`
 *    (EVENT_PHASES in `transition` makes every other event a no-op there).
 *  - Child sessions (PI_SUBAGENT_ID set or --hc-agent-profile on argv): the factory registers nothing — no
 *    listeners, no commands, no timers.
 *  - The queue is an extension-held, tracker-agnostic ticket tree the model
 *    declares (watchdog_target) and keeps in sync (watchdog_complete/handoff/sync);
 *    the extension never calls the tracker. A run with no tickets declared
 *    refuses/pauses; it is never interpreted as "done" or an empty queue.
 *  - Tick order is fixed and the nudge is the last resort.
 *  - #38: the harness never reads run state files or names a flow; it only sees the ticket tree.
 *    The LLM decides completion: an idle tick with an empty frontier and no
 *    child only nudges (closing steps, then watchdog_done); the tick never completes.
 *
 * `progress` is dispatched by the live loop for child completion steers and
 * ticket-tree changes (complete/handoff/sync are progress by design, flow.html
 * section 5 — the breaker stays cold). The model decides completion: `llmDone`
 * (watchdog_done) is accepted from ARMED only when the ticket tree proves
 * nothing is left (`doneRefusal`).
 *
 * Imports `StringEnum` and `isRetryableAssistantError` from @earendil-works/pi-ai, so the module
 * needs pi-ai resolvable (checks.nix symlinks it from the pi runtime into the
 * copy's node_modules; a real session resolves it itself). It is not loadable
 * from a bare directory.
 *
 * ponytail: ladder lengths, breaker/hard-cap thresholds, and tick/stall/idle
 * budgets are fixed design defaults baked in below; make them configurable
 * when a second consumer needs different values. Provider errors (429 / 5xx /
 * network / quota) enter BACKOFF: a fixed minute ladder per kind, one probe timer,
 * an outage budget; auth errors PAUSE at once. No reset-time parsing, no jitter;
 * make either configurable when a real provider needs it.
 */

import { mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { isRetryableAssistantError, StringEnum } from "@earendil-works/pi-ai";
import type { AgentToolResult, ExtensionAPI, ExtensionCommandContext, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { truncateToWidth } from "@earendil-works/pi-tui";
import { Type } from "typebox";

// --- Types -------------------------------------------------------------------

type RuntimeMessage = Parameters<typeof isRetryableAssistantError>[0];

export type DrainPhase = "off" | "armed" | "backoff" | "paused" | "done";

type ProviderErrorKind = "transient" | "quota" | "auth" | "unknown";

export type DrainState = {
	phase: DrainPhase;
	/** Consecutive nudges without any progress event. */
	noProgressStreak: number;
	/** Total nudges this run — hard-cap budget. */
	nudgeCount: number;
	/** Earliest wall-clock ms the next nudge may fire (3/6/12/24/30 min ladder). */
	nextAllowedAt: number;
	pausedReason: string | null;
	/** Provider outage in progress (BACKOFF): ladder kind, rung (index into the ladder) and outage start. */
	backoffKind: "transient" | "quota" | null;
	backoffRung: number;
	backoffStartMs: number | null;
	/** M4: wall-clock ms of the last stallNotify; gates re-notifying every tick. */
	lastStallNotifyAt: number | null;
	/** The run's ticket tree (model-declared, persisted with the run). */
	tickets: Ticket[];
};

// --- Ticket tree (tracker-agnostic queue) ---------------------------------------

export type TicketState = "open" | "done" | "limbo";
/** Stored ticket: id is opaque (e.g. "KRIPT-222", "#38"). */
export type Ticket = { id: string; state: TicketState; blockedBy: string[]; reason?: string };
/** What the model sends: unsent fields keep their stored value (new ticket: open, no blockers). */
export type TicketInput = { id: string; state?: TicketState; blockedBy?: string[]; reason?: string };

export type TickObservation = {
	/** Main is mid-run or has pending messages / a blocking UI prompt. */
	running: boolean;
	pendingMessages: boolean;
	childCount: number;
	/** How long every activity source has been quiet. */
	allIdleForMs: number;
	/** A ticket tree is declared (false = fail closed). */
	queueOk: boolean;
	pickable: number;
	/** Time since the last counted progress event (ticket change, steer, handoff). */
	progressAgeMs: number;
	/** Live-child cap. Set = idle main with pickable work and a free slot gets a real (ladder-gated) nudge even while children run. Omitted = off. */
	maxParallel?: number;
};

/** What the effect layer saw when the model called watchdog_done. */
export type DoneObservation = {
	queueOk: boolean;
	pickable: number;
	childCount: number;
};

/**
 * Why a watchdog_done promise must be refused, or null when the run is really
 * finished. The model only supplies the claim; the ticket tree and the child count
 * decide. Limbo/leftover tickets never block DONE.
 */
export function doneRefusal(o: DoneObservation): string | null {
	if (!o.queueOk) return "no tickets are declared (watchdog_target); cannot verify that the run is finished";
	if (o.pickable > 0) return `${o.pickable} pickable ticket(s) remain; keep working, or mark them done (watchdog_complete) or limbo (watchdog_handoff)`;
	if (o.childCount > 0) return `${o.childCount} child session(s) are still running`;
	return null;
}

export type DrainAction =
	| { type: "wait" }
	| { type: "nudge" }
	| { type: "stallNotify" }
	| { type: "childCheck" }
	| { type: "pause"; reason: string }
	| { type: "done" }
	| { type: "probe"; delayMs: number };

export type DrainEvent =
	| { type: "arm"; queueOk: boolean; pickable: number }
	| { type: "off" }
	| { type: "resume" }
	| { type: "abort" }
	| { type: "tick"; obs: TickObservation }
	| { type: "providerError"; kind: ProviderErrorKind }
	| { type: "probeOk" }
	| { type: "llmStop"; reason?: string }
	// watchdog_done: the model's "promise". Carries the effect layer's live
	// observation; the core accepts it only when `doneRefusal` finds nothing left.
	| { type: "llmDone"; obs: DoneObservation }
	| { type: "progress" };

export type DrainTransition = {
	state: DrainState;
	action: DrainAction;
	refusal: string | null;
};

// --- Design-default parameters -----------------------------------------------

// ponytail: worst-case nudge latency after idle = IDLE_GRACE_MS + TICK_MS (the idle gate is only
// evaluated on a tick); fixed to 60s + 15s; add a one-shot idleSince+grace timer if a tick this
// frequent ever costs too much (each post-grace tick reads the ticket tree).
export const IDLE_GRACE_MS = 60_000;
export const TICK_MS = 15_000;
export const STALL_LIMIT_MS = 45 * 60_000;
/** Main idle this long while children run -> steer the LLM to check its subagents. ponytail: fixed to 10 min; no own cooldown, the model's turn resets the idle clock. */
export const CHILD_CHECK_IDLE_MS = 10 * 60_000;
export const BREAKER_K = 4;
export const HARD_CAP = 30;
/** Outage budgets: a provider outage longer than this (from backoffStartMs) PAUSES the run. */
export const TRANSIENT_OUTAGE_BUDGET_MS = 6 * 3_600_000;
export const QUOTA_OUTAGE_BUDGET_MS = 12 * 3_600_000;

/** Nudge cooldown ladder in minutes, capped at the last rung. */
const NUDGE_LADDER_MIN = [3, 6, 12, 24, 30];
/** Provider-outage probe ladders in minutes, capped at the last rung. */
const TRANSIENT_LADDER_MIN = [1, 2, 5, 10, 20, 30];
const QUOTA_LADDER_MIN = [30, 60, 120, 180];

// --- Initial state -----------------------------------------------------------

export const INITIAL_STATE: DrainState = {
	phase: "off",
	noProgressStreak: 0,
	nudgeCount: 0,
	nextAllowedAt: 0,
	pausedReason: null,
	backoffKind: null,
	backoffRung: 0,
	backoffStartMs: null,
	lastStallNotifyAt: null,
	tickets: [],
};

// --- Ticket tree functions ------------------------------------------------------

/** Reminder carried by tool results, nudges, PREP text and promptGuidelines. */
export const SYNC_REMINDER =
	"Keep ticket status in sync with the source tracker: move each ticket there when you call watchdog_complete / watchdog_handoff, and call watchdog_sync when the source changes unexpectedly (new, cancelled or re-blocked tickets).";

/** Enforced by prompt only (no hook): a spawn without `agent` falls to the default model + high thinking and burns quota. ponytail: prompt-level; add a tool_call block if models keep ignoring it. */
export const ROLE_MODEL_RULE =
	"Every child spawn (`hc_subagent`) MUST set `agent` to the role that fits its job: `implementer` for implementation or fix rounds, `standards-reviewer` for a standards/quick review and `deep-reviewer` for a deep review or security check, both only when the ticket asks for them. Each role already carries its own model alias and thinking level, so never spawn without `agent`, never use the default/main model, and never override `model` or `thinking` by hand. `hc_renew` reuses the finished child's agent and model.";

const TICKET_STATES: readonly TicketState[] = ["open", "done", "limbo"];

/** Boundary validation of model-sent tickets; fails closed on any malformed entry. */
export function parseTicketInputs(raw: unknown): { ok: true; tickets: TicketInput[] } | { ok: false; error: string } {
	if (!Array.isArray(raw) || raw.length === 0) return { ok: false, error: "tickets must be a non-empty array" };
	const seen = new Set<string>();
	const tickets: TicketInput[] = [];
	for (const item of raw) {
		if (typeof item !== "object" || item === null) return { ok: false, error: "every ticket must be an object" };
		const t = item as Record<string, unknown>;
		if (typeof t.id !== "string" || t.id.trim() === "") return { ok: false, error: "every ticket needs a non-empty string id" };
		if (seen.has(t.id)) return { ok: false, error: `duplicate ticket id ${JSON.stringify(t.id)}` };
		seen.add(t.id);
		if (t.state !== undefined && !TICKET_STATES.includes(t.state as TicketState)) return { ok: false, error: `ticket ${t.id}: state must be open, done or limbo` };
		if (t.blockedBy !== undefined && (!Array.isArray(t.blockedBy) || t.blockedBy.some((b) => typeof b !== "string"))) return { ok: false, error: `ticket ${t.id}: blockedBy must be an array of ids` };
		if (t.reason !== undefined && typeof t.reason !== "string") return { ok: false, error: `ticket ${t.id}: reason must be a string` };
		tickets.push({ id: t.id, state: t.state as TicketState | undefined, blockedBy: t.blockedBy as string[] | undefined, reason: t.reason as string | undefined });
	}
	return { ok: true, tickets };
}

/** Pickable = open and every blocker is a known, done ticket (unknown blocker = not done: fail closed). */
export function pickableIds(tickets: readonly Ticket[]): string[] {
	const byId = new Map(tickets.map((t) => [t.id, t]));
	return tickets.filter((t) => t.state === "open" && t.blockedBy.every((b) => byId.get(b)?.state === "done")).map((t) => t.id);
}

/** Counts for the done report; leftover = open but not pickable (blocked by limbo, unknown or cyclic blockers). */
export function ticketCounts(tickets: readonly Ticket[]): { done: number; limbo: number; leftover: string[] } {
	const pickable = new Set(pickableIds(tickets));
	return {
		done: tickets.filter((t) => t.state === "done").length,
		limbo: tickets.filter((t) => t.state === "limbo").length,
		leftover: tickets.filter((t) => t.state === "open" && !pickable.has(t.id)).map((t) => t.id),
	};
}

/** Upsert by id; unsent fields stay; no deletion; any state transition allowed. */
export function upsertTickets(current: readonly Ticket[], inputs: readonly TicketInput[]): { tickets: Ticket[]; summary: string; closed: string[]; changed: number } {
	const tickets = current.map((t) => ({ ...t }));
	const tally = new Map<string, number>();
	const closed: string[] = [];
	let changed = 0;
	const bump = (label: string) => {
		changed++;
		tally.set(label, (tally.get(label) ?? 0) + 1);
	};
	for (const input of inputs) {
		const idx = tickets.findIndex((t) => t.id === input.id);
		if (idx < 0) {
			const fresh: Ticket = { id: input.id, state: input.state ?? "open", blockedBy: input.blockedBy ?? [] };
			if (input.reason !== undefined) fresh.reason = input.reason;
			tickets.push(fresh);
			bump("new");
			if (fresh.state !== "open") closed.push(fresh.id);
			continue;
		}
		const old = tickets[idx]!;
		const next: Ticket = { id: old.id, state: input.state ?? old.state, blockedBy: input.blockedBy ?? old.blockedBy };
		const reason = input.reason ?? old.reason;
		if (reason !== undefined) next.reason = reason;
		const same = next.state === old.state && next.reason === old.reason && next.blockedBy.length === old.blockedBy.length && next.blockedBy.every((b, i) => b === old.blockedBy[i]);
		if (same) continue;
		bump(next.state !== old.state ? `${old.state}->${next.state}` : "updated");
		if (next.state !== "open") closed.push(next.id);
		tickets[idx] = next;
	}
	const parts = [...tally].map(([label, n]) => `${n} ${label}`);
	return { tickets, summary: `${changed} changed${parts.length > 0 ? `: ${parts.join(", ")}` : ""}`, closed, changed };
}

export type TicketEdit = { ok: true; tickets: Ticket[] } | { ok: false; error: string };

/** watchdog_complete: mark a known ticket done (idempotent). Unknown id fails closed. */
export function completeTicket(tickets: readonly Ticket[], id: string): TicketEdit {
	if (!tickets.some((t) => t.id === id)) return { ok: false, error: `unknown ticket ${JSON.stringify(id)}; declare it with watchdog_sync first` };
	return { ok: true, tickets: tickets.map((t) => (t.id === id ? { ...t, state: "done" as const } : t)) };
}

/** watchdog_handoff: mark a known ticket limbo (human review) with a required reason. */
export function handoffTicket(tickets: readonly Ticket[], id: string, reason: string): TicketEdit {
	if (reason.trim() === "") return { ok: false, error: "reason must not be empty" };
	if (!tickets.some((t) => t.id === id)) return { ok: false, error: `unknown ticket ${JSON.stringify(id)}; declare it with watchdog_sync first` };
	return { ok: true, tickets: tickets.map((t) => (t.id === id ? { ...t, state: "limbo" as const, reason: reason.trim() } : t)) };
}

/** The final report carried by the accepted watchdog_done result, notification and audit. */
export function doneReport(tickets: readonly Ticket[]): string {
	const { done, limbo, leftover } = ticketCounts(tickets);
	const lines = [`DONE: ${done} done, ${limbo} limbo, ${leftover.length} blocked-by-limbo.`];
	const limboTickets = tickets.filter((t) => t.state === "limbo");
	if (limboTickets.length > 0) lines.push(`Limbo (needs human review): ${limboTickets.map((t) => `${t.id} — ${t.reason ?? "no reason recorded"}`).join("; ")}`);
	if (leftover.length > 0) lines.push(`Not worked (blocked by limbo, unknown or cyclic blockers): ${leftover.join(", ")}`);
	return lines.join("\n");
}

function isStoredTicket(value: unknown): value is Ticket {
	if (typeof value !== "object" || value === null) return false;
	const t = value as Record<string, unknown>;
	return typeof t.id === "string" && TICKET_STATES.includes(t.state as TicketState) && Array.isArray(t.blockedBy) && t.blockedBy.every((b) => typeof b === "string") && (t.reason === undefined || typeof t.reason === "string");
}

// --- Arm gating ---------------------------------------------------------------

/** Refusal reason for arming, or null when the run may arm. */
export function armRefusal(pickable: number, queueOk: boolean): string | null {
	if (!queueOk) return "no tickets declared; refusing to arm";
	if (pickable <= 0) return "no pickable work (pickable = 0); refusing to arm";
	return null;
}

// --- Child sessions -----------------------------------------------------------

/**
 * Child sessions never run the watchdog: no timers, no nudges, no state.
 * Callers no-op when this returns true. hc children carry the --hc-agent-profile
 * launch flag instead of an environment marker; legacy pi-herdr-agents children
 * set PI_SUBAGENT_ID.
 */
export function isChildSession(env: Record<string, string | undefined>, argv: readonly string[] = process.argv): boolean {
	return Boolean(env.PI_SUBAGENT_ID) || argv.includes("--hc-agent-profile");
}

// --- Provider error classification ---------------------------------------------

/** HTTP status code with context (`status`, `HTTP/x`, `response code`, `code`); a bare number never matches. */
const statusCode = (codes: string): RegExp =>
	new RegExp(`\\b(?:status|http(?:/[\\d.]+)?|response code|code)\\W{0,3}(?:${codes})\\b`, "i");

// Quota text is matched BEFORE the runtime retry check: the runtime treats its own
// quota strings as non-retryable, and a "429 ..." quota body must not ride the
// transient ladder.
const QUOTA_PATTERNS = [
	/usage limit/i,
	/GoUsageLimitError/,
	/FreeUsageLimitError/,
	/subscription_sharing_usage_limit_exceeded/,
	/subscription_sharing_workplace_individual_usage_limit_exceeded/,
	/insufficient_quota/i,
	/available balance/i,
	/out of budget/i,
	/quota exceeded/i,
	/exhausted their quota/i,
	/cached quota state/i,
	/billing/i,
];

const AUTH_PATTERNS = [statusCode("401|403"), /^\s*(?:401|403)\b/, /invalid api key/i, /unauthorized/i, /forbidden/i];

// ponytail: pi-ai's `isRetryableAssistantError` has no bare Node errno codes; this
// supplement covers them. Drop an entry when pi-ai starts matching it.
const TRANSIENT_ERRNO = /\b(?:ECONNREFUSED|ECONNRESET|ETIMEDOUT|EPIPE)\b/;

/**
 * Order is quota -> auth -> transient -> unknown, so a quota/auth text that also
 * carries a transient-looking marker ("429 insufficient_quota") never rides the
 * transient ladder. Transient = the runtime's own retry verdict plus errno codes.
 */
export function classifyProviderError(message: string): ProviderErrorKind {
	if (QUOTA_PATTERNS.some((re) => re.test(message))) return "quota";
	if (AUTH_PATTERNS.some((re) => re.test(message))) return "auth";
	if (isRetryableAssistantError({ stopReason: "error", errorMessage: message } as RuntimeMessage)) return "transient";
	if (TRANSIENT_ERRNO.test(message)) return "transient";
	return "unknown";
}

type RunMessage = { role?: unknown; stopReason?: unknown; errorMessage?: unknown };

/**
 * Error text when the LAST assistant message of the run ended with stopReason
 * "error"; null otherwise (success, or aborted — abort is handled by agent_settled).
 */
export function extractLastError(messages: readonly RunMessage[]): string | null {
	for (let i = messages.length - 1; i >= 0; i--) {
		const m = messages[i];
		if (typeof m !== "object" || m === null || m.role !== "assistant") continue;
		if (m.stopReason !== "error") return null;
		return typeof m.errorMessage === "string" && m.errorMessage !== "" ? m.errorMessage : "unknown provider error";
	}
	return null;
}

/** Probe delay for a ladder rung in ms; rungs beyond the ladder clamp to the last step. Deterministic (no jitter). */
export function nextLadderDelayMs(kind: "transient" | "quota", rung: number): number {
	const ladder = kind === "quota" ? QUOTA_LADDER_MIN : TRANSIENT_LADDER_MIN;
	return ladder[Math.min(Math.max(rung, 0), ladder.length - 1)]! * 60_000;
}

/** Probe text: a minimal steer, not a prompt. */
export const PROBE_TEXT = "drain-watchdog probe: continue the drain flow.";

// NOTE (recorded): the cooldown ladder is keyed on the run's TOTAL nudge
// count, not the no-progress streak, so after 5 nudges every re-nudge waits 30
// min even with progress in between. Design wording ("grows per nudge without
// progress") is ambiguous; revisit when #35 shows real stall-recovery timing.
function nudgeLadderDelayMs(nudgeNumber: number): number {
	return NUDGE_LADDER_MIN[Math.min(Math.max(nudgeNumber - 1, 0), NUDGE_LADDER_MIN.length - 1)] * 60_000;
}

// --- Tool gate -----------------------------------------------------------------

/**
 * Ticket/stop/done tool availability gate. The tools exist only in the
 * main-session factory, but a registered tool must still refuse when the
 * factory somehow runs in a child context (children can NEVER invoke them,
 * flow.html section 5) and when no watchdog run is live (nothing to update,
 * nothing to pause). Smallest sound no-active-run behavior: an error result —
 * a ticket edit would otherwise look recorded when it did nothing.
 */
export type ToolGate =
	| { ok: true }
	| { ok: false; error: string };

export type WatchdogToolKind = "complete" | "handoff" | "sync" | "stop" | "done";

export function watchdogToolGate(kind: WatchdogToolKind, childSession: boolean, phase: DrainPhase): ToolGate {
	if (childSession) return { ok: false, error: `watchdog_${kind} is main-session only; child sessions cannot invoke it` };
	if (phase === "off" || phase === "done") return { ok: false, error: `watchdog_${kind} ignored: no active watchdog run (phase ${phase}); arm one with /watchdog first` };
	return { ok: true };
}

// --- Live-loop helpers (#30 effect layer decisions) -------------------------
// #30's factory consumes these; all decisions stay pure and asserted here so the
// ONE test seam of #27 holds. No pi API types appear above the factory below.

export type WatchdogSubcommand = { sub: "prep" | "pause" | "resume" | "off" | "status" | "tree" | "parallel"; ref: string | null };

/**
 * Argument grammar of `/watchdog`: `resume` / `off` / `status` are control
 * subcommands; anything else (including `on` with an optional ref) enters PREP.
 */
export function parseWatchdogSubcommand(args: string): WatchdogSubcommand {
	const trimmed = args.trim();
	const first = (trimmed.split(/\s+/)[0] ?? "").toLowerCase();
	if (first === "pause") return { sub: "pause", ref: null };
	if (first === "resume") return { sub: "resume", ref: null };
	if (first === "off") return { sub: "off", ref: null };
	if (first === "status") return { sub: "status", ref: null };
	if (first === "tree") return { sub: "tree", ref: null };
	if (first === "parallel") {
		const rest = trimmed.slice(first.length).trim();
		return { sub: "parallel", ref: rest === "" ? null : rest };
	}
	if (first === "") return { sub: "prep", ref: null };
	if (first === "on") {
		const rest = trimmed.slice(first.length).trim();
		return { sub: "prep", ref: rest === "" ? null : rest };
	}
	return { sub: "prep", ref: trimmed };
}

/**
 * watchdog_target availability gate: main session only, and only while a
 * discovery request from /watchdog is pending (the model must not choose a run
 * target on its own initiative). `/watchdog` always starts with discovery: the
 * tracker is the model's business, never the extension's.
 */
export function targetToolGate(childSession: boolean, discovering: boolean): ToolGate {
	if (childSession) return { ok: false, error: "watchdog_target is main-session only; child sessions cannot invoke it" };
	if (!discovering) return { ok: false, error: "watchdog_target ignored: no target selection is pending; the operator starts one with /watchdog" };
	return { ok: true };
}

export const SUBAGENT_SPAWN_TOOLS = ["hc_subagent", "hc_renew"] as const;
/** pi-hc-agents launches new children with hc_subagent and reuses a finished child with hc_renew.
 *  ponytail: fragile pairing — a session restart drops armed counts while
 *  panes keep running; count drifts after a restart until every child exits. */
export function isSubagentSpawnTool(toolName: string): boolean {
	return (SUBAGENT_SPAWN_TOOLS as readonly string[]).includes(toolName);
}

/** Hard semaphore on live children while a run is active (RAM guard). Prompt text alone
 *  was ignored by the model: 6 sessions ran at once. Max 4 tickets in parallel = 4 live children
 *  (the serialized merger counts too and waits for a free slot).
 *  ponytail: fixed to 4; make configurable when a host needs another width. */
export const MAX_LIVE_CHILDREN = 4;

/** Host-configured cap (Nix option programs.pi-coding-agent.watchdog.maxParallel -> PI_WATCHDOG_MAX_PARALLEL).
 *  Unset, empty, or anything but a positive integer falls back to the default. */
export function readMaxLiveChildren(env: Record<string, string | undefined>): number {
	const raw = env.PI_WATCHDOG_MAX_PARALLEL?.trim();
	if (!raw || !/^[0-9]+$/.test(raw)) return MAX_LIVE_CHILDREN;
	const n = Number.parseInt(raw, 10);
	return n > 0 ? n : MAX_LIVE_CHILDREN;
}

/** Operator override of the live-child cap (`/watchdog parallel <n>`): a whole number 1..MAX_PARALLEL_OVERRIDE, else null.
 *  ponytail: ceiling fixed to 32 as a typo/RAM sanity guard; make configurable when a host needs more. */
export const MAX_PARALLEL_OVERRIDE = 32;
export function parseParallelOverride(raw: string | null): number | null {
	if (raw === null || !/^[0-9]+$/.test(raw.trim())) return null;
	const n = Number.parseInt(raw.trim(), 10);
	return n >= 1 && n <= MAX_PARALLEL_OVERRIDE ? n : null;
}

/** Gate for a spawn tool call: `live` = confirmed children, `reserved` = calls admitted but not yet resulted. */
export function spawnGate(active: boolean, live: number, reserved: number, max: number = MAX_LIVE_CHILDREN): { block: false } | { block: true; reason: string } {
	if (!active || live + reserved < max) return { block: false };
	return {
		block: true,
		reason: `drain-watchdog: ${live + reserved} of ${max} child sessions already running (RAM limit). Do not spawn more; wait for a child to finish (its hc_send report wakes you), then spawn the next pipeline step.`,
	};
}

/** Child reports and automatic notices arrive in the main session as an `hc-message`
 *  custom message whose details name the sender address; only senders in the live
 *  child map count as completion. */
export function isSubagentCompletionNotice(customType: unknown): boolean {
	return customType === "hc-message";
}

/**
 * Nudge text (flow.html section 2): tell the model to never stop with a
 * question, continue its flow, and hand off what it may not work on.
 */
export function buildNudgeText(p: { target: string | null; pickable: number; checkCommand?: string | null; maxParallel?: number }): string {
	const target = p.target === null ? "the accepted tickets" : p.target;
	if (p.pickable <= 0) {
		// Empty frontier, no child: the LLM decides it is finished (the tick never completes the run).
		return [
			`drain-watchdog: unattended run on ${target}; you are idle with no pickable ticket and no child running.`,
			"No pickable ticket and no child running: finish any closing steps (merge, PR, cleanup), then call watchdog_done; do not open new work. The watchdog verifies the ticket tree and completes the run at once.",
			SYNC_REMINDER,
		].join("\n");
	}
	const checkClause = p.checkCommand ? `the operator's checkCommand \`${p.checkCommand}\` exactly as written` : "the exact checkCommand";
	return [
		`drain-watchdog: unattended run on ${target}; you are idle with ${p.pickable} pickable ticket(s) in the watchdog ticket tree. Do not ask the user — continue the drain flow you are running now. Work in parallel, not one ticket at a time: read the frontier fresh and, while slots are free (PARALLEL_WIDTH = ${p.maxParallel ?? MAX_LIVE_CHILDREN}; the watchdog hard-blocks a live child beyond that), start independent pickable tickets, each in its own worktree. All work merges into the target's integration/<slug> branch, so parallel tickets stay close to the same base and conflicts stay small.`,
		`Do not implement a ticket yourself: stay source-read-only and implement only what each ticket asks, as child agents. Fresh implementer in the ticket's worktree, then you run ${checkClause}. Spawn a standards-reviewer or deep-reviewer only when the ticket itself asks for a standards review, deep review, or security check; the watchdog run adds no review gates of its own, and coding standards, linter strictness, and review depth are the ticket's and the operator's concern. A FAIL goes back to a fresh implementer with the findings pointer. The pipelines of different tickets overlap: when one ticket's child finishes, advance that ticket at once and keep the other tickets' implementers (and any requested reviewers) running; never wait for one ticket's whole pipeline before starting the next ticket's.`,
		"Ambiguous or product-question tickets, and low-tolerance work (auth/authz, secrets/credentials, DB migrations, public API contracts, money/billing, data deletion, irreversible operations), must leave the tree through watchdog_handoff (limbo, human review) instead of waiting; finished tickets go through watchdog_complete.",
		ROLE_MODEL_RULE,
		SYNC_REMINDER,
		"When no pickable ticket is left and no child is running, finish any closing steps (merge, PR, cleanup), then call watchdog_done; do not open new work.",
	].join("\n");
}

/** Sent when the main has been idle >= CHILD_CHECK_IDLE_MS while children run. */
export function buildChildCheckText(p: { target: string | null; children: number }): string {
	const target = p.target === null ? "the accepted tickets" : p.target;
	return [
		`drain-watchdog: unattended run on ${target}; you have been idle for over ${CHILD_CHECK_IDLE_MS / 60_000} minutes with ${p.children} child session(s) running.`,
		"Check the status of every running subagent now (hc_agents/hc_read or their herdr panes). Handle each: a finished child's result advances its ticket pipeline at once; a stuck, errored, or silent child gets a steer, a resume, or a fresh replacement (stay within PARALLEL_WIDTH); a healthy child needs nothing. Do not ask the user and do not implement tickets yourself. When every child is healthy and nothing else is actionable, end your turn.",
		ROLE_MODEL_RULE,
		SYNC_REMINDER,
	].join("\n");
}

// --- Oversized-ticket split trigger -----------------------------------------

/** Per-role run budgets (seconds): a child that FAILs after running longer than this means the ticket is too big.
 *  Mirrors config/prompts/executor.md (SPLIT procedure); change the two together.
 *  ponytail: fixed to 10/10/15 min; make configurable when a second host needs other budgets. */
export const SPLIT_BUDGET_S: Readonly<Record<string, number>> = {
	implementer: 10 * 60,
	"standards-reviewer": 10 * 60,
	"deep-reviewer": 15 * 60,
};
export const SPLIT_DEPTH_CAP = 5;

/** True when a finished child ran past its role budget AND ended FAIL. A fast FAIL goes to the fix loop, a PASS never splits. */
export function shouldSplit(agent: unknown, elapsedS: unknown, content: unknown): boolean {
	if (typeof agent !== "string" || typeof elapsedS !== "number" || typeof content !== "string") return false;
	const budget = SPLIT_BUDGET_S[agent];
	if (budget === undefined || elapsedS <= budget) return false;
	return /\bverdict\s*:\s*\**\s*FAIL\b/i.test(content);
}

/** Steer sent when `shouldSplit` fires: orchestrator reviews the ticket and splits it into smaller children. Not a nudge (no count, no ladder). */
export function buildSplitText(p: { target: string | null; child: string; agent: string; elapsedS: number }): string {
	const target = p.target === null ? "the accepted tickets" : p.target;
	const budgetMin = (SPLIT_BUDGET_S[p.agent] ?? 0) / 60;
	return [
		`drain-watchdog: unattended run on ${target}; child "${p.child}" (${p.agent}) ended with verdict FAIL after ${Math.round(p.elapsedS / 60)} min, over its ${budgetMin} min budget. A FAIL this slow means the ticket is too large for one pass: do not run another fix pass on it as is.`,
		`Review that ticket's scope against the findings and split it, now, without asking the human. This is the same trigger as the executor SPLIT procedure: if you already split this ticket for this result, do nothing more. Depth cap ${SPLIT_DEPTH_CAP} (origin body marker \`split-depth: N\`); at the cap, or when no strictly smaller scope exists, hand the origin off with watchdog_handoff instead.`,
		"Write the children by following the to-tickets skill (read it): tracer-bullet vertical slices, each sized for one fresh context window, each with its blocking edges and acceptance criteria. Skip its step 4 (quiz the user): the breakdown is approved by this instruction. Publish to the tracker in dependency order, `ready-for-agent`, each child body carrying `parent: #<origin>` and `split-depth: <N+1>`.",
		"The original ticket is never rewritten: no edit of its title, body, acceptance criteria or labels, and it is never closed or replaced; the split only adds children. The one change allowed on the origin is the native blocked_by link to each child (executor SPLIT procedure step e), so it waits for them. Keep its worktree and branch; partial work is a pointer for the children.",
		"Then call watchdog_sync in one call: every child as an open ticket whose blockedBy is the origin's original blockers (resend them in full) plus any sibling it depends on, and the origin with blockedBy = its original blockers plus all the children (blockedBy replaces, so send the whole list). Run the sync before spawning anything for these tickets so the tree matches the tracker.",
		ROLE_MODEL_RULE,
		SYNC_REMINDER,
	].join("\n");
}

// --- Operator UI (persistent widget + command completion) --------------------

export type WidgetView = {
	phase: DrainPhase;
	/** PREP in flight while the core is still OFF: discovery or arm confirmation. */
	prep: "discover" | "proof" | null;
	target: string | null;
	pickable: number;
	children: number;
	nudgeCount: number;
	noProgressStreak: number;
	idleMs: number;
	/** Time until the watchdog may nudge (idle grace and cooldown); 0 = due at the next tick. */
	nudgeInMs?: number;
	/** Time since the run armed (persisted across restarts); undefined = unknown/not running. */
	runningMs?: number;
	pausedReason: string | null;
	backoffKind: "transient" | "quota" | null;
	backoffRung: number;
};

const ANSI = { reset: "\x1b[0m", bold: "\x1b[1m", dim: "\x1b[2m", red: "\x1b[31m", green: "\x1b[32m", yellow: "\x1b[33m", cyan: "\x1b[36m" } as const;
const paint = (color: keyof typeof ANSI, text: string): string => `${ANSI[color]}${text}${ANSI.reset}`;

function clock(ms: number): string {
	const total = Math.max(0, Math.floor(ms / 1000));
	return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, "0")}`;
}

/** Elapsed time for operators: `45s`, `12m 03s`, `2h 05m`. */
export function formatDuration(ms: number): string {
	const total = Math.max(0, Math.floor(ms / 1000));
	const h = Math.floor(total / 3600);
	const m = Math.floor((total % 3600) / 60);
	const sec = total % 60;
	if (h > 0) return `${h}h ${String(m).padStart(2, "0")}m`;
	if (m > 0) return `${m}m ${String(sec).padStart(2, "0")}s`;
	return `${sec}s`;
}

/**
 * ASCII dependency tree of the ticket list: blockers are parents, the tickets they
 * block are children. A ticket with several blockers hangs under its first known
 * blocker and lists the rest inline. Pure; no LLM, no tracker. Cycles and tickets
 * blocked only by unknown ids are still shown (never silently dropped).
 * `color`: done lines green, limbo lines yellow (ANSI; off by default so tests and plain callers get text).
 */
export function renderTicketTree(tickets: readonly Ticket[], color = false): string {
	if (tickets.length === 0) return "(no tickets declared)";
	const byId = new Map(tickets.map((t) => [t.id, t]));
	const pickable = new Set(pickableIds(tickets));
	const children = new Map<string, Ticket[]>();
	const roots: Ticket[] = [];
	for (const t of tickets) {
		const parent = t.blockedBy.find((b) => b !== t.id && byId.has(b));
		if (parent === undefined) roots.push(t);
		else children.set(parent, [...(children.get(parent) ?? []), t]);
	}
	const seen = new Set<string>();
	const label = (t: Ticket): string => {
		const mark = t.state === "done" ? "\u2713" : t.state === "limbo" ? "!" : pickable.has(t.id) ? "\u25cf" : "\u25cb";
		const parent = t.blockedBy.find((b) => b !== t.id && byId.has(b));
		const extra = t.blockedBy.filter((b) => b !== parent).map((b) => (byId.get(b) === undefined ? `${b}?` : b));
		const notes = [t.state === "limbo" && t.reason ? `limbo: ${t.reason}` : null, extra.length > 0 ? `also blocked by ${extra.join(", ")}` : null].filter((x) => x !== null);
		const text = `${mark} ${t.id}${notes.length > 0 ? ` (${notes.join("; ")})` : ""}`;
		return color && t.state === "done" ? paint("green", text) : color && t.state === "limbo" ? paint("yellow", text) : text;
	};
	const lines: string[] = [];
	const walk = (t: Ticket, prefix: string, last: boolean, top: boolean) => {
		seen.add(t.id);
		lines.push(top ? label(t) : `${prefix}${last ? "\u2514\u2500 " : "\u251c\u2500 "}${label(t)}`);
		const kids = (children.get(t.id) ?? []).filter((k) => !seen.has(k.id));
		const next = top ? "" : `${prefix}${last ? "   " : "\u2502  "}`;
		kids.forEach((k, i) => walk(k, next, i === kids.length - 1, false));
	};
	for (const r of roots) walk(r, "", true, true);
	for (const t of tickets) if (!seen.has(t.id)) walk(t, "", true, true); // cycle members
	const c = ticketCounts(tickets);
	lines.push("", `\u2713 done ${c.done} \u00b7 \u25cf pickable ${pickable.size} \u00b7 \u25cb blocked ${c.leftover.length} \u00b7 ! limbo ${c.limbo} \u00b7 total ${tickets.length}`);
	return lines.join("\n");
}

/**
 * The persistent watchdog widget (string[] above the editor), or null when
 * there is nothing to show (OFF without a PREP). Green ARMED, yellow
 * BACKOFF, cyan PREP, red PAUSED, dim DONE. Pure: the effect layer
 * supplies the view and the clock.
 */
export function watchdogWidgetLines(v: WidgetView): string[] | null {
	if (v.phase === "off" && v.prep === null) return null;
	let head: string;
	let color: keyof typeof ANSI;
	let hint: string;
	let body: string;
	switch (v.phase) {
		case "armed":
			[head, color, hint] = ["\u25cf ARMED", "green", "/watchdog status \u00b7 Esc jeda \u00b7 /watchdog off"];
			break;
		case "backoff":
			[head, color, hint] = [`\u25d0 BACKOFF${v.backoffKind === null ? "" : ` (${v.backoffKind})`}`, "yellow", "probe otomatis \u00b7 Esc jeda \u00b7 /watchdog off"];
			break;
		case "paused":
			[head, color, hint] = ["\u25cb PAUSED", "red", "/watchdog resume \u00b7 /watchdog off"];
			break;
		case "done":
			[head, color, hint] = ["\u2713 DONE", "dim", "/watchdog off untuk membersihkan"];
			break;
		default:
			[head, color, hint] = [v.prep === "discover" ? "\u2026 PREP: memilih target" : "\u2026 PREP: bukti kesiapan", "cyan", "jawab pertanyaan model \u00b7 /watchdog off batal"];
	}
	const ref = (v.target === null ? "(target belum dipilih)" : v.target) + (v.runningMs === undefined ? "" : ` \u00b7 jalan ${formatDuration(v.runningMs)}`);
	if (v.phase === "paused") body = `${v.pausedReason ?? "alasan tidak tercatat"}`;
	else if (v.phase === "off" || v.phase === "done") body = `${v.pickable} pickable terakhir`;
	else if (v.phase === "backoff") body = `error provider \u00b7 ${v.pickable} pickable \u00b7 ${v.children} jalan \u00b7 probe otomatis, percobaan ke-${v.backoffRung + 1}`;
	else body = `${v.pickable} pickable \u00b7 ${v.children} jalan \u00b7 nudge ${v.nudgeCount}/${HARD_CAP} \u00b7 idle ${clock(v.idleMs)} \u00b7 ${v.nudgeInMs === undefined ? "" : v.nudgeInMs > 0 ? `nudge dalam ${clock(v.nudgeInMs)} \u00b7 ` : "nudge di tick berikut \u00b7 "}breaker ${v.noProgressStreak}/${BREAKER_K}`;
	return [
		`${paint(color, "\u250c")} watchdog ${paint("bold", paint(color, head))} ${paint(color, "\u2500\u2500\u2500\u2500\u2500\u2500\u2500\u2500")}`,
		`${paint(color, "\u2502")} ${ref}`,
		`${paint(color, "\u2502")} ${v.phase === "paused" ? paint("red", body) : body}`,
		`${paint(color, "\u2514\u2500")} ${paint("dim", hint)}`,
	];
}

const WATCHDOG_SUBCOMMANDS: readonly { name: string; description: string }[] = [
	{ name: "status", description: "Tampilkan fase, target, nudge, dan antrean" },
	{ name: "tree", description: "Gambar pohon ticket (ASCII, tanpa LLM)" },
	{ name: "parallel", description: "Ubah batas child paralel run ini: parallel <n> (turun tidak menghentikan yang jalan)" },
	{ name: "pause", description: "Pause run yang sedang jalan (stop nudge; tidak membatalkan turn)" },
	{ name: "resume", description: "Lanjutkan run yang PAUSED" },
	{ name: "off", description: "Matikan watchdog dan batalkan PREP" },
	{ name: "on", description: "Mulai PREP (opsional: on <ref>)" },
];

/**
 * Argument completion for `/watchdog`: only the first word completes
 * (`/watchdog sta` -> `status`); a ref or anything with a space gets none.
 */
export function watchdogCompletions(prefix: string): { value: string; label: string; description: string }[] | null {
	if (/\s/.test(prefix)) return null;
	const p = prefix.toLowerCase();
	const hits = WATCHDOG_SUBCOMMANDS.filter((c) => c.name.startsWith(p)).map((c) => ({ value: c.name, label: c.name, description: c.description }));
	return hits.length === 0 ? null : hits;
}

const STATE_ENTRY_TYPE = "drain-watchdog-state";

/** How long the restore dialog waits before the saved run resumes by itself. */
const RESTORE_CONFIRM_MS = 60_000;

/** Valid DrainPhase values, for restoring persisted state without trusting it. */
const DRAIN_PHASES: readonly DrainPhase[] = ["off", "armed", "backoff", "paused", "done"];

/**
 * A live run a new PREP must not replace (the run is being observed: work,
 * backoff probe). `/watchdog off` is the way out; PAUSED has
 * its own resume path. One definition, used by the PREP guard and the status
 * detail line, so a phase added to the live loop cannot silently miss a guard
 * again.
 */
export const isActivePhase = (phase: DrainPhase): boolean => phase === "armed" || phase === "backoff";

/**
 * Latest valid persisted watchdog state from session entries (null when the
 * session has none). Entries from before the last compaction may be gone, and
 * a fresh run keeps the latest valid entry only — garbage is ignored, never
 * half-applied. ponytail: entries pruned by a null-keeping compaction can lose
 * the state; the watchdog then restores OFF and waits for /watchdog again.
 */
/**
 * Per-field shape validation for restoreDrainState. A naive `typeof value ===
 * typeof fallback` check (the original approach) breaks every nullable field:
 * `typeof null === "object"`, so a real persisted string/number value never
 * matches a `null` fallback and is wrongly discarded. Each DrainState key is
 * validated against its actual declared type instead.
 */
function isValidDrainField(key: string, value: unknown): boolean {
	switch (key) {
		case "phase":
			return typeof value === "string" && DRAIN_PHASES.includes(value as DrainPhase);
		case "noProgressStreak":
		case "nudgeCount":
		case "nextAllowedAt":
		case "backoffRung":
			return typeof value === "number" && Number.isFinite(value);
		case "backoffKind":
			return value === null || value === "transient" || value === "quota";
		case "backoffStartMs":
		case "lastStallNotifyAt":
			return value === null || (typeof value === "number" && Number.isFinite(value));
		case "pausedReason":
			return value === null || typeof value === "string";
		case "tickets":
			return Array.isArray(value) && value.every(isStoredTicket);
		default:
			return false;
	}
}

export function restoreDrainState(entries: readonly unknown[]): DrainState | null {
	// M5(c): session entries are untrusted/heterogeneous (hence every branch below
	// re-checks shape at runtime); a narrower object-literal parameter type only
	// pretended to type-check and rejected tsc's own malformed-input test cases
	// (null, a bare string, a `role`-bearing message entry) that this function
	// must tolerate.
	for (let i = entries.length - 1; i >= 0; i--) {
		const e = entries[i];
		if (typeof e !== "object" || e === null) continue;
		const entry = e as { type?: unknown; customType?: unknown; data?: unknown };
		if (entry.type !== "custom" || entry.customType !== STATE_ENTRY_TYPE) continue;
		if (typeof entry.data !== "object" || entry.data === null) continue;
		const data = entry.data as Record<string, unknown>;
		const phase = data.phase;
		if (typeof phase !== "string" || !DRAIN_PHASES.includes(phase as DrainPhase)) continue;
		const merged: Record<string, unknown> = { ...INITIAL_STATE };
		for (const key of Object.keys(INITIAL_STATE)) {
			if (!Object.hasOwn(data, key)) continue;
			const value = data[key];
			// H4: `typeof value === typeof fallback` broke every nullable field
			// (`typeof null === "object"`), so validate each key by its real shape.
			if (isValidDrainField(key, value)) merged[key] = value;
		}
		merged.phase = phase;
		return merged as DrainState;
	}
	return null;
}

/**
 * The run target (opaque id string) persisted with the state entry, restored
 * separately so the pure DrainState shape stays untouched. Latest entry wins;
 * an invalid value degrades to null.
 */
export function restoreRunTarget(entries: readonly unknown[]): string | null {
	for (let i = entries.length - 1; i >= 0; i--) {
		const e = entries[i];
		if (typeof e !== "object" || e === null) continue;
		const entry = e as { type?: unknown; customType?: unknown; data?: unknown };
		if (entry.type !== "custom" || entry.customType !== STATE_ENTRY_TYPE) continue;
		if (typeof entry.data !== "object" || entry.data === null) continue;
		const value = (entry.data as { runTarget?: unknown }).runTarget;
		return typeof value === "string" && value.trim() !== "" ? value : null;
	}
	return null;
}

/** Active run time (ms, ARMED phase only) rides the state entry like runTarget so it survives a restart; invalid -> null. */
export function restoreRunActiveMs(entries: readonly unknown[]): number | null {
	for (let i = entries.length - 1; i >= 0; i--) {
		const e = entries[i];
		if (typeof e !== "object" || e === null) continue;
		const entry = e as { type?: unknown; customType?: unknown; data?: unknown };
		if (entry.type !== "custom" || entry.customType !== STATE_ENTRY_TYPE) continue;
		if (typeof entry.data !== "object" || entry.data === null) continue;
		const value = (entry.data as { runActiveMs?: unknown }).runActiveMs;
		return typeof value === "number" && Number.isFinite(value) && value >= 0 ? value : null;
	}
	return null;
}

/** Operator override of the child cap rides the state entry like runTarget; invalid -> null (host default). */
export function restoreRunMaxParallel(entries: readonly unknown[]): number | null {
	for (let i = entries.length - 1; i >= 0; i--) {
		const e = entries[i];
		if (typeof e !== "object" || e === null) continue;
		const entry = e as { type?: unknown; customType?: unknown; data?: unknown };
		if (entry.type !== "custom" || entry.customType !== STATE_ENTRY_TYPE) continue;
		if (typeof entry.data !== "object" || entry.data === null) continue;
		const value = (entry.data as { runMaxParallel?: unknown }).runMaxParallel;
		return typeof value === "number" && Number.isInteger(value) && value >= 1 && value <= MAX_PARALLEL_OVERRIDE ? value : null;
	}
	return null;
}

/** The run's operator-declared checkCommand rides the state entry like runTarget; invalid -> null. */
export function restoreRunCheck(entries: readonly unknown[]): string | null {
	for (let i = entries.length - 1; i >= 0; i--) {
		const e = entries[i];
		if (typeof e !== "object" || e === null) continue;
		const entry = e as { type?: unknown; customType?: unknown; data?: unknown };
		if (entry.type !== "custom" || entry.customType !== STATE_ENTRY_TYPE) continue;
		if (typeof entry.data !== "object" || entry.data === null) continue;
		const value = (entry.data as { runCheck?: unknown }).runCheck;
		return typeof value === "string" && value.trim() !== "" ? value : null;
	}
	return null;
}

// --- Disk state (survives pi reload and restart) -----------------------------------
/** ponytail: one run per cwd, fixed path <cwd>/.pi/watchdog/state.json; add per-session files when parallel runs in one cwd exist. */
export const stateFilePath = (cwd: string): string => join(cwd, ".pi", "watchdog", "state.json");

/** Atomic write (tmp + rename). The dir carries its own .gitignore so a repo stays clean. */
export function writeStateFile(cwd: string, data: Record<string, unknown>): void {
	const file = stateFilePath(cwd);
	const dir = join(cwd, ".pi", "watchdog");
	mkdirSync(dir, { recursive: true });
	writeFileSync(join(dir, ".gitignore"), "*\n");
	writeFileSync(`${file}.tmp`, JSON.stringify(data));
	renameSync(`${file}.tmp`, file);
}

/** The saved state wrapped as a session-style entry list, so the existing restore* readers apply; [] when absent or unreadable. */
export function readStateFileEntries(cwd: string): unknown[] {
	try {
		const data: unknown = JSON.parse(readFileSync(stateFilePath(cwd), "utf8"));
		return typeof data === "object" && data !== null ? [{ type: "custom", customType: STATE_ENTRY_TYPE, data }] : [];
	} catch {
		return [];
	}
}

// --- State machine ---------------------------------------------------------------
const WAIT: DrainAction = { type: "wait" };
const stay = (state: DrainState): DrainTransition => ({ state, action: WAIT, refusal: null });

const PAUSE_REASON = {
	queue: "no tickets declared in the watchdog ticket tree",
	auth: "provider auth error; needs human",
	outage: "provider outage budget exhausted",
	breaker: "no progress after breaker nudges; run paused",
	hardCap: "hard nudge cap reached; run paused",
	abort: "aborted (Esc/abort)",
	llmStop: "watchdog_stop",
} as const;

/** watchdog_stop's own reason text overrides the generic llmStop reason when given. */
const stopReason = (reason: string | undefined): string =>
	reason === undefined || reason.trim() === "" ? PAUSE_REASON.llmStop : reason.trim();

const toPaused = (state: DrainState, reason: string): DrainTransition => ({
	state: { ...state, phase: "paused", pausedReason: reason },
	action: { type: "pause", reason },
	refusal: null,
});

/**
 * Which phases each event may act from; every other (phase, event) pair is a
 * no-op enforced once at the top of `transition`. OFF, PAUSED and DONE own
 * almost nothing on purpose: only `arm` (from OFF) and `resume` (from PAUSED)
 * leave them, and DONE is terminal (a new run starts from INITIAL_STATE).
 * `llmDone` (watchdog_done) is accepted from ARMED only, and only with a live
 * observation that `doneRefusal` clears (no pickable ticket, no children); a
 * refused claim is a no-op that keeps the run going, and the tool reports the
 * reason back to the model. BACKOFF never accepts it: a provider outage is not
 * a finished run.
 */
const EVENT_PHASES: Record<DrainEvent["type"], readonly DrainPhase[]> = {
	arm: ["off"],
	off: ["armed", "backoff", "paused"],
	resume: ["paused"],
	abort: ["armed", "backoff"],
	tick: ["armed"],
	providerError: ["armed", "backoff"],
	probeOk: ["backoff"],
	llmStop: ["armed", "backoff"],
	llmDone: ["armed"],
	progress: ["armed", "backoff"],
};

/**
 * Provider error from the last ended run. Auth pauses at once. Otherwise enter
 * BACKOFF at rung 0 (quota -> quota ladder, everything else incl. unknown ->
 * transient ladder) or, already in BACKOFF, escalate one rung; a quota error
 * upgrades a transient outage to the quota ladder (rung 0). The outage budget
 * of the outage kind is measured from backoffStartMs; exceeded => PAUSED.
 * Backoff never counts toward the breaker or hard cap (only nudges do).
 * ponytail: unknown errors are not breaker-counted; the outage budget bounds them.
 */
function onProviderError(state: DrainState, kind: ProviderErrorKind, now: number): DrainTransition {
	if (kind === "auth") return toPaused(state, PAUSE_REASON.auth);
	const inBackoff = state.phase === "backoff";
	const upgrade = inBackoff && kind === "quota" && state.backoffKind !== "quota";
	const outageKind: "transient" | "quota" = inBackoff && !upgrade ? (state.backoffKind ?? "transient") : kind === "quota" ? "quota" : "transient";
	const budget = outageKind === "quota" ? QUOTA_OUTAGE_BUDGET_MS : TRANSIENT_OUTAGE_BUDGET_MS;
	if (state.backoffStartMs !== null && now - state.backoffStartMs >= budget) return toPaused(state, PAUSE_REASON.outage);
	const rung = inBackoff && !upgrade ? state.backoffRung + 1 : 0;
	return {
		state: {
			...state,
			phase: "backoff",
			backoffKind: outageKind,
			backoffRung: rung,
			backoffStartMs: state.backoffStartMs ?? now,
			pausedReason: null,
			nextAllowedAt: now,
		},
		action: { type: "probe", delayMs: nextLadderDelayMs(outageKind, rung) },
		refusal: null,
	};
}

/**
 * The only place a nudge is recorded: breaker and hard-cap
 * gate first, then count, streak and the 3/6/12/24/30 min cooldown. There is
 * deliberately no external "nudge" event — effects must not re-record.
 */
function recordNudge(
	state: DrainState,
	now: number,
	action: { type: "nudge" },
): DrainTransition {
	if (state.noProgressStreak >= BREAKER_K) return toPaused(state, PAUSE_REASON.breaker);
	if (state.nudgeCount >= HARD_CAP) return toPaused(state, PAUSE_REASON.hardCap);
	const nudgeCount = state.nudgeCount + 1;
	return {
		state: {
			...state,
			noProgressStreak: state.noProgressStreak + 1,
			nudgeCount,
			nextAllowedAt: now + nudgeLadderDelayMs(nudgeCount),
		},
		action,
		refusal: null,
	};
}

/** Idle main, a free slot, and more pickable tickets than live children.
 *  ponytail: in-progress tickets stay "pickable" in the tree and each live child works one ticket, so
 *  `pickable > childCount` approximates "an unstarted ticket exists"; refine when tickets carry an in-progress state. */
export function hasFreeSlot(obs: { pickable: number; childCount: number; maxParallel?: number }): boolean {
	return obs.maxParallel !== undefined && obs.childCount < obs.maxParallel && obs.pickable > obs.childCount;
}

function handleTick(state: DrainState, obs: TickObservation, now: number): DrainTransition {
	// Cycle-start activity: legitimately busy; the effect layer resets the idle clock.
	if (obs.running || obs.pendingMessages) return stay(state);
	// Idle grace shields steer deliveries that just landed.
	if (obs.allIdleForMs < IDLE_GRACE_MS) return stay(state);
	// Nudge cooldown (design order: cooldown gate sits before the queue observation).
	// Running children are exempt: the child check below is not a nudge and must not wait on the ladder.
	const cooling = now < state.nextAllowedAt;
	if (cooling && obs.childCount === 0) return stay(state);

	if (!obs.queueOk) return toPaused(state, PAUSE_REASON.queue);

	// Children running: observe only. A stall notifies; it never nudges the main.
	if (obs.childCount > 0) {
		// M4: progressAgeMs stays >= STALL_LIMIT_MS on every tick once stalled, so
		// without a cooldown this re-notified (and would re-run any future queue
		// re-check tied to it) on EVERY tick of an already-reported stall. Only
		// re-notify once another full stall window has passed since the last one.
		if (obs.progressAgeMs >= STALL_LIMIT_MS && (state.lastStallNotifyAt === null || now - state.lastStallNotifyAt >= STALL_LIMIT_MS)) {
			return { state: { ...state, lastStallNotifyAt: now }, action: { type: "stallNotify" }, refusal: null };
		}
		// Free slot + pickable work while main sits idle: a real nudge (ladder, breaker, hard cap apply)
		// so a raised parallel cap or a finished child actually gets refilled.
		if (!cooling && hasFreeSlot(obs)) return recordNudge(state, now, { type: "nudge" });
		// Main idle >= 10 min with children running: steer it to check them. Not a nudge
		// (no nudgeCount, no breaker, no ladder); the turn it triggers resets the idle clock.
		if (obs.allIdleForMs >= CHILD_CHECK_IDLE_MS) return { state, action: { type: "childCheck" }, refusal: null };
		return stay(state);
	}

	// Nudge is the last resort.
	return recordNudge(state, now, { type: "nudge" });
}

/** Fixed tick order per the design; the nudge is always the last resort. */
export function transition(state: DrainState, event: DrainEvent, now: number): DrainTransition {
	if (!EVENT_PHASES[event.type].includes(state.phase)) {
		// arm from OFF is the only place a refusal is reported; a no-op event never is.
		return stay(state);
	}
	switch (event.type) {
		case "arm": {
			const refusal = armRefusal(event.pickable, event.queueOk);
			if (refusal !== null) return { state, action: WAIT, refusal };
			return { state: { ...INITIAL_STATE, phase: "armed" }, action: WAIT, refusal: null };
		}
		case "off":
			return stay({ ...INITIAL_STATE, phase: "off" });
		case "resume":
			// A resumed run starts with a clean no-progress slate; the hard-cap
			// total nudge count deliberately survives so resume cannot refresh it.
			// NOTE (recorded): so a resume after a hard-cap PAUSE re-pauses on the
			// first nudge tick, and `off` + `arm` (fresh INITIAL_STATE) does refresh the
			// cap. Semantics left as designed; revisit when a live pass shows it matters.
			return stay({
				...state,
				phase: "armed",
				noProgressStreak: 0,
				backoffKind: null,
				backoffRung: 0,
				backoffStartMs: null,
				pausedReason: null,
				// An explicit operator resume starts work at the next tick: no leftover cooldown.
				nextAllowedAt: now,
			});
		case "abort":
			return toPaused(state, PAUSE_REASON.abort);
		case "tick":
			return handleTick(state, event.obs, now);
		case "providerError":
			return onProviderError(state, event.kind, now);
		case "probeOk":
			// One successful turn ends the outage and resets the ladder. It is NOT
			// progress: the no-progress streak survives, so a stuck run still reaches
			// the breaker/hard cap through a provider blip.
			return stay({ ...state, phase: "armed", backoffKind: null, backoffRung: 0, backoffStartMs: null });
		case "llmStop":
			// watchdog_stop is an explicit pause: the model named environment-level breakage,
			// and its reason travels into pausedReason/audit/notify verbatim.
			return toPaused(state, stopReason(event.reason));
		case "llmDone":
			// Promise path: verified against the live observation, never taken on faith.
			// Refused -> no-op (the tool reports the reason). Accepted -> the only path to
			// DONE, so timers stop and the final report is audited.
			if (doneRefusal(event.obs) !== null) return stay(state);
			return { state: { ...state, phase: "done", pausedReason: null }, action: { type: "done" }, refusal: null };
		case "progress":
			// Ticket-tree changes, child steers and handoffs are progress,
			// not stalls. One event: callers report all three as `progress`.
			if (state.phase === "backoff") return stay({ ...state, noProgressStreak: 0 });
			return stay({ ...state, noProgressStreak: 0, nextAllowedAt: now });
	}
}

// --- Live effect layer (default factory) ----------------------------------
// Effect layer only: every decision comes from the pure core above. Timers are
// created on arm/restore/resume (never here in the factory body); a child
// session leaves the factory without registering anything.

const AUDIT_ENTRY_TYPE = "drain-watchdog-audit";
const NUDGE_MESSAGE_TYPE = "drain-watchdog-nudge";
const PROBE_MESSAGE_TYPE = "drain-watchdog-probe";

const PREP_INSTRUCTION = (target: string, pickable: number): string =>
	`drain-watchdog PREP for ${target}: the declared ticket tree has ${pickable} pickable ticket(s). End your turn now; the operator is asked to confirm arming.\n${SYNC_REMINDER}`;

const DISCOVER_INSTRUCTION = (ref: string | null): string =>
	[
		"drain-watchdog PREP: the operator did not pick the run target yet" + (ref !== null && ref.trim() !== "" ? ` (they wrote: ${JSON.stringify(ref.trim())})` : "") + ".",
		"Find the candidate run targets yourself: the map, spec, epic, or ticket(s) this work is about, in whatever tracker this project uses. Use this conversation first, then the tracker. Never ask the operator to look anything up.",
		"Then ask the operator to choose with ask_user_question: 2-4 candidates, each labelled with its id and title, the most likely one first marked (Recommended). If exactly one candidate is clearly right, still confirm it.",
		"Call the watchdog_target tool with the chosen id (`issue`, any opaque string such as KRIPT-222 or #38) and `tickets`: the target's ticket tree, each { id, blockedBy?, state?, reason? } read from the tracker. Also pass the optional `checkCommand` (the command that verifies a ticket: build/test/lint): use what the operator named or what the project itself declares (AGENTS.md, README, Makefile, package scripts, CI config); never invent one. If you cannot find it, ask in that same ask_user_question call (a second question, not a separate call) with 2-4 recommended commands, the most likely first marked (Recommended), then pass the answer verbatim. It continues PREP for you. If no candidate exists, tell the operator and stop; do not guess.",
		SYNC_REMINDER,
	].join("\n");

export default function watchdogExtension(pi: ExtensionAPI) {
	// Child sessions never run the watchdog: no listeners, no command, no timers,
	// no state — the factory returns before registering anything (self-checked).
	if (isChildSession(process.env)) return;

	// Every tool execute() runs in the same (main-session) process that armed the
	// watchdog, so these locals ARE the live state; the gate reads them per call.

	type Timer = ReturnType<typeof setTimeout>;

	let latestCtx: ExtensionContext | null = null;
	let state: DrainState = { ...INITIAL_STATE };
	let timer: Timer | null = null;
	let probeTimer: Timer | null = null;
	let tickInFlight = false;
	let widgetTimer: Timer | null = null;
	let uiPromptDepth = 0;
	let childCount = 0;
	type ChildMeta = { agent: string | undefined; name: string | undefined };
	const reservedSpawns = new Map<string, ChildMeta & { startedAt: number }>();
	const childMeta = new Map<string, ChildMeta>();
	const liveChildren = new Map<string, ChildMeta & { startedAt: number }>();
	const hostMaxParallel = readMaxLiveChildren(process.env);
	// Live cap for this run: host default until the operator overrides it (/watchdog parallel <n>).
	let maxParallel = hostMaxParallel;
	// Last assistant error of the current run; pi emits agent_end per retry attempt, so
	// only agent_settled decides (the last attempt wins).
	let lastRunError: string | null = null;
	let idleSinceMs = Date.now();
	let progressSinceMs = idleSinceMs;
	let runTarget: string | null = null;
	// Active run time: only the ARMED phase counts (paused, backoff, downtime do not). null = no run.
	let runActiveMs: number | null = null;
	let activeSinceMs: number | null = null; // start of the current ARMED segment
	const runningMsNow = (): number | undefined => (runActiveMs === null ? undefined : runActiveMs + (activeSinceMs === null ? 0 : Date.now() - activeSinceMs));
	/** Phase edge bookkeeping for the active clock; call after every phase change. */
	const syncActiveClock = (from: DrainPhase, to: DrainPhase) => {
		if (runActiveMs === null || from === to) return;
		if (from === "armed" && activeSinceMs !== null) {
			runActiveMs += Date.now() - activeSinceMs;
			activeSinceMs = null;
		}
		if (to === "armed") activeSinceMs = Date.now();
	};
	// Optional operator-declared checkCommand: PREP proof -> run; rides the state entry.
	let runCheck: string | null = null;
	let prepCheck: string | null = null;
	// PREP bookkeeping is deliberately not persisted: PREP is interactive, and an
	// unconfirmed readiness dies with the session or the next command.
	let prepTarget: string | null = null;
	// Ticket tree declared during PREP; it joins the run state on arm.
	let prepTickets: Ticket[] = [];
	// True from a discovery request (/watchdog without a single target ref) until the model
	// hands the operator's pick back through watchdog_target (or PREP is reset).
	let discovering = false;
	let readyDeclared = false;

	// M1: set true in session_shutdown, reset false in session_start. Checked after every
	// await that precedes a state mutation or timer creation (tick, agent_settled's
	// ui.confirm, runPrep's awaits, the probe timer) so no in-flight
	// async work can arm/nudge/persist/start a timer after teardown.
	let closed = false;
	const clearTickTimer = () => {
		if (timer !== null) {
			clearInterval(timer);
			timer = null;
		}
		if (widgetTimer !== null) {
			clearInterval(widgetTimer);
			widgetTimer = null;
		}
	};
	const clearProbeTimer = () => {
		if (probeTimer !== null) {
			clearTimeout(probeTimer);
			probeTimer = null;
		}
	};
	const clearTimers = () => {
		clearTickTimer();
		clearProbeTimer();
	};

	const notify = (message: string, level: "info" | "warning" | "error" = "info") => {
		if (latestCtx?.hasUI) latestCtx.ui.notify(message, level);
	};

	const deliver = (customType: string, content: string) => {
		pi.sendMessage({ customType, content, display: true }, { triggerTurn: true, deliverAs: "steer" });
	};

	const audit = (event: string, detail: Record<string, unknown> = {}) => {
		pi.appendEntry(AUDIT_ENTRY_TYPE, { ts: new Date().toISOString(), event, phase: state.phase, ...detail });
	};

	/** Live view of the ticket tree: derived from state. */
	const queueView = () => ({ ok: state.tickets.length > 0, pickable: pickableIds(state.tickets).length });

	const persist = () => {
		// runTarget rides along so a restored run keeps its target label.
		// restoreDrainState ignores the extra key; restoreRunTarget reads it back.
		pi.appendEntry(STATE_ENTRY_TYPE, { ...state, runTarget, runCheck, runActiveMs: runningMsNow() ?? null, runMaxParallel: maxParallel === hostMaxParallel ? null : maxParallel });
		if (latestCtx) {
			try {
				writeStateFile(latestCtx.cwd, { ...state, runTarget, runCheck, runActiveMs: runningMsNow() ?? null, runMaxParallel: maxParallel === hostMaxParallel ? null : maxParallel });
			} catch (error) {
				notify(`drain-watchdog: cannot write ${stateFilePath(latestCtx.cwd)} (${error instanceof Error ? error.message : String(error)}); the run will not survive a restart`, "warning");
			}
		}
		refreshWidget();
	};

	const startLoop = () => {
		if (closed) return; // M1: never start a timer after session_shutdown.
		clearTickTimer();
		timer = setInterval(() => {
			void tick();
		}, TICK_MS);
		// Countdown to the next nudge moves per second; the tick only runs per minute.
		widgetTimer = setInterval(refreshWidget, WIDGET_REFRESH_MS);
	};

	/**
	 * Arms the ONE probe timer (replaces any pending one). On fire, while still in
	 * BACKOFF, it steers a minimal probe message and re-arms a fallback probe at the
	 * CURRENT rung (so a failed delivery cannot wedge BACKOFF); a settled error
	 * replaces it with the escalated one, a successful settle clears it.
	 */
	const scheduleProbe = (delayMs: number) => {
		if (closed) return; // M1: never arm a timer after session_shutdown.
		clearProbeTimer();
		probeTimer = setTimeout(() => {
			probeTimer = null;
			if (closed || state.phase !== "backoff") return; // M1: shutdown may land mid-delay.
			audit("probe-delivered", {});
			deliver(PROBE_MESSAGE_TYPE, PROBE_TEXT);
			scheduleProbe(nextLadderDelayMs(state.backoffKind ?? "transient", state.backoffRung));
		}, delayMs);
	};

	const WIDGET_KEY = "drain-watchdog";
	const WIDGET_REFRESH_MS = 1000;

	// Flicker fix: Pi's ui.setWidget does delete+set on its widget Map, so every call moves the
	// widget to the END of the order and rebuilds the container. Two widgets doing that every
	// second (this one and the hc plugin's) leapfrog each other. So install ONE live
	// component per visible stretch and only ask the TUI to repaint it afterwards.
	// ponytail: fixed to one component; add a second only when another watchdog widget exists.
	let widgetLines: string[] | null = null;
	let widgetTui: { requestRender: () => void } | null = null;
	let widgetInstalled = false;

	/** Redraws the persistent widget from live state; cheap, idempotent, never throws into callers. */
	const refreshWidget = () => {
		try {
			const ctx = latestCtx;
			if (closed || ctx === null || !ctx.hasUI) return;
			const prep: WidgetView["prep"] = prepTarget !== null ? "proof" : discovering ? "discover" : null;
			const lines = watchdogWidgetLines({
				phase: state.phase,
				prep,
				target: runTarget ?? prepTarget,
				pickable: pickableIds(prepTarget !== null ? prepTickets : state.tickets).length,
				children: childCount,
				nudgeCount: state.nudgeCount,
				noProgressStreak: state.noProgressStreak,
				idleMs: Date.now() - idleSinceMs,
				runningMs: runningMsNow(),
				// With children and no free slot the tick never nudges (observe only): no countdown.
				nudgeInMs:
					childCount > 0 && !hasFreeSlot({ pickable: pickableIds(state.tickets).length, childCount, maxParallel })
						? undefined
						: Math.max(0, IDLE_GRACE_MS - (Date.now() - idleSinceMs), state.nextAllowedAt - Date.now()),
				pausedReason: state.pausedReason,
				backoffKind: state.backoffKind,
				backoffRung: state.backoffRung,
			});
			widgetLines = lines;
			if (lines === null) {
				if (widgetInstalled) {
					widgetInstalled = false;
					ctx.ui.setWidget(WIDGET_KEY, undefined);
				}
				return;
			}
			if (!widgetInstalled) {
				widgetInstalled = true;
				ctx.ui.setWidget(WIDGET_KEY, (tui: { requestRender: () => void }) => {
					widgetTui = tui;
					return {
						// One space of left padding, like the string[] path of setWidget; clipped to
						// the terminal width so a long target/reason never overflows a row.
						render: (width: number) => (widgetLines ?? []).map((line) => truncateToWidth(` ${line}`, width)),
						invalidate() {},
						dispose() {
							// Pi disposes on reload/session switch too: reinstall on the next refresh.
							if (widgetTui === tui) widgetTui = null;
							widgetInstalled = false;
						},
					};
				});
				return;
			}
			widgetTui?.requestRender();
		} catch {
			// A UI failure must never break a tick, a tool call, or a state transition.
		}
	};

	const armRun = (target: string, tickets: Ticket[], check: string | null) => {
		const pickable = pickableIds(tickets).length;
		const t = transition(state, { type: "arm", queueOk: tickets.length > 0, pickable }, Date.now());
		if (t.refusal !== null) {
			audit("arm-refused", { reason: t.refusal });
			notify(`drain-watchdog: refusing to arm — ${t.refusal}`, "error");
			return false;
		}
		state = { ...t.state, tickets };
		runTarget = target;
		runCheck = check;
		runActiveMs = 0;
		activeSinceMs = Date.now();
		maxParallel = hostMaxParallel;
		idleSinceMs = progressSinceMs = Date.now();
		childCount = 0;
		reservedSpawns.clear();
		liveChildren.clear();
		persist();
		audit("armed", { target, pickable, tickets: tickets.length });
		startLoop();
		notify(`drain-watchdog ARMED on ${target}: tick every ${Math.round(TICK_MS / 1000)}s.`, "info");
		return true;
	};

	const apply = (t: DrainTransition, source: string) => {
		const previous = state;
		state = t.state;
		syncActiveClock(previous.phase, state.phase);
		if (state !== previous) persist();
		if (state.phase !== "backoff") clearProbeTimer(); // probeOk/leaving BACKOFF leaves no stale probe.
		// L1: resume/off/restored-paused change phase but
		// previously wrote no audit entry at all (only the persisted state entry); the
		// ticket requires an audit trail for every state change, not just the subset of
		// actions below that already happen to audit something.
		if (state.phase !== previous.phase) audit("transition", { from: previous.phase, to: state.phase, source });
		switch (t.action.type) {
			case "wait":
				break;
			case "nudge":
				audit("nudge", { source, streak: state.noProgressStreak, nudgeCount: state.nudgeCount, pickable: pickableIds(state.tickets).length });
				deliver(NUDGE_MESSAGE_TYPE, buildNudgeText({ target: runTarget, pickable: pickableIds(state.tickets).length, checkCommand: runCheck, maxParallel }));
				break;
			case "childCheck":
				audit("child-check", { children: childCount, idleMs: Date.now() - idleSinceMs });
				deliver(NUDGE_MESSAGE_TYPE, buildChildCheckText({ target: runTarget, children: childCount }));
				break;
			case "stallNotify":
				audit("stall-notify", { children: childCount, stallLimitMs: STALL_LIMIT_MS });
				notify(`drain-watchdog: children are running but no progress for ${Math.round(STALL_LIMIT_MS / 60_000)}m — inspect the herdr panes; no nudge sent.`, "warning");
				break;
			case "pause":
				clearTimers();
				audit("paused", { reason: t.action.reason, target: runTarget });
				notify(`drain-watchdog PAUSED: ${t.action.reason}${runTarget === null ? "" : ` (run target ${runTarget}, ${pickableIds(state.tickets).length} pickable)`}; /watchdog resume when ready.`, "warning");
				break;
			case "done":
				clearTimers();
				audit("done", { target: runTarget, report: doneReport(state.tickets) });
				notify(`drain-watchdog ${doneReport(state.tickets)}${runningMsNow() === undefined ? "" : ` (ran ${formatDuration(runningMsNow()!)})`}`, "info");
				runTarget = null;
				runCheck = null; // active time stays so the DONE widget shows the final duration until /watchdog off.
				break;
			case "probe":
				audit("probe-scheduled", { kind: state.backoffKind, rung: state.backoffRung, delayMs: t.action.delayMs });
				notify(`drain-watchdog BACKOFF (${state.backoffKind}): provider error; probe in ${Math.round(t.action.delayMs / 60_000)}m.`, "warning");
				scheduleProbe(t.action.delayMs);
				break;
		}
	};

	const tick = async () => {
		if (closed || tickInFlight) return; // M1: shutdown may land between setInterval ticks.
		const ctx = latestCtx;
		if (ctx === null) return;
		const now = Date.now();
		refreshWidget(); // idle clock moves between persists; ponytail: redrawn once per tick, not per second.
		// Any activity resets the idle clock and skips the tick (flow.html section 2).
		if (!ctx.isIdle() || ctx.hasPendingMessages() || uiPromptDepth > 0) {
			idleSinceMs = now;
			return;
		}
		if (state.phase !== "armed") {
			if (state.phase === "backoff") return; // only the probe ladder drives BACKOFF
			clearTimers();
			return;
		}
		if (now - idleSinceMs < IDLE_GRACE_MS) return;
		if (now < state.nextAllowedAt && childCount === 0) return;
		tickInFlight = true;
		try {
			const q = queueView();
			const observedAt = Date.now();
			const obs: TickObservation = {
				running: false,
				pendingMessages: false,
				childCount,
				allIdleForMs: observedAt - idleSinceMs,
				queueOk: q.ok,
				pickable: q.pickable,
				progressAgeMs: observedAt - progressSinceMs,
				maxParallel,
			};
			apply(transition(state, { type: "tick", obs }, observedAt), "tick");
		} catch (e) {
			// H2: `startLoop` fires `void tick()` with no caller-side catch, so any throw
			// here (apply/appendEntry/sendMessage can throw) becomes an unhandled
			// rejection unless it is caught and paused right here. Fail-closed: pause,
			// never silently continue, never DONE.
			try {
				apply(toPaused(state, `tick failed: ${String(e)}`), "tick-error");
			} catch {
				// State mutation itself is failing (e.g. appendEntry down); nothing more
				// can be done safely from inside the tick's own error path.
			}
		} finally {
			tickInFlight = false;
		}
	};

	const notifyStatus = () => {
		const bits = [`phase ${state.phase}`];
		if (state.pausedReason !== null) bits.push(`reason: ${state.pausedReason}`);
		if (runTarget !== null) bits.push(`run target ${runTarget}`);
		if (state.phase !== "off") bits.push(`parallel ${maxParallel}${maxParallel === hostMaxParallel ? "" : ` (override; host default ${hostMaxParallel})`}`);
		if (runningMsNow() !== undefined) bits.push(`running ${formatDuration(runningMsNow()!)}`);
		if (state.phase === "backoff") bits.push(`backoff ${state.backoffKind ?? "transient"} rung ${state.backoffRung + 1}`);
		if (isActivePhase(state.phase)) {
			bits.push(`nudges ${state.nudgeCount}`, `no-progress ${state.noProgressStreak}`, `pickable ${pickableIds(state.tickets).length}`, `children ${childCount}`);
		}
		notify(`drain-watchdog: ${bits.join(" ")}`);
	};

	/** Ticket-tree proof for a chosen target (watchdog_target hand-back); the model proves readiness next. */
	const prepProof = (target: string, tickets: Ticket[], check: string | null): string | null => {
		const pickable = pickableIds(tickets).length;
		const refusal = armRefusal(pickable, tickets.length > 0);
		if (refusal !== null) {
			audit("prep-refused", { reason: refusal, target, tickets: tickets.length });
			notify(`drain-watchdog: ${refusal} — not armed`, "error");
			return `${refusal} — not armed`;
		}
		prepTarget = target;
		prepTickets = tickets;
		prepCheck = check;
		readyDeclared = true; // the confirm runs at agent_settled, after this turn really ends.
		refreshWidget();
		audit("prep-proof", { target, pickable, tickets: tickets.length });
		notify(`drain-watchdog PREP: target ${target}, ${pickable} pickable of ${tickets.length}. Waiting for the turn to end, then your confirmation.`, "info");
		return null;
	};

	const runPrep = (ref: string | null, ctx: ExtensionCommandContext) => {
		if (!ctx.hasUI) {
			notify("drain-watchdog: PREP needs an interactive UI", "error");
			return;
		}
		if (isActivePhase(state.phase)) {
			notify("drain-watchdog: run already active — /watchdog off first", "warning");
			return;
		}
		if (state.phase === "paused") {
			notify("drain-watchdog: run paused — /watchdog resume, or /watchdog off to reset", "warning");
			return;
		}
		// A fresh run starts from OFF (DONE is terminal in the core; a new /watchdog
		// invocation after DONE builds a new run).
		state = { ...INITIAL_STATE };
		clearTimers();
		childCount = 0;
		reservedSpawns.clear();
		liveChildren.clear();
		readyDeclared = false;
		prepTarget = null;
		prepTickets = [];
		prepCheck = null;
		discovering = false;
		runTarget = null;
		runCheck = null;
		runActiveMs = null;
		activeSinceMs = null;
		maxParallel = hostMaxParallel;

		// The extension never reads a tracker: the model finds the target and its
		// ticket tree and hands both back through watchdog_target.
		discovering = true;
		audit("prep-discover", { ref });
		notify("drain-watchdog PREP: asking the model to find the target and its ticket tree for you to confirm.", "info");
		pi.sendUserMessage(DISCOVER_INSTRUCTION(ref));
		refreshWidget();
	};

	const runWatchdogCommand = async (rawArgs: string, ctx: ExtensionCommandContext) => {
		const cmd = parseWatchdogSubcommand(rawArgs);
		switch (cmd.sub) {
			case "status":
				notifyStatus();
				return;
			case "parallel": {
				if (state.phase === "off" || state.phase === "done") {
					notify(`drain-watchdog: no active run (phase ${state.phase}); parallel applies to a running watchdog`, "warning");
					return;
				}
				if (cmd.ref === null) {
					notify(`drain-watchdog: parallel ${maxParallel} (host default ${hostMaxParallel}, live children ${childCount})`);
					return;
				}
				const n = parseParallelOverride(cmd.ref);
				if (n === null) {
					notify(`drain-watchdog: parallel needs a whole number 1-${MAX_PARALLEL_OVERRIDE}, got ${JSON.stringify(cmd.ref)}`, "error");
					return;
				}
				const before = maxParallel;
				maxParallel = n;
				persist();
				audit("parallel-set", { from: before, to: n, children: childCount });
				// Lowering never stops running children: spawnGate only blocks NEW spawns until live drops below the cap.
				notify(
					n < childCount
						? `drain-watchdog: parallel ${before} -> ${n}. ${childCount} children keep running; no new spawn until fewer than ${n} are live.`
						: `drain-watchdog: parallel ${before} -> ${n}${n > before ? "; the next nudge tells the model about the extra slots" : ""}.`,
				);
				return;
			}
			case "tree":
				// Pure local render: no LLM turn, no tracker call.
				notify(`drain-watchdog tickets${runTarget === null ? "" : ` (${runTarget})`}\n${renderTicketTree(prepTarget !== null ? prepTickets : state.tickets, true)}`);
				return;
			case "pause": {
				if (state.phase !== "armed" && state.phase !== "backoff") {
					notify(`drain-watchdog: nothing to pause (phase ${state.phase})`, "warning");
					return;
				}
				apply(transition(state, { type: "llmStop", reason: "paused by operator (/watchdog pause)" }, Date.now()), "pause");
				refreshWidget();
				return;
			}
			case "off": {
				if (state.phase === "done" || state.phase === "off") {
					state = { ...INITIAL_STATE }; // DONE is terminal; off+rearm is a fresh run
				} else {
					apply(transition(state, { type: "off" }, Date.now()), "off");
				}
				runTarget = null;
				runCheck = null;
				runActiveMs = null;
				activeSinceMs = null;
				maxParallel = hostMaxParallel;
				discovering = false;
				prepTarget = null;
				prepTickets = [];
				prepCheck = null;
				clearTimers();
				childCount = 0;
				reservedSpawns.clear();
				liveChildren.clear();
				notify("drain-watchdog: off");
				refreshWidget();
				return;
			}
			case "resume": {
				if (state.phase !== "paused") {
					notify(`drain-watchdog: nothing to resume (phase ${state.phase})`, "warning");
					return;
				}
				// M5(c): read the phase off the transition result, not the (by-then
				// mutated-via-`apply`) outer `state` — tsc cannot see across the `apply`
				// call that `state = t.state`, so comparing the outer variable here
				// against "armed" right after the "paused" guard above reads as an
				// always-false, no-overlap comparison (TS2367) even though it is true
				// at runtime.
				const result = transition(state, { type: "resume" }, Date.now());
				apply(result, "resume");
				if (result.state.phase === "armed") {
					progressSinceMs = Date.now();
					idleSinceMs = progressSinceMs - IDLE_GRACE_MS; // grace already served: first nudge at the next tick
					startLoop();
					notify("drain-watchdog resumed");
				}
				return;
			}
			case "prep":
				runPrep(cmd.ref, ctx);
				return;
		}
	};

	// --- Model tools (main sessions only; flow.html sections 4-5) ----------------

	const textResult = (text: string, isError = false, details?: Record<string, unknown>): AgentToolResult =>
		({ content: [{ type: "text", text }], isError, ...(details === undefined ? {} : { details }) }) as AgentToolResult;

	/** Shared gate for the live-run ticket tools. Returns an error result or null. */
	const ticketToolGuard = (kind: WatchdogToolKind): AgentToolResult | null => {
		const gate = watchdogToolGate(kind, isChildSession(process.env), state.phase);
		if (!gate.ok) return textResult(gate.error, true);
		if (closed) return textResult(`watchdog_${kind} ignored: session is shutting down`, true);
		return null;
	};

	/** Store a changed ticket tree: progress for the breaker, persist, audit. */
	const commitTickets = (tickets: Ticket[], event: string, detail: Record<string, unknown>) => {
		const next = { ...state, tickets };
		state = next;
		progressSinceMs = Date.now();
		apply(transition(state, { type: "progress" }, Date.now()), event);
		if (state === next) persist(); // progress is a no-op in PAUSED; the tree change must still be saved
		audit(event, { ...detail, pickable: pickableIds(tickets).length });
	};

	const pickableText = (tickets: readonly Ticket[]): string => {
		const ids = pickableIds(tickets);
		return `Pickable now: ${ids.length === 0 ? "none" : ids.join(", ")}.`;
	};

	/** watchdog_stop effect: pause with the model's reason; the core owns resume. */
	const runStop = (reason: string) => {
		const trimmed = reason.trim();
		const stop = transition(state, { type: "llmStop", reason: trimmed }, Date.now());
		if (stop.state.phase === state.phase && stop.action.type === "wait") {
			// Gate already covered off/done; this is the residual no-op guard (e.g. a
			// concurrent pause landed between the gate and here).
			return { text: `watchdog_stop ignored: no active watchdog run (phase ${state.phase})` };
		}
		apply(stop, "watchdog_stop");
		return { text: `Watchdog paused: ${stop.state.pausedReason ?? PAUSE_REASON.llmStop}. /watchdog resume when ready.` };
	};

	const ticketSchema = Type.Object({
		id: Type.String({ description: "Opaque ticket id from the source tracker (e.g. KRIPT-222, #38)" }),
		state: Type.Optional(StringEnum(["open", "done", "limbo"] as const, { description: "Default open" })),
		blockedBy: Type.Optional(Type.Array(Type.String(), { description: "Ids of tickets that must be done first" })),
		reason: Type.Optional(Type.String({ description: "Why the ticket is in limbo" })),
	});

	pi.registerTool({
		name: "watchdog_complete",
		label: "Watchdog Complete",
		description: `Mark a ticket done in the watchdog ticket tree (counts as watchdog progress). Main session only. ${SYNC_REMINDER}`,
		promptSnippet: "Mark a drained ticket done in the watchdog ticket tree (progress); also move it in the source tracker",
		promptGuidelines: [SYNC_REMINDER],
		parameters: Type.Object({ id: Type.String({ description: "Ticket id to mark done" }) }),
		async execute(_id, params) {
			const refused = ticketToolGuard("complete");
			if (refused !== null) return refused;
			const edit = completeTicket(state.tickets, params.id);
			if (!edit.ok) return textResult(`watchdog_complete: ${edit.error}`, true);
			commitTickets(edit.tickets, "complete", { id: params.id });
			return textResult(`Ticket ${params.id} marked done. ${pickableText(edit.tickets)} Now move ${params.id} to its done status in the source tracker. ${SYNC_REMINDER}`, false, { id: params.id });
		},
	});

	pi.registerTool({
		name: "watchdog_handoff",
		label: "Watchdog Handoff",
		description: `Put a ticket in limbo (needs human review) with a reason; its dependents stay blocked and the watchdog keeps going with the next pickable ticket. Counts as watchdog progress. Main session only. ${SYNC_REMINDER}`,
		promptSnippet: "Move a ticket to limbo (human review) with a reason; the run continues with the next pickable ticket",
		promptGuidelines: [
			"Hand low-tolerance work (auth/authz, secrets/credentials, DB migrations, public API contracts, money/billing, data deletion, irreversible operations) and ambiguous or blocked tickets through watchdog_handoff BEFORE claiming the ticket.",
			SYNC_REMINDER,
		],
		parameters: Type.Object({
			id: Type.String({ description: "Ticket id to hand off" }),
			reason: Type.String({ description: "Why a human must review it" }),
		}),
		async execute(_id, params) {
			const refused = ticketToolGuard("handoff");
			if (refused !== null) return refused;
			const edit = handoffTicket(state.tickets, params.id, params.reason);
			if (!edit.ok) return textResult(`watchdog_handoff: ${edit.error}`, true);
			commitTickets(edit.tickets, "handoff", { id: params.id, reason: params.reason.trim() });
			return textResult(`Ticket ${params.id} is in limbo (human review). ${pickableText(edit.tickets)} Now move ${params.id} to its human-review status in the source tracker and keep going. ${SYNC_REMINDER}`, false, { id: params.id });
		},
	});

	pi.registerTool({
		name: "watchdog_sync",
		label: "Watchdog Sync",
		description: `Upsert tickets in the watchdog ticket tree by id (unsent fields stay; a new id is open, also for SPLIT children; any state transition is allowed; nothing is deleted — a ticket cancelled in the source goes to limbo with a reason). Counts as watchdog progress. Main session only. ${SYNC_REMINDER}`,
		promptSnippet: "Sync the watchdog ticket tree with the source tracker (new, re-blocked, reopened or cancelled tickets)",
		promptGuidelines: [SYNC_REMINDER],
		parameters: Type.Object({ tickets: Type.Array(ticketSchema, { description: "Tickets to upsert" }) }),
		async execute(_id, params) {
			const refused = ticketToolGuard("sync");
			if (refused !== null) return refused;
			const parsed = parseTicketInputs(params.tickets);
			if (!parsed.ok) return textResult(`watchdog_sync: ${parsed.error}`, true);
			const result = upsertTickets(state.tickets, parsed.tickets);
			if (result.changed === 0) return textResult(`watchdog_sync: 0 changed. ${pickableText(state.tickets)} ${SYNC_REMINDER}`, false, { changed: 0 });
			commitTickets(result.tickets, "sync", { summary: result.summary });
			const stopNote = result.closed.length > 0 ? ` Ticket(s) ${result.closed.join(", ")} are now done/limbo: stop any live child still working on them.` : "";
			return textResult(`watchdog_sync: ${result.summary}. ${pickableText(result.tickets)}${stopNote} ${SYNC_REMINDER}`, false, { changed: result.changed });
		},
	});

	/**
	 * watchdog_done effect: the model's promise that nothing is left. The ticket
	 * tree and child count are re-read here and the core
	 * decides; a refused promise changes nothing and the reason goes back to the
	 * model. Accepted -> DONE at once, no idle wait.
	 */
	const runDone = (): { text: string; ok: boolean } => {
		const q = queueView();
		const obs: DoneObservation = { queueOk: q.ok, pickable: q.pickable, childCount };
		const refusal = doneRefusal(obs);
		if (refusal !== null) {
			audit("done-refused", { reason: refusal, ...obs });
			refreshWidget();
			return { text: `watchdog_done refused: ${refusal}.`, ok: false };
		}
		const report = doneReport(state.tickets);
		apply(transition(state, { type: "llmDone", obs }, Date.now()), "watchdog_done");
		return { text: `Run complete. The watchdog is DONE; include this report in your final report:\n${report}`, ok: true };
	};

	pi.registerTool({
		name: "watchdog_done",
		label: "Watchdog Done",
		description:
			"Declare the unattended drain run finished. The watchdog verifies its own ticket tree (no pickable ticket), and running children; only when nothing is left does it complete the run (DONE) immediately, without waiting for idle time, and returns the done/limbo/blocked-by-limbo report. Otherwise it refuses and says what remains. Main session only.",
		promptSnippet: "Declare the drain run finished once no ticket is pickable; the watchdog verifies and completes it",
		promptGuidelines: [
			"Call watchdog_done when no pickable ticket is left, no child is running, and you have run any closing steps (merge, PR, cleanup); the watchdog verifies and refuses a premature call. Limbo and blocked-by-limbo tickets do not block DONE; copy the returned report into your final report.",
			SYNC_REMINDER,
		],
		parameters: Type.Object({}),
		async execute() {
			// Repeat call after DONE: not an error, hand back the report.
			if (state.phase === "done" && !isChildSession(process.env)) {
				return textResult(`Run already complete. The watchdog is DONE; include this report in your final report:\n${doneReport(state.tickets)}`, false, { phase: state.phase });
			}
			const gate = watchdogToolGate("done", isChildSession(process.env), state.phase);
			if (!gate.ok) return textResult(gate.error, true);
			if (closed) return textResult("watchdog_done ignored: session is shutting down", true);
			if (state.phase !== "armed") {
				return textResult(`watchdog_done ignored: phase ${state.phase} cannot complete (only armed)`, true);
			}
			try {
				const { text, ok } = runDone();
				return textResult(text, !ok, { phase: state.phase });
			} catch (e) {
				return textResult(`watchdog_done failed: ${String(e)}`, true);
			}
		},
	});

	pi.registerTool({
		name: "watchdog_stop",
		label: "Watchdog Stop",
		description:
			"Pause the unattended drain run for environment-level breakage (tracker auth gone, dirty repo, disk full) — not for single-ticket problems. Records the reason in the audit trail; /watchdog resume continues afterwards. Main session only.",
		promptSnippet: "Pause the drain watchdog run for environment-level breakage, reason audited",
		promptGuidelines: [
			"Use watchdog_stop only for environment-level breakage (tracker auth gone, repo broken, disk full); hand single-ticket problems through watchdog_handoff instead.",
			SYNC_REMINDER,
		],
		parameters: Type.Object({
			reason: Type.String({ description: "What broke in the environment, for the audit trail and the operator" }),
		}),
		async execute(_id, params, _signal, _update, _toolCtx) {
			const gate = watchdogToolGate("stop", isChildSession(process.env), state.phase);
			if (!gate.ok) return textResult(gate.error, true);
			if (closed) return textResult("watchdog_stop ignored: session is shutting down", true);
			const { text } = runStop(params.reason);
			if (closed) return textResult("watchdog_stop raced session shutdown; re-run it after restart (state is persisted).", true);
			return textResult(text, false, { pausedReason: state.pausedReason });
		},
	});

	pi.registerTool({
		name: "watchdog_target",
		label: "Watchdog Target",
		description: `Hand the operator-chosen run target and its ticket tree back to a pending /watchdog PREP. Only valid after /watchdog asked you to find the target and the operator chose one. \`issue\` is an opaque id (e.g. KRIPT-222, #38). \`tickets\` is the target's tree read from the tracker: every ticket with its blockers. Main session only. ${SYNC_REMINDER}`,
		promptSnippet: "Hand the operator-chosen run target and its ticket tree back to a pending /watchdog PREP",
		promptGuidelines: [
			"Use watchdog_target only when /watchdog asked you to find the run target and the operator chose one; never choose a target on your own.",
			SYNC_REMINDER,
		],
		parameters: Type.Object({
			issue: Type.String({ description: "Opaque id of the run target the operator chose (map, spec, epic or ticket)" }),
			tickets: Type.Array(ticketSchema, { description: "The ticket tree to drain: id, blockedBy, optional state" }),
			checkCommand: Type.Optional(Type.String({ description: "Optional: the exact command that verifies a ticket (build/test/lint). Fill it from the operator or the project's own declared config; if unknown, ask the operator (with a recommended option) before calling; never invent it." })),
		}),
		async execute(_id, params) {
			const gate = targetToolGate(isChildSession(process.env), discovering);
			if (!gate.ok) return textResult(gate.error, true);
			if (closed) return textResult("watchdog_target ignored: session is shutting down", true);
			const issue = typeof params.issue === "string" ? params.issue.trim() : "";
			if (issue === "") return textResult(`watchdog_target: ${JSON.stringify(params.issue)} is not a usable target id`, true);
			const parsed = parseTicketInputs(params.tickets);
			if (!parsed.ok) return textResult(`watchdog_target: ${parsed.error}`, true);
			const tickets = upsertTickets([], parsed.tickets).tickets;
			discovering = false; // one pick per request; a refused proof needs a fresh /watchdog.
			audit("prep-target", { target: issue, tickets: tickets.length });
			const check = typeof params.checkCommand === "string" && params.checkCommand.trim() !== "" ? params.checkCommand.trim() : null;
			const error = prepProof(issue, tickets, check);
			if (error !== null) return textResult(`watchdog_target: ${error}`, true);
			return textResult(`Target ${issue} accepted.\n${PREP_INSTRUCTION(issue, pickableIds(tickets).length)}`, false, { issue });
		},
	});

	// --- Event wiring ------------------------------------------------------------

	pi.registerCommand("watchdog", {
		description: "Unattended drain watchdog (PREP -> ARMED; also: resume | off | status | tree | parallel <n>)",
		getArgumentCompletions: watchdogCompletions,
		handler: async (args, ctx) => {
			latestCtx = ctx;
			await runWatchdogCommand(args, ctx);
		},
	});

	pi.on("session_start", (_event, ctx) => {
		latestCtx = ctx;
		closed = false; // M1: a fresh session may create timers again.
		clearTimers();
		childCount = 0;
		reservedSpawns.clear();
		liveChildren.clear();
		uiPromptDepth = 0;
		prepTarget = null;
		prepTickets = [];
		prepCheck = null;
		discovering = false;
		readyDeclared = false;
		idleSinceMs = progressSinceMs = Date.now();
		// Disk wins (survives restart and new sessions in this cwd); session entries are the fallback.
		const diskEntries = readStateFileEntries(ctx.cwd);
		const entries = diskEntries.length > 0 ? diskEntries : ctx.sessionManager.getEntries();
		const restored = restoreDrainState(entries);
		if (restored === null || restored.phase === "off" || restored.phase === "done") {
			state = { ...INITIAL_STATE };
			return;
		}
		// A restart is an operator action: skip the idle grace and any leftover nudge cooldown so a
		// restored ARMED run picks up work at the next tick instead of after grace + ladder.
		if (restored.phase === "armed") {
			state = { ...restored, nextAllowedAt: 0 };
			idleSinceMs = progressSinceMs - IDLE_GRACE_MS;
		} else state = restored;
		// #38 C: keep the run target across a restart (targeted state read).
		runTarget = restoreRunTarget(entries);
		runCheck = restoreRunCheck(entries);
		maxParallel = restoreRunMaxParallel(entries) ?? hostMaxParallel;
		runActiveMs = restoreRunActiveMs(entries); // downtime is not counted; the ARMED segment restarts in activate()
		const activate = () => {
			if (state.phase === "armed") {
				if (runActiveMs !== null) activeSinceMs = Date.now();
				audit("restored", { phase: state.phase });
				startLoop();
				refreshWidget();
				notify(`drain-watchdog: restored live run (${state.phase}) after restart`);
				// The restored model is idle until a message lands: evaluate one tick now instead of waiting TICK_MS.
				void tick();
			} else {
				audit("restored", { phase: "backoff", kind: state.backoffKind, rung: state.backoffRung });
				// The outage budget still measures from the restored backoffStartMs. The
				// tick loop stays alive for the widget; ticks never act in BACKOFF.
				scheduleProbe(nextLadderDelayMs(state.backoffKind ?? "transient", state.backoffRung));
				startLoop();
				refreshWidget();
				notify(`drain-watchdog: restored BACKOFF (${state.backoffKind ?? "transient"}) after restart; probing automatically`);
			}
		};
		if (state.phase === "armed" || state.phase === "backoff") {
			// Another pi in this cwd may have found the file by accident: ask first, but an
			// unattended restart must still recover, so no answer within the window = resume.
			if (!ctx.hasUI) {
				activate();
				return;
			}
			const restoredPhase = state.phase;
			// ponytail: only an explicit "Turn off" stops the restore; Resume, Esc and timeout all resume
			// (pi gives no way to tell Esc from timeout); make Esc pause when pi exposes the difference.
			void ctx.ui
				.select(`Resume unattended drain on ${runTarget ?? "the saved run"}? (auto-resumes in ${RESTORE_CONFIRM_MS / 1000}s)`, ["Resume", "Turn off"], { timeout: RESTORE_CONFIRM_MS })
				.then((choice) => {
					if (closed || state.phase !== restoredPhase) return; // reload/shutdown or /watchdog off while asking
					if (choice === "Turn off") apply(transition(state, { type: "off" }, Date.now()), "off");
					else activate();
				})
				.catch(() => {
					if (!closed && state.phase === restoredPhase) activate();
				});
			return;
		}
		// PAUSED stays paused (resume is the only exit from a paused run).
		audit("restored", { phase: "paused", reason: state.pausedReason }); // L1
		notify(`drain-watchdog: restored PAUSED — ${state.pausedReason ?? "unknown reason"}. /watchdog resume`, "warning");
	});

	pi.on("session_shutdown", () => {
		// M1: no pending await (tick, agent_settled's ui.confirm, runPrep) may arm/nudge/
		// persist/start a timer after this point.
		closed = true;
		// Timers never leak past teardown; persisted state decides the next start.
		clearTimers();
	});

	const bumpIdle = () => {
		idleSinceMs = Date.now();
	};

	pi.on("agent_start", () => {
		lastRunError = null;
		bumpIdle();
	});
	pi.on("turn_start", () => bumpIdle());
	pi.on("input", () => bumpIdle());
	pi.on("ui_prompt_start", () => {
		uiPromptDepth++;
		bumpIdle();
	});
	pi.on("ui_prompt_end", () => {
		uiPromptDepth = Math.max(0, uiPromptDepth - 1);
		bumpIdle();
	});

	// pi-hc-agents runs children as separate pi processes that report back with
	// hc_send; the known fallback (observation) is tool_call minus matched
	// hc-message reports. Counts restart at 0 on session_start.
	// Count on tool_result, not tool_call: a spawn that errors (e.g. unknown agent)
	// never yields a report, so counting at call time left a phantom child that
	// blocked every nudge. The child's terminal address from the spawn result keys
	// its later hc-message reports for completion and split detection.
	const toolResultChildAddress = (event: { content?: readonly unknown[]; details?: unknown }): string | undefined => {
		const details = event.details as { terminal?: { address?: unknown } } | undefined;
		if (typeof details?.terminal?.address === "string") return details.terminal.address;
		const content = event.content as readonly { type?: unknown; text?: unknown }[] | undefined;
		const textPart = content?.find((part) => part.type === "text" && typeof part.text === "string") as { text: string } | undefined;
		if (!textPart) return undefined;
		try {
			const parsed = JSON.parse(textPart.text) as { terminal?: { address?: unknown } };
			return typeof parsed.terminal?.address === "string" ? parsed.terminal.address : undefined;
		} catch {
			return undefined;
		}
	};
	pi.on("tool_result", (event) => {
		if (!isSubagentSpawnTool(event.toolName)) return;
		const reservation = reservedSpawns.get(event.toolCallId);
		reservedSpawns.delete(event.toolCallId);
		if (event.isError) return;
		childCount++;
		const address = toolResultChildAddress(event);
		if (address === undefined || reservation === undefined) return;
		const previous = childMeta.get(address);
		const meta: ChildMeta = {
			agent: reservation.agent ?? previous?.agent,
			name: previous?.name ?? reservation.name,
		};
		childMeta.set(address, meta);
		liveChildren.set(address, { ...meta, startedAt: reservation.startedAt });
	});

	// Semaphore: reserve a slot at tool_call (sibling calls of one message are preflighted
	// sequentially before any executes, so counting only at tool_result would let a batch through).
	pi.on("tool_call", (event) => {
		if (!isSubagentSpawnTool(event.toolName)) return;
		const g = spawnGate(isActivePhase(state.phase), childCount, reservedSpawns.size, maxParallel);
		if (g.block) {
			audit("spawn-blocked", { tool: event.toolName, children: childCount, reserved: reservedSpawns.size });
			return { block: true, reason: g.reason };
		}
		const input = event.input as { agent?: unknown; name?: unknown; target?: unknown } | undefined;
		reservedSpawns.set(event.toolCallId, {
			agent: typeof input?.agent === "string" ? input.agent : undefined,
			name: typeof input?.name === "string" ? input.name : typeof input?.target === "string" ? input.target : undefined,
			startedAt: Date.now(),
		});
	});
	// A call that ends without a tool_result (aborted) must not leak its slot.
	pi.on("tool_execution_end", (event) => {
		if (isSubagentSpawnTool(event.toolName)) reservedSpawns.delete(event.toolCallId);
	});

	pi.on("message_end", (event) => {
		const customType = (event.message as { customType?: unknown }).customType;
		if (!isSubagentCompletionNotice(customType)) return;
		const msg = event.message as { content?: unknown; details?: { hcMessages?: unknown } };
		const senders = Array.isArray(msg.details?.hcMessages)
			? msg.details.hcMessages.map((entry) => (entry && typeof entry === "object" ? (entry as { from?: unknown }).from : undefined))
			: [];
		for (const from of senders) {
			if (typeof from !== "string") continue;
			const child = liveChildren.get(from);
			if (child === undefined) continue;
			liveChildren.delete(from);
			childCount = Math.max(0, childCount - 1);
			progressSinceMs = Date.now();
			// A child report is progress; the run stays live (nextAllowedAt reset).
			apply(transition(state, { type: "progress" }, Date.now()), "child-completion");
			// Too slow and FAIL: steer the orchestrator to split the ticket. Not a nudge (own trigger per report).
			const elapsed = (Date.now() - child.startedAt) / 1000;
			if (state.phase === "armed" && shouldSplit(child.agent, elapsed, msg.content)) {
				const childName = child.name ?? from;
				audit("split-trigger", { child: childName, agent: child.agent, elapsedS: elapsed });
				deliver(NUDGE_MESSAGE_TYPE, buildSplitText({ target: runTarget, child: childName, agent: String(child.agent), elapsedS: elapsed }));
			}
		}
	});

	pi.on("agent_end", (event) => {
		// Record only: pi emits agent_end for every attempt it retries itself.
		if (closed) return;
		lastRunError = extractLastError(event.messages as readonly RunMessage[]);
	});

	pi.on("agent_settled", async (event, ctx) => {
		latestCtx = ctx;
		refreshWidget();
		const runError = lastRunError;
		lastRunError = null;
		if (event.aborted) {
			// Esc always wins: a live run PAUSEs and stays paused; PREP proof dies.
			readyDeclared = false;
			prepTarget = null;
			prepTickets = [];
			prepCheck = null;
			discovering = false;
			apply(transition(state, { type: "abort" }, Date.now()), "abort");
			refreshWidget();
			return;
		}
		if (!closed) {
			if (runError !== null) {
				apply(transition(state, { type: "providerError", kind: classifyProviderError(runError) }, Date.now()), "provider-error");
			} else if (state.phase === "backoff") {
				apply(transition(state, { type: "probeOk" }, Date.now()), "probe-ok");
			}
		}
		if (readyDeclared && prepTarget !== null) {
			const target = prepTarget;
			const tickets = prepTickets;
			const check = prepCheck;
			readyDeclared = false;
			if (!ctx.hasUI) {
				notify("drain-watchdog: no UI to confirm arming; run /watchdog again", "warning");
				prepTarget = null;
				return;
			}
			const go = await ctx.ui.confirm(
				"Arm unattended drain?",
				`Target ${target} (${pickableIds(tickets).length} pickable of ${tickets.length}${check === null ? "" : `; check: ${check}`}). Arm the watchdog for an unattended run?`,
			);
			prepTarget = null;
			refreshWidget();
			if (closed) return; // M1: session_shutdown fired while ui.confirm was pending.
			if (!go) {
				audit("arm-declined", { target });
				notify("drain-watchdog: operator declined; nothing armed");
				return;
			}
			if (!armRun(target, tickets, check)) return;
			// Kick-off: the operator just confirmed, the turn has settled, and the queue
			// is non-empty — start the first pass now instead of waiting a full idle
			// grace for the first nudge. Not a core nudge: no nudgeCount, no cooldown.
			const pickable = pickableIds(tickets).length;
			audit("kickoff", { target, pickable });
			deliver(NUDGE_MESSAGE_TYPE, buildNudgeText({ target, pickable, checkCommand: check, maxParallel }));
		}
	});
}
