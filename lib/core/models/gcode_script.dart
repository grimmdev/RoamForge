import 'dart:convert';

/// User-defined reusable G-code script stored in the encrypted vault.
class GcodeScript {
  final String id;
  final String name;
  final String gcode;
  final bool autoExecute;

  const GcodeScript({
    required this.id,
    required this.name,
    required this.gcode,
    this.autoExecute = false,
  });

  GcodeScript copyWith({
    String? id,
    String? name,
    String? gcode,
    bool? autoExecute,
  }) {
    return GcodeScript(
      id: id ?? this.id,
      name: name ?? this.name,
      gcode: gcode ?? this.gcode,
      autoExecute: autoExecute ?? this.autoExecute,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'gcode': gcode,
        'autoExecute': autoExecute,
      };

  factory GcodeScript.fromJson(Map<String, dynamic> json) => GcodeScript(
        id: json['id'] as String? ?? 'script',
        name: json['name'] as String? ?? 'Untitled Script',
        gcode: json['gcode'] as String? ?? '',
        autoExecute: json['autoExecute'] as bool? ?? false,
      );

  static String encodeList(List<GcodeScript> scripts) =>
      jsonEncode(scripts.map((s) => s.toJson()).toList());

  static List<GcodeScript> decodeList(String raw) {
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((e) => GcodeScript.fromJson(e as Map<String, dynamic>))
        .toList();
  }
}
