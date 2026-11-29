# Show Scout — Technician User Manual

**Show Scout** is a live-production & AV network health monitor built for lighting, audio, video, and show-control technicians (sACN, Art-Net, Dante/AES67, NDI, PTPv2, Intercom).

---

## 1. Quick Start (Single-Cable Management VLAN)
1. Plug your laptop into the **Management VLAN** of your production network.
2. Select your Ethernet interface in the **Top Control Bar** (or launch via `Net-App-Launcher`, which passes `--adapter-ip` / `--adapter-name` automatically).
3. Click **Add Switch** to enter a switch IP + read-only SNMPv2c community string (`public`, masked by default with an eye toggle), or click **Scan Management VLAN (ARP)** to discover switches automatically.
4. Click **Start** to begin continuous SNMP polling (`5s` / `10s` / `30s`) and embedded UDP Syslog listening (`5140` or `514`).

---

## 2. Automatic Rig Memory & OS Keychain Security
Show rigs are typically powered down each night and brought back up the next morning. Show Scout automatically remembers your active show rig between restarts:
- **Remembered automatically**: Switch IPs, friendly names, SNMP ports, poll interval, Syslog port, and your locked **Show Baseline**.
- **Secure credential storage**: SNMPv2c community strings are stored exclusively in your operating system's native credential vault (**Windows Credential Manager**, **macOS Keychain**, or **Linux `libsecret`**) — never in plaintext JSON, baseline exports, or `.netdesign` files.
- **Demo Mode isolation**: Launching **Demo** never overwrites your real saved show rig.
- **Moving to a new venue**: Open the Import/Export (`↓`) menu in the Top Control Bar and choose **Forget Saved Rig & Secrets** to clear all remembered switches, baselines, and keychain entries.

---

## 3. Reading the Switch Faceplate Cards
- **Green Tile**: Active healthy link.
- **Amber Tile**: 100M step-down on a trunk, half-duplex mismatch, CRC/FCS error delta, bandwidth >= 80%, or weak SFP optical Rx power (`< -14 dBm`).
- **Red Tile**: PoE overload/fault, critical optical Rx (`< -18 dBm`), or a baseline-locked link that dropped.
- **Purple Tile (`BLK`)**: Spanning Tree Ring Split (healthy backup ring port).
- **Role Pills**: `STP ROOT` (warns in amber if using default priority `32768`) and `IGMP QUERIER`.

---

## 4. Lock Show Baseline
Once the rig is verified during focus/soundcheck:
1. Click **Lock Baseline** in the Top Control Bar.
2. Show Scout snapshots every switch's uptime, STP Root role, active port speeds, native VLANs, and connected MAC addresses.
3. Any mid-show drift — **Link Drop**, **100M Step-Down**, **Swapped Cable** (showing which switch and port the cable originally came from), **Switch Reboot**, **VLAN Drift**, or **STP Root Shift** — raises an immediate Plain-English triage alert and populates the Tier 5 **BASELINE DIFF** tab.

---

## 5. Net-Design (`.netdesign`) Bidirectional Integration
Show Scout works seamlessly with **Net-Design** so you can compare your live rig against an offline design or capture a live rig for offline troubleshooting:
- **Import Net-Design (`.netdesign`)**: Open the Import/Export (`↓`) menu → **Import Net-Design (.netdesign)…**. Show Scout loads all switches that have a Management IP and automatically locks a **Design Baseline** (expected STP Root, active links, negotiated speeds, VLANs, and endpoint MACs) so any wiring or configuration mismatch on site is flagged immediately.
- **Export to Net-Design (`.netdesign`)**: Open the Import/Export (`↓`) menu → **Export to Net-Design (.netdesign)…**. Show Scout exports your live switches, port modes/VLANs, IGMP Snooping/Querier settings, LLDP inter-switch trunks, and discovered endpoints into a `.netdesign` file (100% credential-free) that opens directly in Net-Design for offline STP, VLAN reachability, IGMP domain, and multicast flow simulation.

---

## 6. Real-Time Syslog Correlation
Point switch Syslog output to your Show Scout laptop IP on UDP `514` (requires elevated privileges on Linux/macOS; Show Scout offers a 1-click **Copy Fix Command** banner) or UDP `5140` (unprivileged).
- Automatically normalizes Cisco (`GigabitEthernet1/0/4`, `Te1/0/2`, `gi4`), Netgear (`0/4`), and Luminex (`Port 4`, `SFP15`) port tokens.
- Detects intermittent cables (`>= 3` link state transitions within 60 seconds).
- Accepts optional companion RFC 5424 alerts from `arp-scout` and `igmp-tester`.
- View filtered plain-English + raw Syslog events per switch/port in the Tier 5 **SWITCH SYSLOG FEED** tab.

---

## 7. Demo Mode, Fault Simulator & Suite Integration
- Click **Demo** to load a 4-switch festival rig (FOH Core M4250, Stage Left GigaCore, Stage Right Cisco C1300, Truss 1 PoE) with an interactive **Demo Fault Simulator** (`Link Drop`, `100M Step-Down`, `Swapped Cable`, `Switch Reboot`, `STP Ring Shift`, `Dirty Fiber`) and a 5-step **Guided Walkthrough**. Clicking **Exit Demo** auto-clears all simulated data.
- **Cross-Suite Naming & Theme Sync**: Renaming any device saves to `shared_devices.db` and syncs live across `ARP-Scout`, `Net Route Scout`, `Syslog Server`, and `Packet Inspector`. Dark & Light Mode changes toggled in `Net-App-Launcher` update live automatically.
