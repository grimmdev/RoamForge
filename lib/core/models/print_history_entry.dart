/// Rolling temperature telemetry point for the 15-minute live chart.
class TempSample {
  final DateTime timestamp;
  final double nozzleTemp;
  final double nozzleTarget;
  final double bedTemp;
  final double bedTarget;

  const TempSample({
    required this.timestamp,
    required this.nozzleTemp,
    required this.nozzleTarget,
    required this.bedTemp,
    required this.bedTarget,
  });
}

/// Observed print job history entry (capped at 200 entries).
class PrintHistoryEntry {
  final String id;
  final String filename;
  final String printerName;
  final String outcome; // complete, cancelled, error
  final int durationSeconds;
  final DateTime finishedAt;

  const PrintHistoryEntry({
    required this.id,
    required this.filename,
    required this.printerName,
    required this.outcome,
    required this.durationSeconds,
    required this.finishedAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'filename': filename,
        'printerName': printerName,
        'outcome': outcome,
        'durationSeconds': durationSeconds,
        'finishedAt': finishedAt.toIso8601String(),
      };

  factory PrintHistoryEntry.fromJson(Map<String, dynamic> json) =>
      PrintHistoryEntry(
        id: json['id'] as String,
        filename: json['filename'] as String? ?? 'Unknown job',
        printerName: json['printerName'] as String? ?? 'Printer',
        outcome: json['outcome'] as String? ?? 'complete',
        durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
        finishedAt: DateTime.tryParse(json['finishedAt'] as String? ?? '') ??
            DateTime.now(),
      );
}
