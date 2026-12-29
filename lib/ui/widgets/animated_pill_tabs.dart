import 'package:material_ui/material_ui.dart';

/// Metrolist-inspired animated sliding pill tab switcher using the active
/// Material 3 ColorScheme (supports Light, Dark, AMOLED, Dynamic Color, and
/// custom seed colors).
class AnimatedPillTabs extends StatelessWidget {
  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onChanged;
  final double height;
  final double maxWidth;

  const AnimatedPillTabs({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onChanged,
    this.height = 46,
    this.maxWidth = 420,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final count = labels.length;
    if (count == 0) return const SizedBox.shrink();

    final safeIndex = selectedIndex.clamp(0, count - 1);

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Container(
          height: height,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(height),
          ),
          child: LayoutBuilder(
            builder: (ctx, constraints) {
              final pillWidth = constraints.maxWidth / count;
              return Stack(
                children: [
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    left: safeIndex * pillWidth,
                    top: 0,
                    bottom: 0,
                    width: pillWidth,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        borderRadius: BorderRadius.circular(height),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (var i = 0; i < count; i++)
                        Expanded(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(height),
                            onTap: () {
                              if (i != safeIndex) onChanged(i);
                            },
                            child: Center(
                              child: AnimatedDefaultTextStyle(
                                duration: const Duration(milliseconds: 180),
                                style: (Theme.of(context).textTheme.labelLarge ??
                                        const TextStyle(fontSize: 14))
                                    .copyWith(
                                  fontWeight: i == safeIndex
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: i == safeIndex
                                      ? scheme.onPrimary
                                      : scheme.onSurfaceVariant,
                                ),
                                child: Text(
                                  labels[i],
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
