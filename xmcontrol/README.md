# XMControl
iOS 16 rootless companion for Sony WF-1000XM4 and Sonitus. Scope: existing paired device, native Control Center 1x1 module, native Batteries widget, no Sound Connect requirement. Release readiness is governed by [STATUS.md](STATUS.md).

Read [SPEC.md](SPEC.md), [DESIGN.md](DESIGN.md), [TESTING.md](TESTING.md) before changes. The initial stage is an instrumented integration PoC, not separate throwaway demos. Keep all sources here and all release artifacts in a dedicated xmcontrol-debs manifest; do not modify previously accepted DockFit, CCExit, PhotoShuffleFix or upstream mirror artifacts. Avoid broad SpringBoard/system hooks. No credentials/device identifiers/user logs in public Git.
