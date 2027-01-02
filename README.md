# Personal rootless APT mirror
Unofficial mirror of the allow-listed published YouMod rootless DEB. EeveeSpotify Reincarnated is intentionally excluded from synchronization and the Sileo index while its DEB lacks verified Pixie compatibility. No IPA or YouTube app binary is distributed. Only the explicitly allow-listed open-source tweak is mirrored; the generator verifies the exact upstream commit, checksum, architecture and license, and includes corresponding-source links and licensing on the deployment page. Any other source needs an explicit adapter and redistribution license review before enabling it.

## Setup
Create a public GitHub repository under the personal account, upload these files, then choose Settings → Pages → Build and deployment → GitHub Actions. Run the "Sync rootless APT mirror" workflow manually once. In Sileo add the resulting Pages URL (not the GitHub code URL). The workflow checks every six hours; GitHub may delay scheduled runs. A failed synchronization does not deploy, leaving the last successful Pages version available. The workflow records real successful deployments and monthly health in sync-state.json using the GitHub Actions bot identity. This also keeps a visible activity record; GitHub may still disable scheduled workflows in inactive repositories after 60 days.

YouMod's known malformed Depends line is repaired only when that exact defect is present. The control archive's Name and Version fields are also made product-first (e.g. YouMod 2.1, version 1:2.1+20261231.1). The Debian version epoch 1 ensures updates from the previously published date-only version, while the suffix keeps daily build ordering. The original data archive is byte-identical. No Spotify or YouTube app binaries or audio files are distributed. The source link is tied to the deployment's commit, not main. Do not add arbitrary third-party binaries.


## Original tweaks: DockFit and CCExit
Development, specifications, design decisions, device-test history and release instructions: [Developer handoff](docs/tweaks/README.md). Before modifying these tweaks, read [AGENTS.md](AGENTS.md). The original tweaks are built and published independently of the upstream mirror.

PhotoShuffleFix is an independent iOS 16 rootless project; see [the design and testing guide](photo-shuffle/README.md). It leaves native wallpaper/Focus settings intact and starts in diagnostic mode.

## YouMod nightly changelog
Sileo native details and changelog are generated from the exact source commits of consecutive published YouMod builds; the last nine entries are retained in sync-state.json. Same-source rebuilds, documentation-only, build/packaging/auxiliary-tool changes, implementation/configuration changes and unavailable comparisons are distinguished in Japanese. Original commit summaries are shown as plain labels; no API or AI translation is required. The package binary and sortable version are unchanged. This is a source-difference indicator, not a device-test result. The first comparison is seeded from the previous recorded 2026.12.31-1 publication.
