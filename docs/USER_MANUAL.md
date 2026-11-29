# Show Scout — Technician User Manual

**Show Scout** is a live-production & AV network health monitor built for lighting, audio, video, and show-control technicians (sACN, Art-Net, Dante/AES67, NDI, PTPv2, Intercom).

---

## 1. Quick Start (Single-Cable Management VLAN)
1. Plug your laptop into the **Management VLAN** of your production network.
2. Select your Ethernet interface in the **Top Control Bar** (or launch via `Net-App-Launcher`, which passes `--adapter-ip` / `--adapter-name` automatically).
3. Click **Add Switch** to enter a switch IP + read-only SNMPv2c community string (`public`), or click **Scan Management VLAN (ARP)** to discover switches automatically.
4. Click **Start** to begin continuous SNMP polling (`5s` / `10s` / `30s`) and embedded UDP Syslog listening (`5140` or `514`).

---

## 2. Reading the Switch Faceplate Cards
- **Green Tile**: Active healthy link.
- **Amber Tile**: 100M step-down on a trunk, half-duplex mismatch, CRC/FCS error delta, bandwidth >= 80%, or weak SFP optical Rx power (`< -14 dBm`).
- **Red Tile**: PoE overload/fault, critical optical Rx (`< -18 dBm`), or a baseline-locked link that dropped.
- **Purple Tile (`BLK`)**: Spanning Tree Ring Split (healthy backup ring port).
- **Role Pills**: `STP ROOT` (warns in amber if using default priority `32768`) and `IGMP QUERIER`.

---

## 3. Lock Show Baseline
Once the rig is verified during focus/soundcheck:
1. Click **Lock Baseline** in the Top Control Bar.
2. Show Scout snapshots every switch's uptime, STP Root role, active port speeds, native VLANs, and connected MAC addresses.
3. Any mid-show drift — **Link Drop**, **100M Step-Down**, **Swapped Cable** (showing which port the cable originally came from), **Switch Reboot**, or **STP Root Shift** — raises an immediate Plain-English triage alert and populates the Tier 5 **BASELINE DIFF** tab.

---

## 4. Real-Time Syslog Correlation
Point switch Syslog output to your Show Scout laptop IP on UDP `514` (requires elevated privileges on Linux/macOS; Show Scout offers a 1-click **Copy Fix Command** banner) or UDP `5140` (unprivileged).
- Automatically normalizes Cisco (`GigabitEthernet1/0/4`, `Te1/0/2`, `gi4`), Netgear (`0/4`), and Luminex (`Port 4`, `SFP15`) port tokens.
- Detects intermittent cables (`>= 3` link state transitions within 60 seconds).
- Accepts optional companion RFC 5424 alerts from `arp-scout` and `igmp-tester`.

---

## 5. Demo Mode & Fault Simulator
Click **Demo** to load a 4-switch festival rig (FOH Core M4250, Stage Left GigaCore, Stage Right Cisco C1300, Truss 1 PoE) with an interactive **Fault Simulator** (`Link Drop`, `100M Step-Down`, `Swapped Cable`, `Switch Reboot`, `STP Ring Shift`, `Dirty Fiber`) and a 5-step Guided Walkthrough. Clicking **Exit Demo** auto-clears all simulated data.
