# 検証計画と1回の共有
The initial on-device test must group uncertain runtime boundaries. Do not ask user for terminal commands, filenames, logs from Settings folders, or repeated identical install tests. 
## Automated
- Malformed/fragmented/stuffed frames, concatenation, duplicate ACK/data, checksum mismatch, oversized/unknown payload lengths, sequence mismatch, stream error/partial write and disconnect while pending; timeout finite, stale response ignored.
- Exact battery layouts only, reject unknown values; no unknown→0 conversion; no duplicated entries or replacement for unverified values. Cache per connection generation, old case value marked stale, connect/disconnect/timer/preferences state. 
- Mode cycle (NC/Wind→Transparency, Transparency/Off→preferred NC, unknown does not invert guessed state; disconnected→connect action, pending no new command), no mode change merely from connection. UI nonblocking. State not confirmed on mere send/ACK, actual response when available.
- Rootless arm64/arm64e package and executable/CC bundle/preferences metadata, registration/filter scope, binary dependencies; verify no firmware writes, public repo source/version manifest/sha and no unrelated package hash change. CI cannot establish hardware/appearance.
## User acceptance — one initial pass
1. Install validation build in Sileo; add XMControl via iOS Control Center settings. Restart SpringBoard where required once.
2. XM4 outside case disconnect then tap module; report connection success/progress, NC↔Transparency repeat, long press Off/NC/Wind if controls verified, no inadvertent CC close, CCExit blank tap/swipe. Confirm existing volume control Sonitus still works. 
3. Check CC expanded battery and small native Batteries widget, compare L/R/case with official app once afterward (app opened only for reference test, not dependency). Reconnect when case cannot be read, inspect unknown vs stale. Test widget + CC copy of same sample. 
4. Settings→XMControl→診断ログを共有. One text report with installation/OS/version, feature flags, per-process probe status, actual class/selector availability, protocol family/capabilities, parsed battery values and timestamps, mode requests/response/outcomes, connection attempts, session open duration/count, widget cache access/entry counts, errors if missing. Report available even when no log file. User can preview/copy/share. No MAC/raw device identifiers, no public upload.
5. If error, disable individual feature or uninstall only XMControl with Sileo; preserve Sonitus and prior tweaks. 
## Energy
Counters: session count, open duration, TX/RX frame count, successes/timeouts, interval actual. Compare connected session with disabled battery sync vs 10min vs 3min under similar media/output volume/NC mode and duration (multiple trials if needed); phone and buds battery percentage is coarse, no claim from single trial. Stop if audio disrupted or battery drain noticeable.
