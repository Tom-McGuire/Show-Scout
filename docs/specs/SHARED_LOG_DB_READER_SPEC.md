# Specification: Shared Log DB Integration & Port-Level Syslog Correlation (`Show-Scout`)

> **Prerequisite:** `network_suite_shared` must first implement `SharedLogDatabase` and `SharedSyslogEvent` (see `network-suite-shared/docs/specs/SHARED_LOG_DB_SPEC.md`), and `Syslog-Server` must be writing live events to `shared_logs.db`.

---

## 1. Overview & Goal
Integrate **Show-Scout** with the Network Suite's shared WAL-mode SQLite log database (`shared_logs.db`) so Show-Scout can read live switch and device logs collected by **Syslog-Server** with **zero UDP port 514 conflicts**—allowing both apps to run side-by-side on the same laptop.

Incoming switch logs are automatically correlated to the exact **Monitored Switch**, **Physical Port**, and **Named Device** (from `shared_devices.db`), lighting up affected ports on the switch faceplate and generating Plain-English Triage alerts.

---

## 2. Implementation Requirements

1. **Upgrade & Initialize `SharedLogDatabase`**:
   - Run `flutter pub upgrade network_suite_shared` to pull `SharedLogDatabase` and `SharedSyslogEvent`.
   - Initialize `await SharedLogDatabase.instance.init()` on startup (handling graceful offline fallback if unavailable) and dispose cleanly on app exit.

2. **Live Log Tailing (`SharedSyslogTailService`)**:
   - On monitoring start, record `_lastSeenLogId = await SharedLogDatabase.instance.getLatestEventId()` (and optionally load the last 10–15 minutes of recent events for monitored switch IPs).
   - Subscribe to `SharedLogDatabase.instance.onLogsChanged` and call `getEventsAfterId(_lastSeenLogId)` to ingest newly arrived events incrementally.
   - Filter/correlate events whose `sourceIp` matches a monitored switch (or whose `ingestedBy` is a companion suite app like `arp-scout` / `multicast-scout`).

3. **Vendor Port Normalization & Event Classification (`SyslogPortCorrelator`)**:
   - Extract and normalize port numbers from switch log messages across major AV switch vendors:
     - **Cisco CBS / C1300 / Catalyst**: `gi4`, `te1/0/24`, `GigabitEthernet1/0/4`, `Fa0/4` $\rightarrow$ Port `4` / `24`
     - **Netgear M4250 / M4300**: `0/4`, `1/0/24` $\rightarrow$ Port `4` / `24`
     - **Luminex GigaCore / Generic**: `Port 4`, `eth4` $\rightarrow$ Port `4`
   - Classify messages into technician-friendly event categories:
     - `LINK_DOWN` / `LINK_UP` & **Link Flap Detection** (`>= 3` state transitions on the same switch+port within 60s)
     - `POE_OVERLOAD` / `POE_DENIED` / `POE_FAULT`
     - `STP_TOPOLOGY_CHANGE` / `STP_BLOCKING` / `LOOP_DETECTED`
     - `TEMP_FAN_PSU_FAULT` / `OPTICAL_SFP_WARN`

4. **UI Integration**:
   - **Switch Faceplate Highlighting**: When a critical/warning syslog event correlates to a specific switch port, highlight that port tile on the switch faceplate card and show the latest alert summary in its hover tooltip.
   - **Plain-English Triage Feed**: Emit structured `TriageAlert` items combining the switch name, port number, connected device's friendly name (from `SharedDeviceDatabase`), plain-English cause, and physical check hint.
   - **Port / Switch Inspector (`SWITCH SYSLOG FEED` Tab)**: Query `SharedLogDatabase.instance.getRecentEvents(sourceIp: switch.ip)` to display live + historical logs for the selected switch (with optional filter to just the selected port).

5. **Testing & Verification**:
   - Add unit tests for `SyslogPortCorrelator` regex normalization (Cisco, Netgear, Luminex), link-flap detection, and `SharedLogDatabase` tailing against an in-memory SQLite DB.
   - Run `flutter analyze` and `flutter test` with zero errors.
