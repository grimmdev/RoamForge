/// Built-in baseline presets spanning the FlashForge printer lineup.
/// Full printer-specific JSON profiles (with `inherits` resolution) are loaded
/// from the managed FlashForge Profile Bundle downloaded on first run.
class FlashForgeMachinePreset {
  final String name;
  final String gcodeFlavor;
  final String buildVolume;
  final int maxSpeedXy;
  final int maxAccelXy;
  final double nozzleDiameter;
  final String startGcode;
  final String endGcode;
  final bool multiMaterial;

  const FlashForgeMachinePreset({
    required this.name,
    required this.gcodeFlavor,
    required this.buildVolume,
    required this.maxSpeedXy,
    required this.maxAccelXy,
    required this.nozzleDiameter,
    required this.startGcode,
    required this.endGcode,
    this.multiMaterial = false,
  });
}

class FlashForgeFilamentPreset {
  final String name;
  final String material;
  final int nozzleInitial;
  final int nozzleTemp;
  final int bedTemp;
  final double pressureAdvance;

  const FlashForgeFilamentPreset({
    required this.name,
    required this.material,
    required this.nozzleInitial,
    required this.nozzleTemp,
    required this.bedTemp,
    required this.pressureAdvance,
  });
}

class FlashForgePresets {
  static const List<FlashForgeMachinePreset> machines = [
    FlashForgeMachinePreset(
      name: 'Generic FlashForge (Klipper)',
      gcodeFlavor: 'klipper',
      buildVolume: '220 × 220 × 220 mm',
      maxSpeedXy: 600,
      maxAccelXy: 20000,
      nozzleDiameter: 0.4,
      startGcode:
          'M190 S[bed_temperature_initial_layer_single]\n'
          'M109 S[nozzle_temperature_initial_layer]\n'
          'G90\nM83\nG1 Z5 F6000\nG92 E0',
      endGcode: 'G1 E-3 F3600\nG0 X50 Y50 F30000\nM104 S0 ; turn off temperature',
    ),
    FlashForgeMachinePreset(
      name: 'Flashforge Adventurer 3 Series',
      gcodeFlavor: 'marlin',
      buildVolume: '150 × 150 × 150 mm',
      maxSpeedXy: 150,
      maxAccelXy: 1000,
      nozzleDiameter: 0.4,
      startGcode: 'G90\nM83\nG28\nG92 E0',
      endGcode: 'M140 S0\nM104 S0\nM107\nM84',
    ),
    FlashForgeMachinePreset(
      name: 'Flashforge Adventurer 5M / 5M Pro',
      gcodeFlavor: 'klipper',
      buildVolume: '220 × 220 × 220 mm',
      maxSpeedXy: 600,
      maxAccelXy: 20000,
      nozzleDiameter: 0.4,
      startGcode:
          'M190 S[bed_temperature_initial_layer_single]\n'
          'M109 S[nozzle_temperature_initial_layer]\n'
          'G90\nM83\nG1 Z5 F6000\nG1 X110 Y-110 F6000\nG92 E0',
      endGcode: 'G1 E-3 F3600\nG0 X50 Y50 F30000\nM104 S0 ; turn off temperature',
    ),
    FlashForgeMachinePreset(
      name: 'Flashforge AD5X',
      gcodeFlavor: 'klipper',
      buildVolume: '220 × 220 × 220 mm',
      maxSpeedXy: 600,
      maxAccelXy: 20000,
      nozzleDiameter: 0.4,
      multiMaterial: true,
      startGcode:
          'M190 S[bed_temperature_initial_layer_single]\n'
          'M109 S[nozzle_temperature_initial_layer]\n'
          'G90\nM83\nG1 Z2 F6000\nG92 E0\nT[initial_no_support_extruder]',
      endGcode: 'G1 E-3 F3600\nG0 X50 Y50 F30000\nM104 S0 ; turn off temperature',
    ),
    FlashForgeMachinePreset(
      name: 'Flashforge Guider 3 Ultra',
      gcodeFlavor: 'klipper',
      buildVolume: '330 × 330 × 600 mm',
      maxSpeedXy: 500,
      maxAccelXy: 20000,
      nozzleDiameter: 0.4,
      startGcode:
          'M190 S[bed_temperature_initial_layer_single]\n'
          'M109 S[nozzle_temperature_initial_layer]\n'
          'G90\nM83\nG92 E0',
      endGcode: 'G1 E-3 F3600\nM104 S0\nM140 S0',
    ),
  ];

  static const List<FlashForgeFilamentPreset> filaments = [
    FlashForgeFilamentPreset(
      name: 'Flashforge Generic PLA',
      material: 'PLA',
      nozzleInitial: 215,
      nozzleTemp: 210,
      bedTemp: 60,
      pressureAdvance: 0.0325,
    ),
    FlashForgeFilamentPreset(
      name: 'Flashforge Generic PETG',
      material: 'PETG',
      nozzleInitial: 245,
      nozzleTemp: 240,
      bedTemp: 75,
      pressureAdvance: 0.045,
    ),
    FlashForgeFilamentPreset(
      name: 'Flashforge Generic ABS',
      material: 'ABS',
      nozzleInitial: 260,
      nozzleTemp: 255,
      bedTemp: 100,
      pressureAdvance: 0.038,
    ),
    FlashForgeFilamentPreset(
      name: 'Flashforge Generic ASA',
      material: 'ASA',
      nozzleInitial: 265,
      nozzleTemp: 260,
      bedTemp: 100,
      pressureAdvance: 0.040,
    ),
  ];

  static const List<String> processPresets = [
    '0.08mm Extra Fine',
    '0.12mm Fine',
    '0.16mm Standard',
    '0.20mm Standard',
    '0.24mm Draft',
    '0.28mm Extra Draft',
  ];
}
