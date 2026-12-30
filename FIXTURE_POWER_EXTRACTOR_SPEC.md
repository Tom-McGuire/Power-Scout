# Feature Specification: Power Scout — Fixture Profile Extractor & Library Sync

**Target Application:** Power Scout (CSV Power Log Analyzer)  
**Shared Dependency:** `network_suite_shared` (`SharedFixturePowerDatabase` — `Tom-McGuire/network-suite-shared#4`)  
**Feature Module:** Fixture Electrical Fingerprinting, SQLite Sync (`fixture_power.db`), & `.fixture.json` / `.fixturepack.json` Interchange  
**Downstream Consumers:** Circuit Scout, Network Suite Launcher, Community Fixture Repository

---

## 1. Overview & Motivation
**Power Scout** ingests and visualizes time-series electrical logs from power quality analyzers (such as the Fluke 1777 / Energy Analyze Plus). The **Fixture Profile Extractor** converts steady-state PQ CSV logs and triggered inrush CSV logs—captured either together or on completely separate dates and locations—into normalized fixture profiles stored directly in the local shared SQLite database (`fixture_power.db` via `SharedFixturePowerDatabase`) and exportable as portable `.fixture.json` / `.fixturepack.json` files.

---

## 2. Independent Capture & Merge Workflows

### 2.1 Workflow A: Extract Steady-State Harmonics & Load States
1. User opens a Fluke PQ Trend CSV (`V1`, `I1`, `IN`, `W`, `VA`, `PF`, `V1_THD`, `I1_H3..H25`) and clicks **"Extract Fixture Profile"**.
2. **Auto-Plateau Detection (with Manual Drag Override):**
   * Analyzes the Active Power (`P Total [W]`) time-series using a rolling variance filter (`duration >= 15s`, `std_dev < 3%`) to segment `Standby (Idle)`, `50% Mid Load`, and `100% Full Load`.
   * Displays shaded selection bands on the timeline so the user can drag-adjust start/end handles or right-click to assign states manually.
3. **Multi-Fixture Quantity Normalization:**
   * User enters **`Fixture Quantity (N)`** (`default = 1`, `min = 1`, `max = 64`).
   * **Divided by `N`:** Active Power (`W`), Apparent Power (`VA`), Reactive Power (`var`), RMS Current (`I_RMS`), Peak Current (`I_peak`).
   * **Preserved Unchanged:** Nominal Voltage (`V`), Power Factor (`PF`), Displacement PF (`DPF`), Crest Factor (`CF`), `THD_I%`, and Harmonic Percentages (`H3%`–`H25%`).
4. **Statistical Aggregation & Neutral Factor ($k_N$):**
   * Computes 95th-percentile (`P95`) values across each plateau to guard against brief fan spin-ups.
   * Pre-calculates the **3-Phase Balanced Neutral Multiplier ($k_N$)** from triplen harmonics ($H_3, H_9, H_{15}$):
     $$k_N = 3 \times \frac{\sqrt{I_{H3}^2 + I_{H9}^2 + I_{H15}^2}}{I_{\text{RMS}}}$$
5. **Supply Context & Voltage Band Auto-Classification:**
   * Automatically classifies `voltage_band` from mean `V1_RMS` using the shared `VoltageBand` rules in `network_suite_shared`:
     * **`110-120V`** (`100 V – 132 V`, ID suffix `-120v`)
     * **`230-240V`** (`207 V – 253 V`, ID suffix `-230v`)
     * **`277V`** (`254 V – 305 V`, ID suffix `-277v`)
   * Retains exact mean `measured_voltage_v` and `V1_THD%` inside `supply_context`, alongside `fixture_quantity_averaged`, UTC `recorded_at` (`toUtc().toIso8601String()`), and user-entered `location`, `tags`, and `notes`.

### 2.2 Workflow B: Extract Inrush Telemetry, 50 ms Envelope & Merge Later
1. User opens a Fluke 1777 Inrush CSV (`80 kS/s` waveform and/or `10 ms` half-cycle RMS export).
2. **Inrush Metrics Computed (Normalized by `N`):**
   * **`i_peak_a`:** Maximum instantaneous peak current ($|i(t)|_{\max} / N$).
   * **`i_rms_half_cycle_a`:** Maximum 10 ms (50 Hz) / 8.33 ms (60 Hz) half-cycle RMS current divided by `N`.
   * **`pulse_width_t50_ms`:** Duration (in ms) that the instantaneous envelope stays above $0.5 \times I_{\text{peak}}$.
   * **`i2t_100ms_a2s`:** Integrated let-through energy $\sum i(t)^2 \Delta t$ over the first 100 ms.
   * **`envelope_50ms_a` (Optional 50-Point Waveform Envelope):** Downsamples the `80 kS/s` instantaneous waveform into **50 peak-absolute values at `1 ms` intervals** (`0 ms` to `49 ms`, normalized by `N`). Takes `< 500 bytes` per fixture while preserving multi-stage PSU turn-on humps (such as PFC boost stages engaging 15–25 ms after initial DC bus charging) for accurate time-domain plotting in **Circuit Scout**.
3. **Target Destination Selection & Cross-Voltage Merge Guard:**
   * **Save as New Partial Profile:** Writes via `SharedFixturePowerDatabase` with band-scoped ID (`-120v` / `-230v` / `-277v`), `voltage_band`, `states = null`, and populated `inrush` block.
   * **Same-Band Merging:** Allows steady-state harmonic logs and cold-start inrush captures taken anywhere within the same `voltage_band` window (e.g., a `232 V` workshop bench test and a `241 V` site distro test, both `230-240V`) to merge cleanly into a single profile—attaching the `inrush` block with its independent `supply_context` (`recorded_at` in UTC, exact `measured_voltage_v`, `source_impedance_zs_ohm`, `cold_start_verified`, `fixture_quantity_averaged`, `location`) inside a single `BEGIN IMMEDIATE` transaction without disturbing `fixture_states`.
   * **Cross-Voltage Merge Guard:** Blocks merging if the user attempts to attach a `110-120V` capture to a `230-240V` profile (or vice versa, or `277V`), prompting instead to save it as a separate band-scoped voltage variant (e.g. `...-120v` vs. `...-230v`).

---

## 3. Canonical `.fixture.json` & `.fixturepack.json` Interchange Schema (`schema_version: "1.2"`)

### Single Fixture (`.fixture.json`)
```json
{
  "schema_version": "1.2",
  "fixture": {
    "id": "etc-colorsource-spot-v-rgbil-230v",
    "manufacturer": "ETC",
    "model": "ColorSource Spot V",
    "mode": "Full White (RGBIL)",
    "category": "LED Profile",
    "voltage_band": "230-240V",
    "nominal_voltage_v": 230,
    "nominal_frequency_hz": 50,
    "tags": ["foh", "led", "theatre"]
  },
  "states": {
    "supply_context": {
      "recorded_at": "2026-12-06T14:20:00Z",
      "location": "Workshop Bench 1",
      "logger": "Fluke 1777",
      "measured_voltage_v": 234.2,
      "background_thd_v_percent": 1.8,
      "fixture_quantity_averaged": 1
    },
    "standby": {
      "active_power_w": 14.2,
      "apparent_power_va": 31.5,
      "reactive_power_var": 28.1,
      "current_rms_a": 0.14,
      "power_factor": 0.45,
      "displacement_pf": 0.91,
      "crest_factor": 2.45,
      "thd_i_percent": 68.0,
      "harmonics_i_percent": { "h3": 54.0, "h5": 31.2, "h7": 18.5, "h9": 11.0 }
    },
    "mid_load": {
      "active_power_w": 92.4,
      "apparent_power_va": 101.5,
      "current_rms_a": 0.43,
      "power_factor": 0.91,
      "thd_i_percent": 26.5,
      "harmonics_i_percent": { "h3": 21.0, "h5": 11.4, "h7": 6.2, "h9": 3.1 }
    },
    "full_load": {
      "active_power_w": 178.5,
      "apparent_power_va": 186.0,
      "reactive_power_var": 52.3,
      "current_rms_a": 0.81,
      "power_factor": 0.96,
      "displacement_pf": 0.99,
      "crest_factor": 1.62,
      "thd_i_percent": 18.4,
      "neutral_factor_kn": 0.44,
      "harmonics_i_percent": { "h3": 14.2, "h5": 8.1, "h7": 4.5, "h9": 2.3, "h11": 1.4, "h13": 0.9, "h15": 0.6 }
    }
  },
  "inrush": {
    "supply_context": {
      "recorded_at": "2026-12-10T09:15:00Z",
      "location": "Main Dimmer Room 63A Distro",
      "logger": "Fluke 1777",
      "measured_voltage_v": 238.5,
      "source_impedance_zs_ohm": 0.14,
      "cold_start_verified": true,
      "fixture_quantity_averaged": 1
    },
    "i_peak_a": 38.6,
    "i_rms_half_cycle_a": 19.4,
    "pulse_width_t50_ms": 1.15,
    "i2t_100ms_a2s": 1.48,
    "envelope_50ms_a": [
      38.6, 24.1, 11.8, 5.4, 2.9, 1.8, 1.4, 1.2, 1.1, 1.0,
      4.2, 6.8, 5.9, 4.1, 2.7, 1.9, 1.5, 1.2, 1.0, 0.9,
      0.9, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8,
      0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8,
      0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8
    ]
  }
}
```

### Multi-Fixture Bundle (`.fixturepack.json`)
```json
{
  "schema_version": "1.2",
  "pack_name": "Main Stage Rig 2026",
  "exported_at": "2026-12-10T10:00:00Z",
  "fixtures": [
    { "fixture": { "...": "..." }, "states": { "...": "..." }, "inrush": { "...": "..." } }
  ]
}
```

---

## 4. Library Sync & Sharing Workflows (`network_suite_shared`)
1. **Direct Local SQLite Sync (`SharedFixturePowerDatabase`):**
   * Resolves `fixture_power.db` automatically inside `SharedDeviceDatabase.getDefaultDirectoryPath()` (`%LOCALAPPDATA%\NetworkSuite\fixture_power.db`, `~/Library/Application Support/NetworkSuite/fixture_power.db`, or `$XDG_DATA_HOME/NetworkSuite/fixture_power.db`).
   * Saving or merging a profile commits inside `BEGIN IMMEDIATE` using `ON CONFLICT(id) DO UPDATE` (preserving child telemetry blocks) and automatically triggers `PRAGMA data_version` detection in **Circuit Scout** and **Launcher**.
   * All timestamps are stored in UTC; display timestamps in Power Scout UI using `.toLocal()`.
2. **External Sharing (`.fixture.json` & `.fixturepack.json`):**
   * Export individual fixtures (`<Manufacturer>_<Model>.fixture.json`) or multi-fixture rig bundles (`.fixturepack.json`) using the shared serializer in `network_suite_shared`.
   * Importing external files calls `SharedFixturePowerDatabase.analyzeImport(...)` first to preview new fixtures, auto-fillable missing blocks, and conflicts (`Merge Missing Blocks`, `Overwrite`, `Keep Local`, or `Import as Variant`).
