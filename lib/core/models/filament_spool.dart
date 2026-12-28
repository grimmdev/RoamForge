/// Local filament spool inventory record (stored encrypted on device).
class FilamentSpool {
  final String id;
  final String name;
  final String brand;
  final String material;
  final int colorHex;
  final double totalGrams;
  final double remainingGrams;
  final double costPerKg;
  final int? assignedSlotIndex;

  const FilamentSpool({
    required this.id,
    required this.name,
    this.brand = '',
    this.material = 'PLA',
    this.colorHex = 0xFF90A4AE,
    this.totalGrams = 1000,
    this.remainingGrams = 1000,
    this.costPerKg = 0,
    this.assignedSlotIndex,
  });

  double get usedPercent =>
      totalGrams <= 0 ? 0 : ((totalGrams - remainingGrams) / totalGrams).clamp(0, 1);

  double get estimatedCost => (remainingGrams / 1000.0) * costPerKg;

  FilamentSpool copyWith({
    String? name,
    String? brand,
    String? material,
    int? colorHex,
    double? totalGrams,
    double? remainingGrams,
    double? costPerKg,
    int? assignedSlotIndex,
    bool clearSlot = false,
  }) =>
      FilamentSpool(
        id: id,
        name: name ?? this.name,
        brand: brand ?? this.brand,
        material: material ?? this.material,
        colorHex: colorHex ?? this.colorHex,
        totalGrams: totalGrams ?? this.totalGrams,
        remainingGrams: remainingGrams ?? this.remainingGrams,
        costPerKg: costPerKg ?? this.costPerKg,
        assignedSlotIndex: clearSlot ? null : (assignedSlotIndex ?? this.assignedSlotIndex),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'brand': brand,
        'material': material,
        'colorHex': colorHex,
        'totalGrams': totalGrams,
        'remainingGrams': remainingGrams,
        'costPerKg': costPerKg,
        'assignedSlotIndex': assignedSlotIndex,
      };

  factory FilamentSpool.fromJson(Map<String, dynamic> json) => FilamentSpool(
        id: json['id'] as String,
        name: json['name'] as String? ?? 'Spool',
        brand: json['brand'] as String? ?? '',
        material: json['material'] as String? ?? 'PLA',
        colorHex: (json['colorHex'] as num?)?.toInt() ?? 0xFF90A4AE,
        totalGrams: (json['totalGrams'] as num?)?.toDouble() ?? 1000,
        remainingGrams: (json['remainingGrams'] as num?)?.toDouble() ?? 1000,
        costPerKg: (json['costPerKg'] as num?)?.toDouble() ?? 0,
        assignedSlotIndex: (json['assignedSlotIndex'] as num?)?.toInt(),
      );
}
