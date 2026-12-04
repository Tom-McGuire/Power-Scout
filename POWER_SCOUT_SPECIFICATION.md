# Specification: Power Scout (Fluke Power Quality & Troubleshooting Analyzer)

> **App Name:** `Power Scout` (Repo: `power-scout` / Executable: `power_scout`)  
> **Target Hardware / Source:** Fluke 173x / 174x / 177x Power & Energy Loggers (CSV exports from **Fluke Energy Analyze Plus**)  
> **Target Audience:** Technicians, AV/Event Engineers, Building/Facilities Engineers investigating whether electrical power is causing equipment misbehavior  
> **Project File Format:** Self-contained SQLite database (`.pscout`)

---

## 1. Product Vision & Core Philosophy

When equipment behaves erratically in a commercial building or event space — random reboots, audio hum, dimmer/PSU failures, tripped breakers, or unexplained lockups — a Fluke 173x/174x/177x logger captures the electrical truth. However, **Fluke Energy Analyze Plus** exports dense, multi-file CSV datasets that are difficult to navigate and interpret without being a dedicated power-quality engineer.

**Power Scout** turns raw Fluke CSV exports into an intuitive, fast, troubleshooting-first desktop workspace:
1. **Equipment-First Triage ("Could power have caused this?")**: Automatically grades voltage stability, phase balance, neutral health, power factor, harmonics, and PQ events against **EN 50160** (50 Hz) or **ANSI C84.1 / IEEE 519** (60 Hz), explaining every anomaly in plain English: **What Happened**, **Likely Equipment Impact**, and **What to Check**.
2. **Incident Time Correlation**: Enter the approximate time an equipment glitch occurred (e.g., `14:22`) to immediately zoom to a ±5 min / ±30 min window and highlight every dip, swell, transient, neutral rise, or load surge around that moment.
3. **Oscilloscope-Smooth Timeline Scrubbing**: Synchronized multi-track charts built with Flutter `CustomPainter` + SQLite min/avg/max bucket downsampling — 60 fps mouse-wheel zoom, drag-to-zoom, minimap scrubber, and linked crosshairs even across 500,000+ logged samples.
4. **Portable Single-File Projects (`.pscout`)**: Import a whole folder of Fluke CSVs once, auto-classify them by filename + header signature, inspect/annotate findings, and save everything into a single `.pscout` SQLite file that reopens instantaneously.

---

## 2. Supported Electrical Standards & Profiles

Every `.pscout` project stores a configurable **Electrical Standard Profile** (switchable at any time, immediately re-evaluating tolerance bands and triage alerts):

| Profile | Nominal Voltage (L-N / L-L) | Frequency | Governing Standards | Key Limits (Default) |
| :--- | :--- | :---: | :--- | :--- |
| **UK / EU / AU (50 Hz)** | `230 V` / `400 V` (3-Phase Wye) or `230 V` (1-Phase) | `50 Hz` | **EN 50160** / IEC 61000-4-30 | Voltage `±10%` (`207–253 V`), Freq `±1%` (`49.5–50.5 Hz`), Voltage Unbalance `≤ 2%`, THD-V `≤ 8%`, Dip `< 90%`, Swell `> 110%` |
| **North America — 120/208V** | `120 V` / `208 V` (3-Phase Wye) | `60 Hz` | **ANSI C84.1** / **IEEE 519** | Voltage Range A `±5%` (`114–126 V`), Range B `+5.8% / -8.3%`, Freq `±0.5 Hz`, Unbalance `≤ 2%`, THD-V `≤ 5%` (IEEE 519), Dip `< 90%`, Swell `> 110%` |
| **North America — 277/480V** | `277 V` / `480 V` (3-Phase Wye) | `60 Hz` | **ANSI C84.1** / **IEEE 519** | Range A `±5%`, Range B `+5.8% / -8.3%`, THD-V `≤ 5%`, Unbalance `≤ 2%` |
| **North America — Split-Phase** | `120 V` / `240 V` (1-Phase 3-Wire) | `60 Hz` | **ANSI C84.1** / **IEEE 519** | Range A `±5%` per leg, Neutral current monitoring |
| **Custom / Generator / UPS** | User-defined L-N, L-L, Hz | `50 / 60 Hz` | User Overrides | Custom warning & critical thresholds for tight UPS or loose generator tolerances |

---

## 3. Multi-File Ingestion & Auto-Matching Engine (Verified Against Real Fluke EAP Exports)

Fluke Energy Analyze Plus exports a matched bundle of comma-separated `.txt` files following a consistent naming convention:
```text
<StudyName>_<StartISO>_<EndISO> (SN <Serial>)_<ExportYYMMDD>_<ExportHHMM>_<SUFFIX>.txt
```
*(Example: `Meter.018_20260512T122931_20260512T131728 (SN 67107760)_260512_1329_trend.txt`)*

Key format characteristics verified from real Fluke exports:
- **No metadata preamble**: Row 1 is immediately the comma-separated header row.
- **Metadata in filename**: Study name, start/end timestamps, and Fluke serial number (`SN ...`) are extracted directly from the filename.
- **Timezone-tagged timestamp headers**: e.g., `Start(GMT Standard Time)`, `Stop(GMT Standard Time)`, `Time(GMT Standard Time)` — matched dynamically regardless of local timezone string.
- **Dynamic phase topology**: Unconnected or single/two-phase setups omit unused phase columns (e.g., L1/L2/N without L3) and emit literal `nan` for missing readings. The parser dynamically detects present phases (`L1`, `L2`, `L3`, `N`, `L12`, `L23`, `L31`, `Total`).

### 3.1 Exact Fluke Energy Analyze Plus File Catalog & Auto-Matching
Users can **select multiple `.txt`/`.csv` files** or **drop an entire export folder** onto Power Scout. Stage 1 matches by exact suffix (configurable), and Stage 2 confirms via header signature:

| Filename Suffix | Priority | What It Contains (Plain English) | Key Columns | Target SQLite Table |
| :--- | :---: | :--- | :--- | :--- |
| **`*_trend.txt`** | **Core** | 1-second (or configured period) main timeline of Voltage, Current, Power, PF, Energy, THD, Peak, Crest Factor, DC Offset, K-Factor | `Vrms_L*N_avg/min/max`, `Irms_L*_avg/min/max`, `Frequency_*`, `PowerP/S/N_*`, `PfCapInd_*`, `Vthd_*`, `Ithd_*`, `VCrestFactor_*` | `trend_samples` |
| **`*_event.txt`** | **Core** | Power Quality Events log (`DIP`, `SWELL`, `INTERRUPTION`, `WAVESHAPE`, `RVC`, `RVC_CANCELED`, `TRANSIENT`) with exact timestamps, depth, severity, channel code (`-1---`, `--2--`, `P12--`), and links to waveform/RMS captures | `Start`, `Stop`, `ID`, `order`, `type`, `absolute_value`, `depth`, `severity`, `channel`, `wave_start/end`, `rms_start/end` | `pq_events` |
| **`*_hcycle.txt`** | **Core** | 10 ms half-cycle RMS voltage & current envelopes captured around each PQ event (grouped by `TableIndex`) | `TableIndex`, `Time_Voltage_L*`, `Voltage_L*`, `Current_L*`, `Voltage_N`, `Current_N` | `event_hcycle` |
| **`*_wave.txt`** | **Core** | High-speed (~80 kHz / 12.5 µs) raw AC sine wave oscilloscope captures around each PQ event (grouped by `TableIndex`) | `TableIndex`, `Time`, `Voltage_L1/L2/L3/N`, `Current_L1/L2/L3/N` | `event_waveforms` |
| **`*_pq.txt`** | **Standard** | 10-minute EN 50160 / IEC 61000-4-30 compliance intervals: Flicker (`Pst`/`Plt`), Over/Under Deviation, and full H0–H50 V/I/P harmonics + angles | `PQ_Period`, `FlickerPst_*`, `FlickerPlt_*`, `OverDeviationVoltage_*`, `Vharm_H00..H50_*`, `Iharm_H00..H50_*` | `pq_summary_10m` |
| **`*_pqfreq10s.txt`** | **Standard** | Dedicated 10-second Frequency log used for EN 50160 frequency compliance | `Start`, `Stop`, `FlaggingStatus`, `Frequency_avg` | `freq_10s` |
| **`*_pqharm3s.txt`** | **Extended** | High-resolution 3-second Harmonics (H00–H50) and Total Harmonic Content (`Vthc50`, `Ithc50`) for spotting intermittent distortion bursts | `Vthc50_*`, `Ithc50_*`, `Vharm_H00..H50_*`, `Iharm_H00..H50_*` | `harmonics_3s` |
| **`*_pqsupraharm.txt`** | **Extended** | High-frequency switching noise (2.1 kHz – 30 kHz) from SMPS, LED drivers, VFDs, and inverters — key for buzzing audio / flickering LEDs | `VlowSupraharm_2100Hz..*`, `VhighSupraharm_*..30000Hz` | `supraharmonics` |
| **`*_pqinterharm.txt`** / **`*_pqinterharm3s.txt`** | **Optional** | Interharmonics (frequencies between integer harmonics) — useful for VFD/flicker diagnostics | `Vtih50_*`, `Itih50_*`, `Viharm_H00..H50_*` | `interharmonics` |

### 3.2 Import Preview & Verification Modal
- Displays every queued file: **Filename**, **Auto-Matched Category** (with dropdown override), **Detected Phases** (e.g., `L1, L2, N`), **Date Range**, **Row Count**, and **Import Toggle** (allowing users to skip heavy optional files like `pqinterharm3s` if not needed).
- Supports **incremental import** (drop more files into an already open `.pscout` project) and automatically extracts study name + serial number into `project_meta`.

---

## 4. SQLite Backend & `.pscout` Project File Architecture

### 4.1 `.pscout` = Self-Contained SQLite Database
Rather than inventing a custom binary or bloated JSON format, **every `.pscout` file is a standard SQLite 3 database** (`sqlite3` package, matching `syslog-server` and `Net-Bench`):
- **Instant Open**: Opening a 200 MB `.pscout` file takes milliseconds — no CSV re-parsing and minimal RAM usage.
- **Working Copy + Atomic Save**: Active sessions operate on a working SQLite DB in WAL mode; **Save** / **Save As** runs `VACUUM INTO` (or WAL checkpoint + copy) to produce a single, clean, portable `.pscout` file.
- **App-Level Settings DB** (`~/.local/share/PowerScout/app_settings.db` / `%LOCALAPPDATA%\PowerScout\`): Stores recent `.pscout` file paths, custom filename matching rules, and user-defined threshold presets.

### 4.2 Core `.pscout` Schema
```sql
-- Project & Site Metadata
CREATE TABLE project_meta (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
); -- site_name, study_name, serial_number, present_phases_json, standard_profile, nominal_v_ln, nominal_hz, notes, schema_version

-- Audit trail of imported Fluke .txt/.csv files
CREATE TABLE imported_files (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  filename TEXT NOT NULL,
  dataset_type TEXT NOT NULL,
  imported_at_ms INTEGER NOT NULL,
  start_time_ms INTEGER,
  end_time_ms INTEGER,
  row_count INTEGER NOT NULL
);

-- Core 1s/interval Trend data from *_trend.txt (V, I, Power, PF, THD, Peak, Crest, DC, K-Factor)
CREATE TABLE trend_samples (
  timestamp_ms INTEGER PRIMARY KEY,
  period_s INTEGER,
  flagging_status TEXT,
  v_l1_avg REAL, v_l1_min REAL, v_l1_max REAL,
  v_l2_avg REAL, v_l2_min REAL, v_l2_max REAL,
  v_l3_avg REAL, v_l3_min REAL, v_l3_max REAL,
  v_n_avg REAL,  v_n_min REAL,  v_n_max REAL,
  i_l1_avg REAL, i_l1_min REAL, i_l1_max REAL,
  i_l2_avg REAL, i_l2_min REAL, i_l2_max REAL,
  i_l3_avg REAL, i_l3_min REAL, i_l3_max REAL,
  i_n_avg REAL,  i_n_min REAL,  i_n_max REAL,
  freq_avg REAL, freq_min REAL, freq_max REAL,
  p_total_w REAL, s_total_va REAL, q_total_var REAL,
  pf_total REAL, dpf_total REAL,
  vthd_l1 REAL, vthd_l2 REAL, vthd_l3 REAL,
  ithd_l1 REAL, ithd_l2 REAL, ithd_l3 REAL,
  v_crest_l1 REAL, v_crest_l2 REAL, v_crest_l3 REAL,
  i_crest_l1 REAL, i_crest_l2 REAL, i_crest_l3 REAL,
  v_dc_l1 REAL, v_dc_l2 REAL, v_dc_l3 REAL,
  k_factor_l1 REAL, k_factor_l2 REAL, k_factor_l3 REAL
);

-- PQ Events from *_event.txt (microsecond precision, linked to waveform & half-cycle captures)
CREATE TABLE pq_events (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  fluke_id INTEGER,
  order_code TEXT,                 -- e.g. '1.1', '1.1.1', 'RVC.1'
  start_us INTEGER NOT NULL,
  stop_us INTEGER NOT NULL,
  duration_ms REAL,
  event_type TEXT NOT NULL,        -- DIP, SWELL, INTERRUPTION, WAVESHAPE, RVC, RVC_CANCELED, TRANSIENT
  channel_code TEXT,               -- Raw Fluke code: '-1---', '--2--', 'P12--'
  phases_label TEXT,               -- Human-friendly: 'L1', 'L2', 'L1 + L2 (Polyphase)'
  absolute_value REAL,
  depth REAL,
  severity TEXT NOT NULL,          -- LOW, MEDIUM, HIGH, NOT_SPECIFIED
  wave_start_us INTEGER,
  wave_end_us INTEGER,
  rms_start_us INTEGER,
  rms_end_us INTEGER
);
CREATE INDEX idx_pq_events_start ON pq_events(start_us);

-- 10ms Half-Cycle RMS Event Envelopes from *_hcycle.txt
CREATE TABLE event_hcycle (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  table_index INTEGER NOT NULL,
  timestamp_us INTEGER NOT NULL,
  v_l1 REAL, v_l2 REAL, v_l3 REAL, v_n REAL,
  i_l1 REAL, i_l2 REAL, i_l3 REAL, i_n REAL
);
CREATE INDEX idx_event_hcycle_time ON event_hcycle(timestamp_us);

-- High-Speed (~80 kHz) Raw AC Sine Wave Event Captures from *_wave.txt
CREATE TABLE event_waveforms (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  table_index INTEGER NOT NULL,
  timestamp_us INTEGER NOT NULL,
  v_l1 REAL, v_l2 REAL, v_l3 REAL, v_n REAL,
  i_l1 REAL, i_l2 REAL, i_l3 REAL, i_n REAL
);
CREATE INDEX idx_event_waveforms_time ON event_waveforms(timestamp_us);

-- 10-Second Frequency from *_pqfreq10s.txt
CREATE TABLE freq_10s (
  timestamp_ms INTEGER PRIMARY KEY,
  flagging_status TEXT,
  freq_avg REAL
);

-- 10-Minute PQ Compliance Summary from *_pq.txt (Flicker Pst/Plt, Deviations, H0-H50 JSON)
CREATE TABLE pq_summary_10m (
  timestamp_ms INTEGER PRIMARY KEY,
  flagging_status TEXT,
  pst_l1 REAL, pst_l2 REAL, pst_l3 REAL,
  plt_l1 REAL, plt_l2 REAL, plt_l3 REAL,
  over_dev_l1 REAL, over_dev_l2 REAL, over_dev_l3 REAL,
  under_dev_l1 REAL, under_dev_l2 REAL, under_dev_l3 REAL,
  harmonics_json TEXT              -- Compact H0..H50 V/I/P spectrum
);

-- 3-Second Harmonics from *_pqharm3s.txt (stored compactly as JSON spectra per 3s bucket)
CREATE TABLE harmonics_3s (
  timestamp_ms INTEGER PRIMARY KEY,
  vthc_l1 REAL, vthc_l2 REAL, vthc_l3 REAL,
  ithc_l1 REAL, ithc_l2 REAL, ithc_l3 REAL,
  v_spectrum_json TEXT,
  i_spectrum_json TEXT
);

-- Supraharmonics (2.1 kHz - 30 kHz high-frequency switching noise) from *_pqsupraharm.txt
CREATE TABLE supraharmonics (
  timestamp_ms INTEGER PRIMARY KEY,
  v_bands_json TEXT,
  i_bands_json TEXT
);

-- Auto-generated Plain-English Findings & User Bookmarks
CREATE TABLE findings (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  timestamp_ms INTEGER NOT NULL,
  end_time_ms INTEGER,
  category TEXT NOT NULL,
  severity TEXT NOT NULL,
  headline TEXT NOT NULL,
  what_happened TEXT NOT NULL,
  equipment_impact TEXT NOT NULL,
  what_to_check TEXT NOT NULL
);

CREATE TABLE annotations (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  timestamp_ms INTEGER NOT NULL,
  title TEXT NOT NULL,
  notes TEXT,
  color_hex TEXT
);
```

### 4.3 Fast Zoom Downsampling Query
When the user zooms to `[startMs, endMs]` across a chart width of `W` pixels, we compute `bucketMs = max(1, (endMs - startMs) / 1000)` and run a single indexed SQLite `GROUP BY (timestamp_ms / bucketMs)` query returning `MIN`, `AVG`, and `MAX` per bucket. Even on 500,000+ rows, queries complete in `< 20 ms` and never hide brief spikes!

---

## 5. Plain-English Power Quality Triage & Explainer Engine

### 5.1 Automated Anomaly Rules (Standard-Aware)
Every imported dataset is scanned against the active standard profile (EN 50160 or ANSI C84.1 / IEEE 519) to generate human-readable findings:

| Severity | Condition | Plain-English Headline | Likely Equipment Impact | What to Check |
| :---: | :--- | :--- | :--- | :--- |
| **CRITICAL** | Voltage Dip `< 90%` nominal (or Interruption `< 10%`) | `Voltage Dip on L2 (198.4 V / -13.7% for 420 ms)` | Audio/lighting consoles, servers, or control gear may reboot or drop out; contactors may chatter. | Check if a large load (HVAC, motor, dimmer rack) started at the same second; inspect upstream feeder/breaker connections. |
| **CRITICAL** | Voltage Swell `> 110%` nominal | `Voltage Swell on L1 (258.2 V / +12.3%)` | Over-voltage PSU trips, blown MOV surge protectors, shortened lamp/LED driver life. | Check for sudden large load shedding or a **loose/high-resistance neutral** on a 3-phase supply. |
| **CRITICAL** | Neutral-to-Earth (`V_N-PE`) `> 5 V` (Warn `> 3 V`) | `Elevated Neutral-to-Ground Voltage (6.8 V)` | Audio hum/buzz, erratic digital comms, sensitive PLC/console resets, safety hazard. | Inspect neutral bonding, loose neutral lugs in distro/panel, or overloaded neutral conductor. |
| **WARNING** | Neutral Current `> 100%` of highest phase current (or elevated on balanced load) | `High Neutral Current (84 A vs 72 A L1–L3 avg)` | Overheating neutral wires/connectors; common with LED walls, dimmers, and SMPS power supplies. | Check 3rd/9th/15th (triplen) harmonics on the Harmonics tab; verify neutral conductor sizing. |
| **WARNING** | Voltage Unbalance `> 2.0%` (Crit `> 3.0%`) | `3-Phase Voltage Unbalance (2.8%)` | 3-phase motors/chillers run hot; uneven load stresses generator AVR. | Rebalance single-phase loads across L1, L2, and L3; check for high-resistance phase termination. |
| **WARNING** | `THD-V > 8%` (EN 50160) or `> 5%` (IEEE 519) | `High Voltage Distortion — THD-V 9.4% on L1` | Transformer/UPS overheating, nuisance breaker trips, flickering LEDs, noisy audio. | Identify non-linear loads (VFDs, dimmers, large LED/SMPS racks) on that circuit or generator. |
| **WARNING** | Power Factor `< 0.85` under significant load | `Low Power Factor (0.71 PF)` | Wasted feeder/generator kVA capacity, higher current draw and cable heating than kW suggests. | Check inductive loads (motors/ballasts) or heavily distorted SMPS loads (compare PF vs. DPF). |
| **WARNING** | Frequency outside `±1%` (50 Hz) or `±0.5 Hz` (60 Hz) | `Frequency Drift (49.1 Hz)` | UPS switching to battery, generator instability, synchronous clock/motor issues. | Inspect generator governor/fuel delivery or upstream utility instability. |

### 5.2 "Check an Incident Time" Correlation Workflow
- A prominent **"Investigate Time"** control in the toolbar lets the user type or pick the exact time equipment acted up (e.g., `14:22` or `Yesterday 21:15`).
- Power Scout drops a highlighted **Incident Marker** on the timeline, zooms to a ±5 minute window (expandable to ±15m / ±1h), and shows an **Incident Summary Card** answering: *"3 anomalies found within 5 minutes of 14:22"* — or *"Power was clean and within EN 50160 limits during this window (power is unlikely to be the root cause)."*

### 5.3 Built-in Plain-English Metric Explainer
Clicking the `(?)` icon next to any metric or table column opens a concise, technician-friendly explainer card showing:
- **What it measures** in plain language (e.g., *kW = real work done, kVA = total capacity your breaker/generator must supply*).
- **What "Normal" looks like** for the currently selected standard.
- **What bad values usually mean** in commercial/event environments.

---

## 6. Interactive Visualization & Timeline Engine

All primary charts are custom-rendered using Flutter `CustomPainter` (reading `AppTheme` dynamic tokens inside `paint()` and checking `AppTheme.isDark` in `shouldRepaint()`):

1. **Synchronized Multi-Track Timeline**:
   - Stack 1–4 tracks simultaneously (e.g., **Voltage L1/L2/L3/N-PE**, **Current L1/L2/L3/N**, **Power kW/kVA & PF**, **THD-V / Frequency**).
   - **Min/Avg/Max Envelope**: Solid line for `Avg` + translucent shaded band between `Min` and `Max` so brief spikes are never averaged away.
   - **Tolerance Band Overlay**: Optional toggle to shade the Green (Normal), Amber (Warning), and Red (Out-of-Spec) bands directly behind the waveform.
   - **Event & Annotation Pins**: Vertical markers along the top axis; clicking jumps and opens details in the bottom inspector.
   - **Controls**: Mouse-wheel zoom (centered on cursor), click-drag to zoom box, double-click to reset zoom, and a **Full-Recording Minimap Scrubber** at the bottom with draggable start/end handles.
2. **Secondary Visualizers**:
   - **Harmonics Spectrum View**: Interactive bar chart of H1–H50 per phase with IEEE 519 / EN 50160 limit overlay and Triplen (3rd, 9th, 15th) highlighting.
   - **CBEMA / ITIC Tolerance Curve**: Plots every detected Voltage Dip, Swell, and Interruption by **Duration (ms)** vs. **% Nominal Voltage** against the ITIC equipment survival curve — instantly showing whether a disturbance was severe enough to crash IT/AV gear.

---

## 7. 5-Tier Desktop UI Architecture (Scout Suite Standard)

Strictly follows [UI_AND_DESIGN_PRINCIPLES.md](file:///home/tom-code/projects/flutter/UI_AND_DESIGN_PRINCIPLES.md) and [TOP_BAR_STANDARDIZATION_SPEC.md](file:///home/tom-code/projects/flutter/TOP_BAR_STANDARDIZATION_SPEC.md):
- **Flutter 3.47+ & `package:material_ui/material_ui.dart`** (zero `package:flutter/material.dart` imports).
- **Synchronized Dark & Light Mode** via `SharedDeviceDatabase.instance.onDatabaseChanged` (`network_suite_shared`).
- **Monospace typography** for all timestamps, voltages, currents, percentages, and file paths.

```
┌────────────────────────────────────────────────────────────────────────────┐
│ 1. TOP CONTROL BAR (52px)                                                  │
│ [⚡ POWER SCOUT] [Site/Project & Standard ▼] [Import CSVs] [Open] [Save]   │
│                                              [Load Demo] [?] [Clear][Export]│
├────────────────────────────────────────────────────────────────────────────┤
│ 2. GLOBAL POWER HEALTH BANNER (Conditional)                                │
│ 🟡 2 WARNINGS • 1 CRITICAL EVENT — Voltage Dip on L2 at 14:22:08 (Jump →) │
├────────────────────────────────────────────────────────────────────────────┤
│ 3. VIEW, PHASE & INCIDENT TOOLBAR (44px)                                   │
│ [Overview|Timeline|Events|Tables|Harmonics] [L1][L2][L3][N] [🔍 Check Time]│
├────────────────────────────────────────────────────────────────────────────┤
│ 4. PRIMARY WORKSPACE (Expanded)                                            │
│  - Overview: Health Scorecard + Plain-English Findings + ITIC Plot         │
│  - Timeline: Stacked Zoomable Charts + Linked Crosshair + Minimap Scrubber │
│  - Events: Filterable Findings & PQ Events List (click to jump)            │
│  - Tables: Virtualized High-Density Data Grid (paginated from SQLite)      │
│  - Harmonics: H1–H50 Spectrum + Triplen / Neutral Analysis                 │
├────────────────────────────────────────────────────────────────────────────┤
│ 5. COLLAPSIBLE BOTTOM INSPECTOR (240px) & STATUS BAR                       │
│ Tabs: [CURSOR READOUT] [PLAIN-ENGLISH EXPLAINER] [NEARBY EVENTS] [PROJECT] │
│ Status: [Project.pscout | 142,800 samples | EN 50160 (230V/50Hz) | Saved]  │
└────────────────────────────────────────────────────────────────────────────┘
```

---

## 8. Architecture, Dependencies & Folder Structure

### 8.1 Key Dependencies (`pubspec.yaml`)
- `material_ui: ^1.11.0`
- `provider: ^6.1.5+1`
- `sqlite3: ^3.7.1`
- `csv: ^8.0.0`
- `file_picker: ^13.1.0`
- `path: ^1.9.1`, `path_provider: ^2.1.6`, `intl: ^0.20.3`
- `network_suite_shared` (Git `ref: v1.2.0` for synchronized Dark/Light theming)

### 8.2 Proposed Folder Structure (MVVM)
```text
lib/
├── core/
│   ├── standards/
│   │   ├── electrical_standard.dart          # EN 50160, ANSI C84.1 / IEEE 519, Custom
│   │   └── metric_glossary.dart              # Plain-English metric explanations
│   └── theme/app_theme.dart                  # Dynamic Dark & Light Mode tokens
├── data/
│   ├── database/
│   │   ├── pscout_database.dart              # .pscout SQLite schema, WAL, VACUUM INTO, bucket queries
│   │   └── app_settings_database.dart        # Recent projects & custom filename rules
│   ├── repositories/
│   │   └── project_repository.dart           # Coordinates active .pscout DB & in-memory window cache
│   └── services/
│       ├── import/
│       │   ├── csv_classifier.dart           # Filename regex + header signature matcher
│       │   ├── fluke_csv_parser.dart         # Resilient streaming parser for Fluke EAP CSVs
│       │   └── column_mapper.dart            # Canonical field mapping for Fluke 173x/174x/177x
│       ├── analysis/
│       │   ├── power_triage_engine.dart      # Standard-aware anomaly & plain-English rules
│       │   └── incident_correlator.dart      # ±Window search around a user-supplied symptom time
│       ├── demo_study_generator.dart         # Realistic 24h 3-phase venue study with planted faults
│       └── report_export_service.dart        # Markdown / CSV / HTML troubleshooting report
├── domain/models/
│   ├── project_meta.dart
│   ├── trend_bucket.dart
│   ├── pq_event.dart
│   ├── power_finding.dart
│   ├── import_file_preview.dart
│   └── timeline_annotation.dart
└── ui/
    ├── view_models/power_scout_view_model.dart
    └── views/
        ├── main_screen.dart
        └── widgets/
            ├── top_control_bar.dart
            ├── health_scorecard_view.dart
            ├── timeline/
            │   ├── synced_timeline_view.dart
            │   ├── track_chart_painter.dart   # 60fps CustomPainter with Min/Avg/Max & tolerance bands
            │   └── minimap_scrubber.dart
            ├── itic_curve_widget.dart
            ├── harmonics_spectrum_view.dart
            ├── virtualized_data_table.dart
            ├── import_preview_dialog.dart
            ├── bottom_inspector_panel.dart
            └── guided_tour_overlay.dart
```

### 8.3 Security & Defensive Fuzz Testing
Following `UI_AND_DESIGN_PRINCIPLES.md`, `test/security_and_fuzz_test.dart` will verify that malformed CSVs (truncated rows, missing headers, mixed delimiters, garbage UTF-8 bytes, `NaN`/`Inf` values, massive fields, corrupted `.pscout` SQLite files) fail gracefully with user-friendly messages and zero unhandled exceptions.

---

## 9. Phased Implementation Roadmap

1. **Phase 1 — App Shell, Theme, SQLite `.pscout` Engine & Demo Study**:
   - Scaffold Flutter desktop app (`material_ui`, `network_suite_shared` theme sync, 5-tier layout, `WidgetsBindingObserver.didRequestAppExit` clean DB close).
   - Build `PscoutDatabase` (`.pscout` Open / Save / Save As + min/avg/max bucket queries).
   - Build `DemoStudyGenerator` (24-hour 3-phase commercial/event venue study with realistic dip, neutral spike, and harmonic event) so charts and triage work immediately.
2. **Phase 2 — High-Performance Synchronized Timeline & Scrubber**:
   - Implement `TrackChartPainter`, linked crosshairs, mouse-wheel/drag zoom, tolerance band overlays, event pins, and the minimap scrubber.
   - Add the **Check an Incident Time** correlation tool and Bottom Inspector (`Cursor Readout`, `Explainer`, `Nearby Events`, `Project`).
3. **Phase 3 — Fluke Energy Analyze Plus Multi-CSV Importer**:
   - Implement `CsvClassifier` (filename matching + header inspection), `FlukeCsvParser`, and `ImportPreviewDialog`.
   - Validate and tune against real exported Fluke 173x/174x/177x CSV samples.
4. **Phase 4 — Plain-English Triage Engine, Overview Dashboard, ITIC Curve & Harmonics**:
   - Implement EN 50160 & ANSI C84.1 / IEEE 519 rule evaluation, Health Scorecard, CBEMA/ITIC tolerance plot, H1–H50 Harmonics view, and virtualized Data Tables.
5. **Phase 5 — Annotations, Report Export, User Manual & Hardening**:
   - Add user timeline bookmarks/notes, Markdown/CSV/HTML troubleshooting report export, built-in `?` User Manual + Guided Demo Walkthrough, and `security_and_fuzz_test.dart`.
