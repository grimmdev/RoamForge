import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models/printer_models.dart';

/// Metrolist-inspired floating multi-printer status bar.
/// Renders a compact pill for every saved printer (active printer shows live
/// status, temps, progress bar, elapsed time, and ETA; other saved printers
/// let you switch & connect with one tap).
class MiniStatusBar extends StatelessWidget {
  final VoidCallback onTap;

  const MiniStatusBar({super.key, required this.onTap});

  String _formatDuration(int totalSeconds) {
    final s = totalSeconds.clamp(0, 86400 * 30);
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = s % 60;
    if (h > 0) return '${h}h ${m.toString().padLeft(2, '0')}m';
    if (m > 0) return '${m}m ${sec.toString().padLeft(2, '0')}s';
    return '${sec}s';
  }

  String? _estimateRemaining(int elapsedSeconds, double progress) {
    if (progress <= 0.01 || progress >= 1.0 || elapsedSeconds <= 0) return null;
    final totalEst = elapsedSeconds / progress;
    final remaining = (totalEst - elapsedSeconds).round();
    if (remaining <= 0) return 'Finishing';
    return '~${_formatDuration(remaining)} left';
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    if (state.printers.isEmpty) return const SizedBox.shrink();

    final activeId = state.activePrinter?.id;
    final t = state.telemetry;
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < state.printers.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              _buildPrinterCard(
                context: context,
                state: state,
                printer: state.printers[i],
                isActive: state.printers[i].id == activeId,
                t: state.printers[i].id == activeId
                    ? t
                    : const PrinterTelemetry(),
                scheme: scheme,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPrinterCard({
    required BuildContext context,
    required AppState state,
    required PrinterConfig printer,
    required bool isActive,
    required PrinterTelemetry t,
    required ColorScheme scheme,
  }) {
    final connected = t.connection == ConnectionStateStatus.connected;
    final connecting = t.connection == ConnectionStateStatus.connecting;
    final printing = t.jobState == PrintJobState.printing;
    final paused = t.jobState == PrintJobState.paused;
    final showProgress = connected && (printing || paused || t.progress > 0.001);

    final customColor = printer.colorValue != null ? Color(printer.colorValue!) : null;
    final statusColor = switch (t.connection) {
      ConnectionStateStatus.connected => customColor ?? scheme.primary,
      ConnectionStateStatus.connecting => scheme.tertiary,
      ConnectionStateStatus.error => scheme.error,
      ConnectionStateStatus.disconnected => customColor ?? scheme.outline,
    };

    final elapsedText = _formatDuration(t.printDurationSeconds);
    final etaText = _estimateRemaining(t.printDurationSeconds, t.progress);
    final pct = (t.progress.clamp(0.0, 1.0) * 100).round();

    final subtitle = connected
        ? (printing || paused)
            ? (t.filename.isNotEmpty
                ? '${t.jobState.label} • ${t.filename}'
                : t.jobState.label)
            : '${t.jobState.label} • ${t.nozzleTemp.round()}° / ${t.bedTemp.round()}°'
        : '${printer.protocol.shortLabel} • ${printer.host}';

    final cardWidth = state.printers.length == 1
        ? (MediaQuery.sizeOf(context).width - 24).clamp(260.0, 656.0)
        : 290.0;

    return SizedBox(
      width: cardWidth,
      child: Material(
        color: isActive ? scheme.surfaceContainerHigh : scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            if (!isActive) {
              state.selectPrinter(printer.id);
            }
            onTap();
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: connecting
                          ? Padding(
                              padding: const EdgeInsets.all(9),
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: statusColor,
                              ),
                            )
                          : Icon(
                              printing
                                  ? Icons.print_rounded
                                  : printerIconForKey(printer.iconKey),
                              color: statusColor,
                              size: 20,
                            ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            printer.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                          ),
                          if (showProgress) ...[
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Text(
                                  '$pct%',
                                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                        color: scheme.primary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  elapsedText,
                                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                ),
                                const Spacer(),
                                Text(
                                  etaText ?? 'Estimating…',
                                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                        fontWeight: FontWeight.w600,
                                      ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (connected && printing)
                      IconButton.filledTonal(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Pause print',
                        onPressed: () => state.driver?.pausePrint(),
                        icon: const Icon(Icons.pause_rounded, size: 18),
                      )
                    else if (connected && paused)
                      IconButton.filled(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Resume print',
                        onPressed: () => state.driver?.resumePrint(),
                        icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      )
                    else if (connected)
                      IconButton.filledTonal(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Disconnect',
                        onPressed: () => state.disconnect(),
                        icon: const Icon(Icons.link_off_rounded, size: 18),
                      )
                    else
                      IconButton.filled(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Connect ${printer.name}',
                        onPressed: connecting
                            ? null
                            : () => isActive
                                ? state.connect()
                                : state.selectPrinter(printer.id, autoConnect: true),
                        icon: const Icon(Icons.power_settings_new_rounded, size: 18),
                      ),
                  ],
                ),
              ),
              if (showProgress)
                LinearProgressIndicator(
                  value: t.progress.clamp(0.0, 1.0),
                  minHeight: 4,
                  backgroundColor: scheme.surfaceContainerHighest,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
