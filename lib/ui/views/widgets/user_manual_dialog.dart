import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';

/// Built-in '?' User Manual Dialog following the Scout Suite documentation standard.
class UserManualDialog extends StatefulWidget {
  const UserManualDialog({super.key});

  @override
  State<UserManualDialog> createState() => _UserManualDialogState();
}

class _UserManualDialogState extends State<UserManualDialog> {
  int _section = 0;

  static const _sections = [
    ('Quick Start', Icons.rocket_launch_outlined),
    ('Troubleshooting Guide', Icons.troubleshoot),
    ('Fluke File Reference', Icons.description_outlined),
    ('Timeline & Shortcuts', Icons.timeline),
    ('Standards (EN / ANSI)', Icons.verified_user_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppTheme.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: AppTheme.border),
      ),
      child: SizedBox(
        width: 860,
        height: 540,
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                border: Border(bottom: BorderSide(color: AppTheme.border)),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(10)),
              ),
              child: Row(
                children: [
                  Icon(Icons.menu_book_outlined,
                      size: 20, color: AppTheme.accent),
                  const SizedBox(width: 10),
                  Text(
                    'POWER SCOUT — USER MANUAL & FIELD GUIDE',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.7,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: Icon(Icons.close, color: AppTheme.textSecondary),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // Body
            Expanded(
              child: Row(
                children: [
                  // Sidebar
                  Container(
                    width: 210,
                    color: AppTheme.surfaceHigh,
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      itemCount: _sections.length,
                      itemBuilder: (_, i) {
                        final (title, icon) = _sections[i];
                        final sel = _section == i;
                        return InkWell(
                          onTap: () => setState(() => _section = i),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            color: sel
                                ? AppTheme.accent.withValues(alpha: 0.16)
                                : Colors.transparent,
                            child: Row(
                              children: [
                                Icon(
                                  icon,
                                  size: 16,
                                  color: sel
                                      ? AppTheme.accent
                                      : AppTheme.textSecondary,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    title,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: sel
                                          ? FontWeight.bold
                                          : FontWeight.normal,
                                      color: sel
                                          ? AppTheme.textPrimary
                                          : AppTheme.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  VerticalDivider(width: 1, color: AppTheme.border),

                  // Content
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: _buildSectionContent(_section),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionContent(int idx) {
    switch (idx) {
      case 0:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _h1('Getting Started with Fluke Energy Analyze Plus'),
            _p('Power Scout imports the exported `.txt` / `.csv` bundle from Fluke 173x, 174x, and 177x loggers and converts them into a single, fast `.pscout` SQLite project file.'),
            _h2('1. Export from Fluke Software'),
            _bullet('Open your logged study in Fluke Energy Analyze Plus and export Trend, Events, Half-Cycle RMS, Waveforms, and Harmonics as text/CSV files into one folder.'),
            _h2('2. Import into Power Scout'),
            _bullet('Click Folder (recommended) to auto-classify every file in your export folder, or Import Files to pick specific files.'),
            _bullet('Review the auto-matched file categories in the Import Preview modal and click Import.'),
            _h2('3. Save as a Portable .pscout File'),
            _bullet('Click Save to bundle all imported data, findings, and timeline notes into a single `.pscout` SQLite file. Reopening it later takes milliseconds with zero CSV re-parsing.'),
          ],
        );
      case 1:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _h1('Investigating Equipment Issues'),
            _p('Use Power Scout to answer: "Could electrical power have caused my equipment to reboot, hum, trip, or glitch?"'),
            _h2('Step 1: Check the Overview & ITIC Curve'),
            _bullet('Look at the ITIC / CBEMA Equipment Survival Curve on the Overview tab. Any dot in the Amber (Reboot Risk) or Red (Damage Risk) zone indicates a disturbance severe enough to drop IT/AV/control gear.'),
            _h2('Step 2: Use "Check Incident Time"'),
            _bullet('Click Check Incident Time in the toolbar and enter the time the equipment acted up (e.g., 14:22:00). Power Scout zooms to a ±5 minute window and gives a plain-English verdict.'),
            _h2('Step 3: Inspect the Raw 80 kHz Waveform'),
            _bullet('Click any red/amber event pin on the Timeline, any dot on the ITIC curve, or the Oscilloscope button on the Events tab to view the actual AC sine wave and 10 ms RMS envelope.'),
            _h2('Step 4: Check Harmonics & Supraharmonics'),
            _bullet('If audio gear is buzzing, LEDs are flickering, or neutral cables are hot, open the Harmonics tab to check Triplen harmonics (3rd/9th/15th) and 2–30 kHz switching noise.'),
          ],
        );
      case 2:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _h1('Fluke Energy Analyze Plus File Guide'),
            _bullet('*_trend.txt — Core 1-second timeline of Voltage, Current, Power, PF, Frequency, THD, Crest Factor, and DC offset.'),
            _bullet('*_event.txt — Power Quality Events log (DIP, SWELL, INTERRUPTION, WAVESHAPE, RVC) with exact timestamps and pointers to waveforms.'),
            _bullet('*_wave.txt — Raw ~80 kHz AC sine wave captures around each PQ event (powers the Oscilloscope popup).'),
            _bullet('*_hcycle.txt — 10 ms half-cycle RMS voltage & current envelopes around each PQ event.'),
            _bullet('*_pq.txt — 10-minute EN 50160 compliance intervals (Flicker Pst/Plt, Over/Under Deviation).'),
            _bullet('*_pqfreq10s.txt — Dedicated 10-second frequency log for EN 50160 compliance.'),
            _bullet('*_pqharm3s.txt — 3-second H1–H50 Voltage & Current harmonic spectra.'),
            _bullet('*_pqsupraharm.txt — 2.1 kHz – 30 kHz high-frequency switching noise from SMPS, LED drivers, and VFDs.'),
          ],
        );
      case 3:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _h1('Interactive Timeline & Chart Controls'),
            _bullet('Mouse Wheel: Zoom in/out centered directly on your cursor position.'),
            _bullet('Click & Drag on Chart: Draw a selection box to zoom straight into that time range.'),
            _bullet('Double-Click Chart: Reset zoom back to the full recording.'),
            _bullet('Minimap Scrubber (Bottom): Drag the highlighted window to pan, drag left/right blue handles to resize, or click anywhere to jump.'),
            _bullet('Min/Max Band Chip: Toggles the shaded Min–Max spike halo around the solid Avg line.'),
            _bullet('Normal Bands Chip: Toggles the green safe-zone shading and red standard limit lines.'),
            _bullet('+ Add Note: Drops a persistent timestamp bookmark saved inside your `.pscout` project file.'),
          ],
        );
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _h1('Supported Electrical Standards'),
            _p('Switch standards anytime in the top bar — Power Scout immediately recalculates all tolerance bands, ITIC percentages, and plain-English findings.'),
            _h2('EN 50160 (UK / EU / AU — 230V / 400V 50Hz)'),
            _bullet('Voltage: 230 V ±10% (207–253 V) • Frequency: 50 Hz ±1% • THD-V ≤ 8% • Neutral-to-Earth < 5 V.'),
            _h2('ANSI C84.1 / IEEE 519 (North America — 120/208V, 277/480V, 120/240V 60Hz)'),
            _bullet('Voltage Range A: ±5% • Range B: +5.8% / -8.3% • Frequency: 60 Hz ±0.5 Hz • THD-V ≤ 5% (IEEE 519) • Neutral-to-Earth < 5 V.'),
          ],
        );
    }
  }

  Widget _h1(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: AppTheme.textPrimary,
          ),
        ),
      );

  Widget _h2(String text) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 4),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            color: AppTheme.accent,
          ),
        ),
      );

  Widget _p(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          text,
          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
      );

  Widget _bullet(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 5, left: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('•  ', style: TextStyle(color: AppTheme.accent, fontSize: 12)),
            Expanded(
              child: Text(
                text,
                style: TextStyle(fontSize: 12, color: AppTheme.textPrimary),
              ),
            ),
          ],
        ),
      );
}
