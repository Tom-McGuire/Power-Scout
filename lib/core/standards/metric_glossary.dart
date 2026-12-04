class MetricGlossaryEntry {
  final String key;
  final String title;
  final String unit;
  final String plainEnglish;
  final String normalRange;
  final String whenBad;

  const MetricGlossaryEntry({
    required this.key,
    required this.title,
    required this.unit,
    required this.plainEnglish,
    required this.normalRange,
    required this.whenBad,
  });
}

class MetricGlossary {
  MetricGlossary._();

  static const List<MetricGlossaryEntry> entries = [
    MetricGlossaryEntry(
      key: 'vrms',
      title: 'RMS Voltage (Vrms)',
      unit: 'V',
      plainEnglish:
          'The effective AC mains voltage supplied to your equipment on each phase (L1, L2, L3 relative to Neutral).',
      normalRange:
          'EN 50160: 230V ±10% (207–253V). ANSI C84.1: 120V ±5% (114–126V) or 277V ±5%.',
      whenBad:
          'Low voltage (dips/sags) causes consoles, servers, and audio/lighting PSUs to reboot or drop out. High voltage (swells) stresses power supplies and trips surge protection.',
    ),
    MetricGlossaryEntry(
      key: 'v_n',
      title: 'Neutral-to-Earth Voltage (V_N)',
      unit: 'V',
      plainEnglish:
          'Voltage measured between Neutral and Protective Earth (Ground). Ideally near zero.',
      normalRange: 'Under 2–3V is normal. Above 5V is a red flag.',
      whenBad:
          'Elevated N-PE voltage indicates a loose/high-resistance neutral, overloaded neutral conductor, or poor earthing — a prime cause of audio hum, comms glitches, and erratic resets.',
    ),
    MetricGlossaryEntry(
      key: 'irms',
      title: 'RMS Current (Irms)',
      unit: 'A',
      plainEnglish:
          'How much electrical current each phase and the Neutral conductor are drawing.',
      normalRange:
          'Steady and reasonably balanced across L1/L2/L3; Neutral current should stay lower than phase current.',
      whenBad:
          'Sharp inrush spikes can cause voltage dips; high Neutral current (especially with LED walls/SMPS racks) risks overheating neutral lugs and tripping breakers.',
    ),
    MetricGlossaryEntry(
      key: 'power',
      title: 'Active (kW) vs. Apparent Power (kVA)',
      unit: 'kW / kVA',
      plainEnglish:
          'kW (Active Power) is the real work done by equipment. kVA (Apparent Power) is the total capacity your breaker, transformer, or generator must deliver.',
      normalRange: 'kW should be close to kVA (ratio = Power Factor ≥ 0.85).',
      whenBad:
          'When kVA is much higher than kW, your feeder or generator runs out of capacity early and cables run hotter than expected.',
    ),
    MetricGlossaryEntry(
      key: 'pf',
      title: 'Power Factor (PF vs. DPF)',
      unit: '0.00–1.00',
      plainEnglish:
          'How efficiently current is converted into useful power. PF includes harmonic distortion; DPF only looks at the 50/60Hz fundamental wave.',
      normalRange: '0.85 to 1.00 under normal load.',
      whenBad:
          'If DPF is high (~0.98) but true PF is low (~0.70), harmonic distortion from non-linear loads (SMPS, LEDs, dimmers) is the culprit.',
    ),
    MetricGlossaryEntry(
      key: 'thd',
      title: 'Total Harmonic Distortion (THD-V / THD-I)',
      unit: '%',
      plainEnglish:
          'How much the AC sine wave is distorted away from a clean pure sine wave by electronic power supplies, dimmers, or VFDs.',
      normalRange: 'THD-V ≤ 8% (EN 50160) or ≤ 5% (IEEE 519).',
      whenBad:
          'High THD-V causes overheating transformers/UPS units, nuisance breaker trips, flickering LEDs, and buzzing audio equipment.',
    ),
    MetricGlossaryEntry(
      key: 'freq',
      title: 'Mains Frequency',
      unit: 'Hz',
      plainEnglish:
          'The AC cycle rate of the supply (50 Hz in UK/EU/AU, 60 Hz in North America).',
      normalRange: '50.0 ±0.5 Hz (EN 50160) or 60.0 ±0.3 Hz (ANSI).',
      whenBad:
          'Drift outside limits (common on struggling generators) makes UPS units reject mains and switch to battery.',
    ),
    MetricGlossaryEntry(
      key: 'events',
      title: 'PQ Events (DIP, SWELL, RVC, WAVESHAPE)',
      unit: 'ms / V',
      plainEnglish:
          'Brief disturbances caught at millisecond/microsecond speed: DIP (voltage drop <90%), INTERRUPTION (<10%), SWELL (>110%), RVC (sudden step change), WAVESHAPE (notch/transient distortion).',
      normalRange: 'Zero unexplained dips, swells, or interruptions.',
      whenBad:
          'Even a 30–100 ms dip or waveshape notch can crash digital gear without visibly dimming room lights. Click any event to inspect its raw 80 kHz waveform.',
    ),
  ];

  static MetricGlossaryEntry? byKey(String key) {
    for (final e in entries) {
      if (e.key == key) return e;
    }
    return null;
  }
}
