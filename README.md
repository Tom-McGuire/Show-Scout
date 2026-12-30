# Show Scout — Monitor AV Network Switches During a Live Show

When a moving light drops off mid-cue, Dante audio clicks, or a crew member accidentally swaps a trunk cable behind a rack, you don't have time to SSH into four switches and decode raw SNMP OIDs. **Show Scout** lets you plug a single laptop into the Management VLAN to **monitor AV network switches during a live show** across every lighting, audio, video, and comms VLAN (`sACN`, `Art-Net`, `Dante/AES67`, `NDI`, `PTPv2`, `Intercom`) — giving you instant **Plain-English Triage** (`What Happened` / `Likely Show Impact` / `What to Check`) the second something drifts.

> **Documentation:** Read the full **[Technician User Manual](docs/USER_MANUAL.md)** (also built into the app via the `?` button in the Top Control Bar).

![Show Scout Dashboard — 4-Switch Festival Rig Demo with Plain-English Triage, PoE Budgets, and Optical DOM](docs/images/show-scout-dashboard.png)

### Demo Fault Simulator & Live Baseline Diff

Lock your verified rig after soundcheck or focus. The 5-second demo below shows Show Scout catching a **100M Step-Down** and a **Swapped Cable** mid-show, surfacing the exact switch, port, and plain-English recovery steps:

![Show Scout Fault Simulator catching a 100M Step-Down and Swapped Cable](docs/images/show-scout-fault-sim.gif)

---

## Download & Installation

Show Scout is part of the **Network Suite**. You can install and update all suite tools together using **[Scout Launcher](https://github.com/Tom-McGuire/Net-App-Launcher)**, or download standalone builds directly:

- **[Scout Launcher Releases](https://github.com/Tom-McGuire/Net-App-Launcher/releases)** *(Recommended — manages updates, shared device naming, and Dark/Light theme sync across the suite)*
- **[Show Scout Releases](https://github.com/Tom-McGuire/Show-Scout/releases)** — Pre-built binaries for **Windows (x64)**, **macOS**, and **Linux (x64)** (includes both the desktop app and the `show_scout_cli` headless worker)

> **Windows & macOS Security Prompts:** Pre-built releases are not yet commercially code-signed.
> - **Windows:** If SmartScreen appears, click **More info** → **Run anyway**.
> - **macOS:** Right-click `show_scout.app`, select **Open**, and confirm (or run `xattr -c show_scout.app` in Terminal).

---

## Key Capabilities

### Monitor SNMP Switch PoE Health, Links & Fiber Optics
- **Continuous SNMPv2c Telemetry (`5s` / `10s` / `30s`)**: Track **SNMP switch PoE health** (`>= 80%` warning / `>= 90%` critical budget bars and per-port overload faults), switch uptime & silent reboot detection, chassis temperature, `100M` trunk step-downs, half-duplex mismatches, 64-bit TX/RX throughput, CRC/FCS error deltas, STP Root & Ring Split (`BLK`) ports, IGMP Snooping & Querier status, LLDP neighbors, and `ENTITY-SENSOR-MIB` SFP/SFP+ Optical DOM (`Rx/Tx dBm`).
- **In-App Switch Setup Guides**: Built-in read-only SNMPv2c configuration steps for **Netgear AV Line (M4250/M4300/M4350)**, **Cisco Catalyst (C1200/C1300/CBS)**, and **Luminex GigaCore**.

### Detect Intermittent Cable Flaps via Syslog Correlation
- **Real-Time Syslog Correlation (UDP `5140` / `514` & `shared_logs.db`)**: **Detect intermittent cable flap syslog** storms (`>= 3` link transitions in 60 s) alongside hardware, PoE, optical, and STP faults using RFC 3164/5424 parsing and vendor port normalization (Cisco, Netgear, Luminex, generic).
- **Zero-Conflict Suite Ingestion**: Tails the shared WAL-mode `shared_logs.db` written by **Syslog Scout** (and companion alerts from **ARP & Subnet Scout** and **Multicast Scout**) without stealing UDP port `514`.

### One-Click `Lock Show Baseline` & Drift Diffing
- Snapshot your healthy rig after focus/soundcheck. Any mid-show **Link Drop**, **100M Step-Down**, **Swapped Cable** (identifying which switch and port the cable moved from), **Switch Reboot**, **VLAN Drift**, or **STP Root Shift** raises an immediate alert and populates the **BASELINE DIFF** inspector.

### Bidirectional Design Scout Integration
- **Import `.netdesign`**: Loads switches with Management IPs from **Design Scout** (`.netdesign` format preserved for backwards compatibility) and locks a **Design Baseline** to verify live site cabling against your pre-show plan, without overwriting existing SNMP communities.
- **Export `.netdesign`**: Exports live switches, VLANs, IGMP Queriers, LLDP trunks, and discovered endpoints (100% credential-free) for offline STP, VLAN, and multicast simulation in **Design Scout**.

### Automatic Rig Memory, OS Keychain & Interactive Demo
- **Automatic Rig Memory**: Remembers your switch targets, poll/Syslog settings, and locked baseline across daily power-downs. SNMPv2c community strings are stored exclusively in your OS native credential vault — never in plaintext JSON or reports.
- **Interactive Festival Rig Demo**: Click **Demo** to explore a 4-switch live festival rig with the built-in **Fault Simulator** (`Link Drop`, `100M Step-Down`, `Swapped Cable`, `Switch Reboot`, `STP Ring Shift`, `Dirty Fiber`) and a 5-step **Guided Walkthrough**.
- **Network Suite Sync**: Shared device naming & OUI vendor lookup via `shared_devices.db`, plus live cross-process **Dark & Light Mode** sync from **Scout Launcher**.

---

## Requirements & Platform Notes

- **Switch Access**: Read-only **SNMPv2c** enabled on managed switches reachable from the Management VLAN (default UDP port `161`; custom ports supported).
- **Syslog Correlation**: Embedded listener uses unprivileged UDP port `5140` by default (privileged UDP `514` requires `CAP_NET_BIND_SERVICE` on Linux or administrator privileges on macOS/Windows), or automatically tails `shared_logs.db` when **Syslog Scout** is running.
- **Credential Storage**: Uses **Windows Credential Manager**, **macOS Keychain**, or **Linux `libsecret`** (`libsecret-1-dev` / GNOME Keyring or KWallet) to protect SNMP community strings.
- **Suite Control API**: Exposes a local loopback `SuiteControlServer` on port `44105` for `scout show ...` automation and headless monitoring.

---

## CLI Usage (`show_scout` & `show_scout_cli`)

### Desktop App Launch Flags
```bash
show_scout --adapter-ip 10.10.1.50
show_scout --adapter-name eth0
```

### Headless CLI Worker (`show_scout_cli`)
The pure-Dart `show_scout_cli` binary supports scripted polling, baseline diffing, syslog correlation, report generation, and headless `serve` mode:

```bash
# Poll a single switch (supports custom --port and --community-env)
show_scout_cli poll --switch 10.10.1.10 --port 161 --community-env SHOW_SNMP_RO --json

# Lock a baseline and diff against it with shared_logs.db syslog correlation
show_scout_cli lock-baseline --switch 10.10.1.10 --out baseline.json
show_scout_cli diff --switch 10.10.1.10 --baseline baseline.json --correlate-syslog

# Poll an entire rig and export a Markdown health report
show_scout_cli report --rig show_scout_rig.json --out show_report.md

# Run headless monitoring daemon with SuiteControlServer on port 44105
show_scout_cli serve --rig show_scout_rig.json --poll-interval 15
```

---

## Building from Source

Requires **Flutter 3.50+** (Dart 3.13+).

```bash
flutter pub get
flutter analyze
flutter test
```

### Desktop & CLI Release Builds
- **Linux** (requires `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libsqlite3-dev libsecret-1-dev libjsoncpp-dev`):
  ```bash
  flutter build linux --release
  dart build cli --target=bin/show_scout_cli.dart -o build/cli_linux
  ```
- **macOS**:
  ```bash
  flutter build macos --release
  dart build cli --target=bin/show_scout_cli.dart -o build/cli_macos
  ```
- **Windows**:
  ```powershell
  flutter build windows --release
  dart build cli --target=bin/show_scout_cli.dart -o build/cli_windows
  ```

---

## License

See [LICENSE](LICENSE).
