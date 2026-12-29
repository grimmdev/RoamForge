import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/dependency_manager.dart';

/// First-run / dependency check screen styled in Metrolist's Material 3 Expressive look.
/// Lets users see what's already installed, what needs an update, and download components
/// with live progress before entering the main app.
class BootstrapScreen extends StatelessWidget {
  final VoidCallback onContinue;

  const BootstrapScreen({super.key, required this.onContinue});

  @override
  Widget build(BuildContext context) {
    final deps = context.watch<DependencyManager>();
    final scheme = Theme.of(context).colorScheme;
    final busy = deps.checking ||
        deps.items.any((i) =>
            i.status == DependencyStatus.downloading ||
            i.status == DependencyStatus.extracting);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 12),
                  Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: Image.asset(
                        'assets/roamforge_icon.png',
                        width: 60,
                        height: 60,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Welcome to RoamForge',
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.5,
                        ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Checking your local FlashForge profiles and slicing engine so everything works right out of the box.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                  const SizedBox(height: 24),
                  Expanded(
                    child: ListView.separated(
                      itemCount: deps.items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (ctx, i) => _DependencyCard(item: deps.items[i]),
                    ),
                  ),
                  const SizedBox(height: 16),
                  LayoutBuilder(
                    builder: (ctx, c) {
                      final recheckBtn = OutlinedButton.icon(
                        onPressed: busy ? null : () => deps.checkAll(),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('Re-check'),
                      );
                      final installBtn = (deps.hasMissing || deps.hasUpdates)
                          ? FilledButton.tonalIcon(
                              onPressed: busy
                                  ? null
                                  : () => deps.installAllMissingOrOutdated(),
                              icon: const Icon(Icons.download_rounded, size: 18),
                              label: Text(
                                deps.hasUpdates ? 'Update All' : 'Install All',
                              ),
                            )
                          : null;
                      final continueBtn = FilledButton.icon(
                        onPressed: busy
                            ? null
                            : () async {
                                await deps.markFirstRunComplete();
                                onContinue();
                              },
                        icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                        label: Text(deps.allReady ? 'Continue' : 'Skip for Now'),
                      );

                      if (c.maxWidth < 560) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (installBtn != null) ...[
                              installBtn,
                              const SizedBox(height: 10),
                            ],
                            Row(
                              children: [
                                Expanded(child: recheckBtn),
                                const SizedBox(width: 10),
                                Expanded(child: continueBtn),
                              ],
                            ),
                          ],
                        );
                      }

                      return Row(
                        children: [
                          recheckBtn,
                          const Spacer(),
                          if (installBtn != null) ...[
                            installBtn,
                            const SizedBox(width: 10),
                          ],
                          continueBtn,
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DependencyCard extends StatelessWidget {
  final DependencyItem item;

  const _DependencyCard({required this.item});

  @override
  Widget build(BuildContext context) {
    final deps = context.read<DependencyManager>();
    final scheme = Theme.of(context).colorScheme;

    final (icon, badgeColor) = switch (item.status) {
      DependencyStatus.installed ||
      DependencyStatus.detectedExternal =>
        (Icons.check_circle_rounded, scheme.primary),
      DependencyStatus.updateAvailable =>
        (Icons.system_update_rounded, scheme.tertiary),
      DependencyStatus.downloading ||
      DependencyStatus.extracting ||
      DependencyStatus.checking =>
        (Icons.downloading_rounded, scheme.primary),
      DependencyStatus.notApplicable =>
        (Icons.cloud_outlined, scheme.onSurfaceVariant),
      DependencyStatus.error =>
        (Icons.error_outline_rounded, scheme.error),
      _ => (Icons.download_for_offline_outlined, scheme.outline),
    };

    final canInstall = (item.status == DependencyStatus.missing ||
            item.status == DependencyStatus.updateAvailable ||
            item.status == DependencyStatus.error) &&
        item.downloadUrl != null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: badgeColor, size: 26),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          item.status.label,
                          if (item.installedVersion != null) item.installedVersion!,
                          if (item.latestVersion != null &&
                              item.latestVersion != item.installedVersion)
                            'Latest: ${item.latestVersion!}',
                        ].join(' • '),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: badgeColor,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ],
                  ),
                ),
                if (canInstall)
                  FilledButton.tonal(
                    onPressed: () => deps.installOrUpdate(item.id),
                    child: Text(
                      item.status == DependencyStatus.updateAvailable
                          ? 'Update'
                          : 'Install',
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              item.description,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
            ),
            if (item.status == DependencyStatus.downloading ||
                item.status == DependencyStatus.extracting) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: item.status == DependencyStatus.extracting
                      ? null
                      : item.progress.clamp(0.0, 1.0),
                  minHeight: 8,
                ),
              ),
            ],
            if (item.errorMessage != null) ...[
              const SizedBox(height: 8),
              Text(
                item.errorMessage!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.error,
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
