# Show Scout

**Live Production & AV Network Health Monitor** for lighting, audio, video, and show-control technicians (`sACN`, `Art-Net`, `Dante/AES67`, `NDI`, `PTPv2`, `Intercom`).

Plug a single laptop into the **Management VLAN** to monitor every switch, port, PoE budget, fiber optical level, Spanning Tree ring, IGMP querier, and connected device across all VLANs — with **Plain-English Triage** (`What Happened` / `Likely Show Impact` / `What to Check`) instead of raw OID graphs.

---

## Key Features

- **Continuous SNMPv2c Telemetry (`5s` / `10s` / `30s`)**
  - Switch identity, uptime & silent reboot detection, chassis temperature, PoE wattage & budget bars (`>= 80%` warning / `>= 90%` critical), per-port link speed (`100M` trunk step-down detection), duplex mismatches, 64-bit TX/RX bandwidth, CRC/FCS error deltas, STP Root & Ring Split (`BLK`) ports, IGMP Snooping & Querier status, LLDP neighbors, and `ENTITY-SENSOR-MIB` SFP/SFP+ Optical DOM (`Rx/Tx dBm`).
  - Built-in read-only SNMPv2c setup guide for **Netgear AV Line (M4250/M4300/M4350)**, **Cisco Catalyst (C1200/C1300/CBS)**, and **Luminex GigaCore**.
- **Real-Time Syslog Correlation (UDP `5140` / `514`)**
  - Embedded RFC 3164 & RFC 5424 UDP listener with vendor port regex normalization (Cisco, Netgear, Luminex, generic), **intermittent cable flap detection** (`>= 3` transitions in 60s), hardware/PoE/STP fault correlation, and optional companion alerts from `ARP-Scout` and `IGMP-Tester`.
- **One-Click `Lock Show Baseline`**
  - Snapshot your verified rig after focus/soundcheck. Any mid-show **Link Drop**, **100M Step-Down**, **Swapped Cable** (showing which switch & port the cable came from), **Switch Reboot**, **VLAN Drift**, or **STP Root Shift** triggers an instant alert and appears in the **BASELINE DIFF** inspector.
- **Bidirectional Net-Design (`.netdesign`) Integration**
  - **Import `.netdesign`**: Auto-loads switches with Management IPs and locks a **Design Baseline** to verify live site cabling against your pre-show design.
  - **Export `.netdesign`**: Captures your live switches, VLANs, IGMP Queriers, LLDP inter-switch trunks, and discovered endpoints (100% credential-free) for offline STP, VLAN reachability, IGMP domain, and multicast simulation in **Net-Design**.
- **Automatic Rig Memory & OS Keychain Security**
  - Automatically remembers your switches, poll/Syslog settings, and locked baseline across daily power-downs.
  - SNMPv2c community strings are stored exclusively in your OS native credential vault (**Windows Credential Manager**, **macOS Keychain**, **Linux `libsecret`**) — never in plaintext JSON or exports.
- **Interactive Festival Rig Demo & Fault Simulator**
  - Click **Demo** to explore a 4-switch live festival rig with an interactive **Fault Simulator** (`Link Drop`, `100M Step-Down`, `Swapped Cable`, `Switch Reboot`, `STP Ring Shift`, `Dirty Fiber`) and a 5-step **Guided Walkthrough**.
- **Network Suite Integration**
  - Shared device naming & OUI vendor lookup via `network_suite_shared` (`shared_devices.db`).
  - Live cross-process **Dark & Light Mode** sync from `Net-App-Launcher`.
  - CLI `--adapter-ip` and `--adapter-name` support for pre-selecting the Management VLAN NIC on launch.

---

## Documentation

- **[Technician User Manual](docs/USER_MANUAL.md)** (also available in-app via the `?` button in the Top Control Bar).

---

## Building from Source

Requires **Flutter 3.50+** (Dart 3.13+).

```bash
flutter pub get
flutter analyze
flutter test
```

### Desktop Release Builds
- **Linux** (requires `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libsqlite3-dev libsecret-1-dev libjsoncpp-dev`):
  ```bash
  flutter build linux --release
  ```
- **macOS**:
  ```bash
  flutter build macos --release
  ```
- **Windows**:
  ```bash
  flutter build windows --release
  ```

### CLI Options
```bash
show_scout --adapter-ip 10.10.1.50
show_scout --adapter-name eth0
```

---

## Releases

Pre-built binaries for **Windows (x64)**, **macOS**, and **Linux (x64)** are built automatically via GitHub Actions on every `v*` tag and published on the [Releases](https://github.com/Tom-McGuire/Show-Scout/releases) page.

---

## License

See [LICENSE](LICENSE).
