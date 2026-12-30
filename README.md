# Power Scout

**Turn confusing Fluke 173x, 174x, and 177x power logger CSV exports into plain-English troubleshooting answers.**

When a lighting console reboots mid-show, an amplifier rack trips, or a commercial building circuit acts erratically, exporting raw logs from Fluke Energy Analyze Plus leaves you with a dozen dense `.txt`/`.csv` files (`_trend`, `_event`, `_wave`, `_hcycle`, `_pqharm3s`, `_transient`). **Power Scout** imports the entire folder in one click, auto-detects your electrical standard, and tells you in plain English whether power quality caused the fault — or if mains power was healthy and you should look elsewhere.

Designed for AV/event technicians, commercial electricians, and building engineers who need to **analyze Fluke 173x 177x CSV export** data fast, **check voltage dip harmonics EN 50160** (or ANSI C84.1 / IEEE 519) compliance at a glance, and **correlate equipment reboot power** events to the exact second an incident occurred.

![Power Scout Overview Dashboard](docs/images/power-scout-overview.png)

---

## Interactive Timeline, ITIC Curve & Harmonics Walkthrough

![Power Scout Timeline and ITIC Walkthrough](docs/images/power-scout-timeline-itic.gif)

---

## Core Features

- **One-Click Folder Import & Auto-Classification**: Automatically matches all 11 Fluke Energy Analyze Plus CSV/TXT export types (`_trend`, `_event`, `_wave`, `_hcycle`, `_transient`, `_demand`, `_pq`, `_pqfreq10s`, `_pqharm3s`, `_pqsupraharm`, `_pqinterharm3s`) by filename and header signature, detecting active phases (`L1`/`L2`/`L3`/`N`) and auto-selecting **EN 50160 (230/400V 50Hz)**, **ANSI C84.1 (120/208V 60Hz)**, **ANSI 277/480V 60Hz**, or **120/240V Split-Phase**.
- **Plain-English Triage & ITIC / CBEMA Tolerance Curve**: Evaluates voltage dips, swells, interruptions, neutral-to-earth rise, flat-topped voltage crest factor, THD-V, frequency drift, low power factor, periodic WaveShape deviations, and 1 MHz transients — plotting every PQ event directly onto the ITIC/CBEMA curve with actionable *What Happened*, *Equipment Impact*, and *What to Check* guidance.
- **Synchronized Multi-Track Timeline & Oscilloscope**: Smoothly zoom and scrub across 100,000+ samples with synced Voltage, Current, and THD-V / Power Factor tracks, normal operating tolerance bands, min/max envelopes, a minimap scrubber, and a raw sine-wave / WaveShape ΔV / 1 MHz transient oscilloscope modal.
- **Incident Time Correlation**: Enter the timestamp an equipment reboot or trip occurred (`±5 min` window) to immediately check for correlated power disturbances.
- **Harmonics & Supraharmonics Spectrum**: Inspect H1–H50 voltage & current harmonics against EN 50160 / IEEE 519 limits plus 2.1–30 kHz supraharmonic emissions.
- **Fixture Profile Extractor & Shared `fixture_power.db` Sync**: Extract normalized per-fixture steady-state load states (Standby, 50% Mid, 100% Full Load, P95 aggregation, triplen neutral factor $k_N$) and cold-start inrush profiles ($I_{\text{peak}}$, half-cycle RMS, $t_{50}$, $I^2t$, 50 ms envelope) with automatic voltage-band guards (`110-120V`, `230-240V`, `277V`) and `.fixture.json` / `.fixturepack.json` smart-merge interchange across the Network Suite.
- **Self-Contained `.pscout` Project Files & Reports**: Save an entire multi-CSV study (with technician annotations) into a single portable SQLite `.pscout` file, and export client-ready Markdown (`.md`) or CSV (`.csv`) reports.
- **Headless CLI Worker (`power_scout_cli`) & Control Server**: Automate `classify`, `analyze`, `events`, `correlate`, and `export` from scripts or the Network Suite CLI, or inspect a live GUI instance over loopback port `44116`.
- **Built-In Demo Study & Field Guide**: Load a realistic 4-hour 3-phase venue demo study (14,400 samples + dip/waveshape waveform captures) with one click — no Fluke files required to explore.

---

## Supported Fluke Hardware & Electrical Standards

| Category | Supported |
| :--- | :--- |
| **Fluke Loggers** | Fluke 1730, 1732, 1734, 1736, 1738, 1742, 1746, 1748, 1773, 1775, 1777 |
| **Export Software** | Fluke Energy Analyze Plus (`.txt` / `.csv` multi-file exports) |
| **Electrical Standards** | EN 50160 / IEC 61000-4-30 (`230V/400V 50Hz`), ANSI C84.1 / IEEE 519 (`120V/208V 60Hz`, `277V/480V 60Hz`, `120V/240V Split-Phase`) |
| **Project & Interchange Formats** | `.pscout` (SQLite study archive), `.fixture.json` / `.fixturepack.json` (Schema v1.2) |

---

## Download & Installation

Power Scout is part of the **Network & AV Scout Suite**. You can install it via the unified launcher or download standalone builds:

- **Recommended — Unified Launcher:** [**Scout Launcher**](https://github.com/Tom-McGuire/Net-App-Launcher) ([Download Launcher Releases](https://github.com/Tom-McGuire/Net-App-Launcher/releases)) — installs, updates, and syncs Dark/Light theme and `fixture_power.db` across all Scout desktop apps.
- **Standalone Power Scout Binaries (Windows, macOS, Linux):** [Power-Scout Releases](https://github.com/Tom-McGuire/Power-Scout/releases)

### Offline & Security Notes
- **100% Offline, Zero External Dependencies**: Power Scout bundles SQLite locally and requires no internet access, cloud account, or external CLI tools.
- **Windows SmartScreen / macOS Gatekeeper**: Release binaries are free, open-source builds and are not yet signed with commercial certificates.
  - **Windows**: If SmartScreen prompts, click **More info** → **Run anyway**.
  - **macOS**: Right-click `power_scout.app` → **Open**, or run `xattr -c power_scout.app` in Terminal.

---

## User Manual

Power Scout includes a built-in interactive **User Manual & Field Guide** accessible anytime from the **`?`** button in the top bar (covering Fluke export steps, EN 50160 vs. ANSI limits, ITIC curve interpretation, and fixture extraction).

> _Offline printable PDF (`USER_MANUAL.pdf`) coming soon._

---

## Headless CLI Quick Start (`power_scout_cli`)

Every release bundles the standalone `power_scout_cli` binary alongside the desktop app:

```bash
# Classify Fluke CSV/TXT exports in a folder
power_scout_cli classify --path ./fluke_exports

# Analyze a capture folder, auto-detect standard, and save a .pscout study
power_scout_cli analyze --input ./fluke_exports --standard auto --save-study venue.pscout

# Correlate an equipment reboot timestamp (±60 seconds)
power_scout_cli correlate --study venue.pscout --at 2026-05-12T15:18:00 --window-sec 60

# Export a client-ready Markdown troubleshooting report
power_scout_cli export --study venue.pscout --format markdown --out report.md
```

---

## Build & Test from Source

Requires [Flutter](https://flutter.dev) (stable channel, Dart 3.11+):

```bash
git clone https://github.com/Tom-McGuire/Power-Scout.git
cd Power-Scout
flutter pub get
flutter analyze
flutter test

# Run desktop app (linux, macos, or windows)
flutter run -d linux

# Build standalone CLI bundle
dart build cli --target=bin/power_scout_cli.dart -o build/cli_linux
./build/cli_linux/bundle/bin/power_scout_cli version
```

---

## License

Licensed under the [MIT License](LICENSE).
