# Repository guidance

This repository has two independent responsibilities: the existing allow-listed rootless APT mirror, and the original DockFit/CCExit tweaks in `tweak-poc/`. Do not mix changes to these.
For work on either original tweak, read these first:

1. [Development overview](docs/tweaks/README.md)
2. [Current status and test history](docs/tweaks/STATUS.md)
3. [Functional specification](docs/tweaks/SPEC.md)
4. [Design decisions](docs/tweaks/DECISIONS.md)
5. [Build, testing and release](docs/tweaks/BUILD.md)

Treat the current released DEBs and observed device behaviour as the baseline, not a greenfield rewrite. Keep stable package identifiers, package versions, existing preference keys, and the unaffected package byte-for-byte unchanged where possible. Preserve the existing mirror and its scheduled sync. Do not modify, republish, or add unrelated upstream packages as part of a tweak task.

Only change the functionality requested. Test the host logic, build the rootless package, validate the package contents and public APT index, then distinguish these checks from physical-device testing. Do not represent a successful GitHub Actions run as proof of iOS runtime behaviour. Keep docs updated for each change; put new design rationale and explicit test results in the appropriate file above. The outstanding Home issue is accepted for now; do not reopen it unless requested.

The repository is public: never commit personal screenshots, logs, device/user identifiers, secrets, or account credentials. Sanitised technical class names and test outcomes are sufficient. Use only authorised accounts and existing public free build runners; ask before using paid build services or changing public distribution scope.

For PhotoShuffleFix (separate from DockFit/CCExit), read [photo-shuffle/README.md](photo-shuffle/README.md) and [the latest physical-device test status](docs/photo-shuffle-status.md). Its filter is limited to PhotosPosterProvider, its first release is observe-only by default, and it has an independent build manifest; do not write to the system wallpaper store or rebuild the two established tweaks when developing it.
