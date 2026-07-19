# pocketvm-pool — Agent Handoff & Build Prompt

> **You are the coding agent picking this up.** Read this whole file before writing code.
> It encodes constraints that are expensive to rediscover. The previous agent verified
> them against real APIs and browser behavior; treat the Invariants section as law unless
> you find hard evidence otherwise, and if you do, record it in the Burn Log.

---

## 0. Mission (one sentence)

Turn `pocketvm` (a single-file browser Linux VM, already built) into an **opt-in pool of
disposable Linux sandboxes** that AI agents can drive through an MCP tool, where the compute
is other browsers (laptops first, phones best-effort) that have loaded a worker page.

You are building three things:

1. `coordinator` — a tiny WebSocket hub (job queue + fanout).
2. `worker` — the pocketvm page, extended to register with the coordinator and run jobs.
3. `pocketvm-mcp` — a FastMCP server exposing `sandbox.run`, `sandbox.list_workers`, `sandbox.reset`.

---

## 1. Invariants (load-bearing — do not violate)

> ⚠️ Each of these killed a "simpler" design. Breaking one silently wastes days.

| # | Invariant | Why it exists |
|---|-----------|---------------|
| I1 | **A browser tab cannot accept inbound connections.** No port, no mDNS visible to JS. | An agent can NEVER discover a device on the LAN and push work to it. All connections are outbound from the worker. |
| I2 | **Discovery is inverted: workers dial out and register.** "Devices on the LAN" = "browsers that opened the worker URL." "Remote browsers by URL" = you loading the worker page on that device, not the agent reaching it. | Direct consequence of I1. The pool is opt-in, never scanned. |
| I3 | **This is not zero-backend.** The coordinator is the one required server. | Fanout to already-connected tabs needs a persistent socket endpoint. Keep it minimal but it must exist. |
| I4 | **iOS/Safari suspends background tabs.** Lock screen or app-switch → tab freezes, timers throttle, memory reclaimed. | Phones are BEST-EFFORT capacity, never guaranteed. Default worker pool = laptops/desktops. Mark phone workers `unreliable` in the registry. |
| I5 | **v86 is 32-bit, single-core, ~Pentium-4-class.** | The product value is **isolation + disposability**, NOT throughput. Do not sell or design this as distributed compute. If the user needs speed, the answer is real containers, not this. |
| I6 | **This architecture is functionally a botnet.** Whoever holds the coordinator runs code on every registered browser. | Auth token per worker, explicit per-device consent on the worker page, hard trust boundary. Non-negotiable, ship in v1. |
| I7 | **No guest networking in v1.** Results come back by scraping the guest serial console (`serial0-output-byte`) and shipping stdout over the coordinator WS. | Real guest networking needs a WebSocket relay (WebVM's Tailscale approach) or v86's fetch backend — both expand attack surface. Defer. |
| I8 | **Never trust worker-reported results from untrusted devices.** | A device owner can tamper with what the worker reports. v1 scope = the user's OWN devices only. |

---

## 2. Verified technical facts (already checked — reuse, don't re-research)

- v86 build shipped via npm package `v86` (version 0.5.420 confirmed working). Assets: `libv86.js`, `v86.wasm`. BSD-2 licensed.
- v86 public API actually used:
  - `new V86({ wasm_path, memory_size, bios, vga_bios, bzimage, cmdline, filesystem:{}, autostart })`
  - `emulator.add_listener("serial0-output-byte", byte => ...)` — guest stdout, one byte at a time.
  - `emulator.serial0_send(str)` — stdin to guest.
  - `emulator.save_state(): Promise<ArrayBuffer>` and option `initial_state: { buffer }` — snapshot/resume.
  - `emulator.destroy()` — MUST call before re-boot to avoid duplicate instances.
  - Event names also available: `emulator-loaded`, `emulator-ready`, `emulator-started`, `download-progress`.
- v86 does **not** need SharedArrayBuffer → **no COOP/COEP headers required**. (This is why v86 was chosen over CheerpX/WebVM, which is faster and 64-bit but proprietary and needs SAB.)
- Guest image: `buildroot-bzimage68.bin` (~7 MB), boots to a serial shell in seconds. Fetched from `https://i.copy.sh/buildroot-bzimage68.bin` (outside typical CI allowlists — fetch at deploy, don't assume network access in sandboxed build envs).
- Terminal layer: xterm.js 5.x from cdnjs. Mobile soft keyboard works via xterm's hidden textarea; a quick-keys bar (Esc/Tab/Ctrl/arrows) is required for iPad usability.
- The existing `pocketvm` app (index.html + lib/ + bios/) is the starting point for the worker. Do not rebuild the emulator wiring from scratch — extend it.

---

## 3. Architecture

```
                 ┌─────────────────────────────┐
   AI agent ───► │  pocketvm-mcp (FastMCP)      │  sandbox.run / list / reset
                 │  - talks to coordinator over │
                 │    a control WebSocket       │
                 └──────────────┬──────────────┘
                                │ WS (control channel, token-auth)
                 ┌──────────────▼──────────────┐
                 │  coordinator (Node or Python)│
                 │  - worker registry           │
                 │  - job queue + fanout         │
                 │  - result correlation by job_id
                 └───┬───────────┬───────────┬──┘
              WS ────┘     WS ───┘     WS ────┘   (workers dial OUT, I1/I2)
        ┌───────────┐ ┌───────────┐ ┌───────────┐
        │ worker    │ │ worker    │ │ worker    │
        │ laptop    │ │ laptop    │ │ iPad      │  ← reliable / reliable / best-effort (I4)
        │ (pocketvm)│ │ (pocketvm)│ │ (pocketvm)│
        └───────────┘ └───────────┘ └───────────┘
```

One coordinator. N workers (browsers) connect outbound. The MCP server is just another
authenticated client of the coordinator. Agents never touch workers directly.

---

## 4. Contracts (implement these exactly)

### 4a. Coordinator WebSocket protocol (JSON messages)

Worker → coordinator:
```json
{ "type": "register", "token": "<worker-token>", "device": "ipad-air", "reliable": false, "mem_mb": 256 }
{ "type": "job_result", "job_id": "j-abc", "stdout": "...", "exit_hint": 0, "truncated": false }
{ "type": "heartbeat", "worker_id": "w-3" }
```

Coordinator → worker:
```json
{ "type": "registered", "worker_id": "w-3" }
{ "type": "job", "job_id": "j-abc", "cmd": "uname -a", "timeout_ms": 15000 }
{ "type": "reset" }
```

Control client (MCP) ↔ coordinator:
```json
{ "type": "submit", "cmd": "...", "worker_id": "w-3|null", "timeout_ms": 15000 } → { "job_id": "j-abc" }
{ "type": "list_workers" } → { "workers": [{ "worker_id", "device", "reliable", "busy", "last_seen" }] }
{ "type": "reset", "worker_id": "w-3" }
{ "type": "result", "job_id": "j-abc", "stdout": "...", "status": "ok|timeout|worker_gone" }
```

Rules:
- Every socket authenticates with a token on first message; drop otherwise (I6).
- `submit` with `worker_id: null` → coordinator picks a free **reliable** worker; never auto-picks a best-effort phone unless none else exists.
- Correlate results by `job_id`. Time out jobs server-side (worker may have been suspended — I4).
- Cap `stdout` (e.g. 256 KB) and set `truncated`.

### 4b. Worker job execution (in the browser)

- On `job`: write `cmd + "\n"` via `serial0_send`; collect `serial0-output-byte` into a buffer
  until a shell-prompt sentinel or `timeout_ms`. Ship buffer back as `job_result`.
- Use a **unique command wrapper** to bound output reliably, e.g. echo a random marker before/after:
  `echo __START_<nonce>__; <cmd>; echo __END_<nonce>__:$?` — parse between markers, read exit code from END line. (`exit_hint`.)
- On `reset`: `destroy()` then re-boot fresh (or restore a clean `initial_state`). Guarantees no cross-job contamination.
- Consent gate: worker page must show an explicit "Join pool as a sandbox for <coordinator>" button. Do not auto-register (I6).

### 4c. MCP tool surface (FastMCP)

```
sandbox.run(cmd: str, worker_id: str | None = None, timeout_ms: int = 15000) -> { stdout, status, worker_id, truncated }
sandbox.list_workers() -> [ { worker_id, device, reliable, busy, last_seen } ]
sandbox.reset(worker_id: str) -> { ok: bool }
```
- MCP server holds ONE long-lived control WS to the coordinator; multiplex jobs by `job_id`.
- Surface `status: "timeout" | "worker_gone"` clearly so the calling agent can retry on another worker.

---

## 5. Build order

| Phase | Deliverable | Done when |
|-------|-------------|-----------|
| 0 | Repo scaffold, README (use RDD), `.gitignore`, MIT or match existing license | `make lint` clean |
| 1 | Coordinator: registry + WS auth + heartbeat/last_seen | Two mock workers register and appear in `list_workers` |
| 2 | Worker: extend existing pocketvm index.html — consent button, register, run-job loop with marker parsing | `sandbox.run("uname -a")` on a real laptop browser returns kernel string |
| 3 | Job routing: free-worker selection, reliability preference (I4), server-side timeout | Killing a worker mid-job yields `status:"worker_gone"`, not a hang |
| 4 | `pocketvm-mcp` FastMCP server + install matrix (Claude Code / Desktop / Docker) | Agent calls all three tools end-to-end |
| 5 | Auth hardening + `reset` isolation test | Job B cannot see files created by job A after reset |

---

## 6. Acceptance criteria

- [ ] A laptop browser opening the worker URL and clicking consent appears in `sandbox.list_workers()`.
- [ ] `sandbox.run("echo hi")` returns `stdout` containing `hi` and `status:"ok"`.
- [ ] Output-boundary markers correctly isolate command output (no prompt/banner leakage).
- [ ] `sandbox.reset(id)` proven to clear guest state between jobs.
- [ ] A suspended/closed worker produces `status:"worker_gone"` or `"timeout"` within `timeout_ms`, never an infinite wait.
- [ ] No worker registers without an explicit consent click and a valid token.
- [ ] Phone workers are tagged `reliable:false` and are not auto-selected when a laptop is free.
- [ ] No secrets in committed files (tokens via env / local-only config).
- [ ] README documents the trust model in plain language (I6, I8).

---

## 7. Security requirements (ship in v1, not later)

- Per-worker bearer token; coordinator rejects unauthenticated sockets immediately.
- Coordinator bound to LAN / behind auth by default; document how to expose it safely (do NOT put a naked coordinator on the public internet).
- Worker consent UI names the coordinator it will serve.
- v1 scope statement in README: **user's own devices only.** Untrusted-device support is out of scope and out of trust model (I8).
- Secrets (tokens, coordinator URL if private) live in `.env` / `CLAUDE.local.md` / local config, git-ignored. Never commit.

---

## 8. Non-goals (v1)

- Guest networking / internet from inside the VM (I7).
- x86-64, multi-core, GPU, "fast" execution (I5).
- Arbitrary third-party device recruitment (I6, I8).
- File upload/download UI (the empty 9p filesystem is mount-ready — defer to v2).
- Auto-scaling, load metrics, SLAs.

---

## 9. Open questions (resolve before or during Phase 1)

1. Coordinator language: Node (`ws`) or Python (`websockets`/FastAPI)? Pick one; Python aligns with the FastMCP server sharing a runtime.
2. Shell prompt sentinel vs. explicit echo markers — markers are more robust across images; confirm on the buildroot image.
3. Worker reconnect/resume: on transient disconnect, re-register with the same `worker_id` or issue a new one? (New is simpler and safer.)
4. Should `sandbox.run` support a persistent session (stateful shell) or force one-shot isolated commands? One-shot is the safer default; sessions are a v2 request.

---

## 10. How to talk to the human (Emmanuel)

- Caveman-simple by default: terse, direct, no preamble. Answer first.
- He is an infra/software engineer (AWS/EKS/Airflow/FastMCP background). Assume high technical fluency; skip basics.
- Before coding a phase, confirm a concise plan (goal, scope, risks, acceptance). Don't over-plan small steps.
- Verify current library behavior against official docs before tool-specific commands; he expects sources cited when accuracy matters.
- When a codebase change implies doc changes, update README / burn log / decision notes.

---

## 11. Burn Log (append as you learn — this is the point of the handoff)

> Record every constraint you hit, every "obvious" idea that failed, and why. The next
> agent (or model) inherits this instead of your memory. Start here:

- **BURN**: Considered agent-scans-LAN-and-pushes-to-devices. Impossible — browsers accept no inbound (I1). Inverted to opt-in outbound registration.
- **BURN**: Considered zero-backend fanout. Impossible — need one persistent WS endpoint (I3).
- **BURN**: Considered phones as reliable capacity. iOS suspends background tabs (I4) → best-effort only.
- **BURN**: Chose v86 over CheerpX/WebVM despite v86 being slower/32-bit — CheerpX is proprietary and needs SAB/COOP-COEP headers; v86 stays static-hostable and open (BSD-2).
- _(next agent: add yours)_

---

## 12. First move for the picking-up agent

1. Confirm the plan with Emmanuel in ≤2 questions (coordinator language; one-shot vs session).
2. Scaffold repo + RDD README + `.gitignore` + burn log.
3. Build Phase 1 (coordinator registry) against two mock workers before touching the browser.
4. Only then extend the existing pocketvm `index.html` into the worker.

Do not start by rebuilding the emulator. It works. Build the pool around it.
