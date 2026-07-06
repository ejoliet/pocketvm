# pocketvm

Boot a fully functional Linux VM in any browser tab. Zero backend — the phone/iPad **is** the compute.

## Purpose

- **Problem**: you want a disposable Linux sandbox on iPhone/iPad/laptop without a server, SSH, or an app.
- **Solution**: v86 compiles x86 machine code to WebAssembly at runtime inside the browser. This repo wraps it in a mobile-first terminal UI with state save/resume.
- **Who benefits**: quick shell tests, teaching, scripting sandboxes, air-gapped demos.

## Architecture

```
Browser tab (all compute local)
├── xterm.js  ── terminal UI + mobile quick-keys bar (Esc/Tab/Ctrl/arrows)
├── libv86.js ── x86→WASM JIT emulator (BSD-2)
│     ├── bios/seabios.bin + vgabios.bin
│     └── images/buildroot-bzimage68.bin  (Linux kernel + rootfs, ~7 MB)
└── IndexedDB ── VM snapshot persistence (save_state / initial_state)

Hosting: any static file server. No API, no websockets, no cookies.
```

## Stack Decision

| Layer | Chosen | Why | Rejected |
|-------|--------|-----|----------|
| VM engine | **v86** (BSD-2, active, npm `v86`) | Fully open source; works on iOS Safari; no special HTTP headers; single JS + WASM file | **CheerpX/WebVM** — faster and runs full Debian, but proprietary engine (free for individuals only, self-hosting builds needs a license) and requires SharedArrayBuffer → COOP/COEP headers. **container2wasm** — great for custom Docker images, but larger artifacts and slower boot |
| Guest OS | Buildroot bzimage (v86 test image) | ~7 MB, boots to serial shell in seconds on a phone | Alpine 9p image — richer but hundreds of files + slower first load |
| Terminal | xterm.js 5.x (CDN) | De-facto standard; handles mobile soft keyboard via hidden textarea | v86 built-in VGA screen — unusable for typing on touch devices |
| Persistence | IndexedDB snapshot | `save_state()` → ArrayBuffer, resume via `initial_state` | localStorage (size limits), backend storage (violates zero-backend goal) |

> 💡 v86 is 32-bit x86 (~Pentium 4 class). Fine for shell/busybox/scripting sandboxes. If you later need x86-64 or near-native speed, WebVM/CheerpX is the upgrade path — same "browser is the computer" model.

## Repository Layout

```
pocketvm/
├── index.html            # entire app (UI + emulator wiring, no build step)
├── lib/
│   ├── libv86.js         # v86 build (from npm package `v86`)
│   ├── v86.wasm          # emulator core
│   └── LICENSE           # BSD-2 (v86)
├── bios/
│   ├── seabios.bin
│   └── vgabios.bin
├── images/               # guest image lives here (fetched, not committed)
├── fetch-image.sh        # one-time image download
└── serve.sh              # local static server
```

## Quick Start

```bash
git clone <your-repo> pocketvm && cd pocketvm
./fetch-image.sh          # downloads buildroot-bzimage68.bin (~7 MB)
./serve.sh                # http://localhost:8000
```

On the phone/iPad (same Wi-Fi): open `http://<laptop-lan-ip>:8000`. Tap the terminal to raise the keyboard. First boot takes 10–30 s; use **☰ → Save state** and reloads resume instantly.

## Deploy (still zero backend)

| Target | How |
|--------|-----|
| GitHub Pages | Commit everything incl. `images/` (7 MB is fine), enable Pages on `main`. Done. |
| Cloudflare Pages | `wrangler pages deploy .` or connect the repo. Free tier is plenty. |
| S3 + CloudFront | `aws s3 sync . s3://bucket --exclude ".git/*"`; no special headers needed. |

No COOP/COEP headers required — v86 does not need SharedArrayBuffer.

## Configuration Reference

| Setting | Where | Default | Notes |
|---------|-------|---------|-------|
| `?mem=` | URL param | `128` (MB) | Power of 2; 256 is safe on modern iPads, 512+ may pressure Safari memory limits |
| `?image=` | URL param | `images/buildroot-bzimage68.bin` | Any v86-bootable bzimage; build your own via v86 `tools/docker/alpine/` or Buildroot |
| `cmdline` | `index.html` | `console=ttyS0 tsc=reliable mitigations=off random.trust_cpu=on` | Serial-first boot |

## Interface Contract (v86 API used)

| Call | Purpose |
|------|---------|
| `new V86({bzimage, bios, cmdline, ...})` | boot |
| `add_listener("serial0-output-byte", fn)` | guest → terminal |
| `serial0_send(str)` | terminal → guest |
| `save_state(): Promise<ArrayBuffer>` | snapshot |
| `initial_state: {buffer}` | resume |
| `destroy()` | teardown before reboot |

## Error Handling

- Image fetch failures surface in the status bar via the `download-progress` listener.
- `save_state` / IndexedDB failures are caught and shown; the VM keeps running.
- Reboot always calls `destroy()` first to avoid duplicate emulator instances.

## Testing

- **Smoke test**: boot → `uname -a` → expect a 32-bit Linux banner within 30 s.
- **Persistence**: `touch /root/hello` → Save state → reload page → `ls /root` shows the file.
- **Mobile**: verify Esc/Tab/Ctrl quick keys in `vi` on iOS Safari (the reason the keys bar exists).

## Non-Goals (v1)

- No networking inside the guest (needs a WebSocket relay or the fetch-based v86 network backend → adds a backend or third-party dependency; see [v86 networking docs](https://github.com/copy/v86/blob/master/docs/networking.md)).
- No x86-64, no multi-core, no GPU.
- No file upload/download UI (the empty 9p filesystem is mounted-ready for a v2).

## Open Questions

- Pin a self-hosted copy of xterm.js instead of cdnjs for fully offline PWA use?
- Ship an Alpine 9p image variant with `python3` for richer sandboxing (~40 MB)?

## Next Steps

1. `./fetch-image.sh && ./serve.sh`, test on the iPad.
2. Push to GitHub, enable Pages.
3. Add a service worker + manifest → installable offline PWA ("Add to Home Screen").
4. Optional: swap in a custom Buildroot image with your test toolchain baked in.

## Sources

- v86: https://github.com/copy/v86 (npm: https://www.npmjs.com/package/v86)
- WebVM/CheerpX comparison: https://github.com/leaningtech/webvm , https://cheerpx.io/docs/overview
- xterm.js: https://xtermjs.org/
