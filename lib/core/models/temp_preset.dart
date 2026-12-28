import 'dart:convert';

/// User-defined temperature preset stored in the encrypted vault.
class TempPreset {
  final String id;
  final String name;
  final double nozzleTemp;
  final double bedTemp;

  const TempPreset({
    required this.id,
    required this.name,
    required this.nozzleTemp,
    required this.bedTemp,
  });

  TempPreset copyWith({
    String? id,
    String? name,
    double? nozzleTemp,
    double? bedTemp,
  }) =>
      TempPreset(
        id: id ?? this.id,
        name: name ?? this.name,
        nozzleTemp: nozzleTemp ?? this.nozzleTemp,
        bedTemp: bedTemp ?? this.bedTemp,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'nozzleTemp': nozzleTemp,
        'bedTemp': bedTemp,
      };

  factory TempPreset.fromJson(Map<String, dynamic> json) => TempPreset(
        id: json['id'] as String? ?? 'preset',
        name: json['name'] as String? ?? 'Preset',
        nozzleTemp: (json['nozzleTemp'] as num?)?.toDouble() ?? 0,
        bedTemp: (json['bedTemp'] as num?)?.toDouble() ?? 0,
      );

  static String encodeList(List<TempPreset> presets) =>
      jsonEncode(presets.map((p) => p.toJson()).toList());

  static List<TempPreset> decodeList(String raw) {
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((e) => TempPreset.fromJson(e as Map<String, dynamic>))
        .toList();
  }
}
