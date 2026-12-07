<div align="center">
🌐 Nexchro Browser

The browser that doesn't gamble on a single engine.

A desktop browser in Rust where the rendering engine is a swappable component, not a foundation.

License: MIT Rust Version LOC

WebKit today. Servo tomorrow. Your choice, always.
</div>
🎯 Why Nexchro Exists

Every mainstream browser is welded to one engine. If the engine crashes, the tab dies. If the engine is slow on a site, you're stuck with it. If a better engine ships tomorrow, you wait years for the vendor to adopt it.

Nexchro flips the model: the orchestrator owns the session, the engines just render. Swap them, route around them, survive their failures.

┌──────────────────────────────────────────────┐
│              YOU (tabs, palette, DevTools)   │
├──────────────────────────────────────────────┤
│         ORCHESTRATOR (session owner)         │
│   routing · failover · policies · state      │
├──────────┬──────────────┬────────────────────┤
│  WebKit  │    Servo     │   Mock Engine      │
│  (wry)   │  (optional)  │ (deterministic)    │
└──────────┴──────────────┴────────────────────┘

⚡ Feature Highlights
Feature	What it does
🔀 Engine-agnostic core	One engine API, three implementations (WebKit/wry, Servo, mock)
🛡️ Auto-failover	Engine crash? The orchestrator reroutes to the fallback and restores the tab — policy persisted in DB
🗺️ Domain routing	Pin specific domains to specific engines (routing_policy.json)
🧰 Full DevTools	Console, REPL, network journal, F12 DOM inspector
⌨️ Ctrl+K palette	Every action, one keystroke away
🧊 Tab freezing	Inactive tabs suspended — RAM stays flat as your tab count grows
📊 Live RAM scoreboard	Per-tab, per-engine memory usage in real time
🤖 Built-in copilot	Contextual assistant plugged into page state
🏗️ Architecture at a Glance

    9 Rust crates, ~9,900 lines — no bloat, every crate has a job
    Orchestrator-first design: sessions, cookies, and scroll state live outside the engine, so a crash costs you nothing
    Deterministic mock engine: run the full UI/UX pipeline in CI without a single network call
    
🧪 The Demo That Sells It

    Open 3 tabs on WebKit
    Kill the engine process (kill -9 from another terminal)
    Watch tabs reroute to fallback — scroll position preserved, session intact

Try that on a monolithic browser.
📜 Licensing

Deliberately split:

    Core + engine adapters + UI → MIT — fork it, embed it, ship it
    NEXCHRO Orchestrator → proprietary license, held by the author

The interesting ideas (failover, routing, state ownership) stay protected. Everything you need to build on top stays free.
🗺️ Roadmap

    Extension API (v0.2)
    Third-party engine registration
    Per-domain privacy profiles
    Servo promoted from optional to co-equal
    Session sync across devices

<div align="center">

v0.1 — 9 crates, one idea: engines should be replaceable.

⭐ Star it if you believe browsers should compete on architecture, not momentum.
</div>
