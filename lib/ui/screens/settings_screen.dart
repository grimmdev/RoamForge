import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/app_updater.dart';
import '../../core/dependency_manager.dart';
import '../../core/notifications/alert_dispatcher.dart';
import '../../mcp/mcp_server.dart';
import '../../theme/roamforge_theme.dart';
import 'bootstrap_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final scheme = Theme.of(context).colorScheme;
    final showMcp = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux);

    final appearanceSection = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Appearance',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Theme Mode',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: LayoutBuilder(
                    builder: (ctx, constraints) {
                      final compact = constraints.maxWidth < 360;
                      return SegmentedButton<ThemeMode>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                            value: ThemeMode.system,
                            label: const Text('System', maxLines: 1, softWrap: false),
                            icon: compact
                                ? null
                                : const Icon(Icons.brightness_auto_rounded, size: 18),
                          ),
                          ButtonSegment(
                            value: ThemeMode.light,
                            label: const Text('Light', maxLines: 1, softWrap: false),
                            icon: compact
                                ? null
                                : const Icon(Icons.light_mode_rounded, size: 18),
                          ),
                          ButtonSegment(
                            value: ThemeMode.dark,
                            label: const Text('Dark', maxLines: 1, softWrap: false),
                            icon: compact
                                ? null
                                : const Icon(Icons.dark_mode_rounded, size: 18),
                          ),
                        ],
                        selected: {state.themeMode},
                        onSelectionChanged: (sel) => state.setThemeMode(sel.first),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 14),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('AMOLED'),
                  subtitle: const Text('True black surfaces in dark mode'),
                  value: state.pureBlack,
                  onChanged: state.setPureBlack,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Dynamic Color'),
                  subtitle: const Text('Use wallpaper palette when available'),
                  value: state.useDynamicColor,
                  onChanged: state.setUseDynamicColor,
                ),
                const SizedBox(height: 8),
                Text(
                  'Accent Seed Color',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: RoamForgeTheme.seedPresets.map((color) {
                    final selected = state.seedColor.toARGB32() == color.toARGB32();
                    return InkWell(
                      onTap: () => state.setSeedColor(color),
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: selected
                              ? Border.all(color: scheme.onSurface, width: 3)
                              : null,
                        ),
                        child: selected
                            ? const Icon(Icons.check_rounded, color: Colors.white, size: 20)
                            : null,
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ),
      ],
    );

    final dependenciesSection = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Dependencies & Updates',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
        const SizedBox(height: 10),
        Consumer<DependencyManager>(
          builder: (ctx, deps, _) => Card(
            child: ListTile(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              leading: Icon(
                deps.hasUpdates
                    ? Icons.system_update_rounded
                    : deps.hasMissing
                        ? Icons.download_for_offline_outlined
                        : Icons.verified_rounded,
                color: deps.hasUpdates
                    ? scheme.tertiary
                    : deps.hasMissing
                        ? scheme.error
                        : scheme.primary,
              ),
              title: const Text(
                'Profiles & Slicer Engine',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                deps.hasUpdates
                    ? 'Updates available'
                    : deps.hasMissing
                        ? 'Some components are not installed yet'
                        : 'Manage downloaded FlashForge profiles and slicer',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (routeCtx) => BootstrapScreen(
                      onContinue: () => Navigator.of(routeCtx).pop(),
                    ),
                  ),
                );
                deps.checkAll();
              },
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Column(
            children: [
              SwitchListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                secondary: const Icon(Icons.notifications_outlined),
                title: const Text(
                  'Print Notifications',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: const Text(
                  'Alert when prints finish, pause, cancel, or hit an error',
                ),
                value: state.notificationsEnabled,
                onChanged: state.setNotificationsEnabled,
              ),
              const Divider(height: 1),
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                leading: const Icon(Icons.webhook_rounded),
                title: const Text(
                  'Webhook & Email Alerts',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  [
                    if (state.webhookUrl.isNotEmpty) 'Webhook configured',
                    if (state.emailEnabled && state.emailTo.isNotEmpty)
                      'Email: ${state.emailTo}',
                  ].join(' • ').isEmpty
                      ? 'Optional Discord, Slack, ntfy, or SMTP email alerts'
                      : [
                          if (state.webhookUrl.isNotEmpty) 'Webhook configured',
                          if (state.emailEnabled && state.emailTo.isNotEmpty)
                            'Email: ${state.emailTo}',
                        ].join(' • '),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _showAlertsDialog(context, state),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.storefront_outlined),
                title: const Text(
                  'Model Catalog Sources',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  () {
                    final cfg = state.catalogConfig;
                    final names = <String>[
                      'Built-in',
                      if (cfg.hasThingiverse) 'Thingiverse',
                      if (cfg.hasMyMiniFactory) 'MyMiniFactory',
                      if (cfg.hasManyfold) 'Manyfold',
                      if (cfg.hasCults) 'Cults3D',
                    ];
                    return names.join(', ');
                  }(),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => showCatalogDialog(context, state),
              ),
            ],
          ),
        ),
      ],
    );

    final mcpSection = showMcp
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'MCP Server',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 10),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Enable MCP Server'),
                        subtitle: Text(
                          state.mcpRunning
                              ? 'Running at ${state.mcpEndpointUrl}'
                              : 'Off',
                        ),
                        value: state.mcpEnabled,
                        onChanged: state.setMcpEnabled,
                      ),
                      if (state.mcpError != null) ...[
                        Text(
                          state.mcpError!,
                          style: TextStyle(color: scheme.error, fontSize: 12),
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (state.mcpRunning)
                        Row(
                          children: [
                            Expanded(
                              child: SelectableText(
                                state.mcpEndpointUrl,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Copy MCP endpoint URL',
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(text: state.mcpEndpointUrl),
                                );
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Copied MCP URL to clipboard'),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.copy_rounded, size: 18),
                            ),
                          ],
                        ),
                      const Divider(height: 20),
                      Text(
                        'Allowed AI Tools',
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 4),
                      ...kMcpTools.map(
                        (tool) => SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(tool.label),
                          subtitle: Text(
                            tool.description,
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                          ),
                          value: state.isMcpToolEnabled(tool.name),
                          onChanged: (v) => state.toggleMcpTool(tool.name, v),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          )
        : null;

    final aboutSection = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'About',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.asset(
                        'assets/roamforge_icon.png',
                        width: 48,
                        height: 48,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'RoamForge',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                          ),
                          FutureBuilder<String>(
                            future: AppUpdater.getCurrentVersion(),
                            builder: (ctx, snap) => Text(
                              'Version ${snap.data ?? "1.0.0"}',
                              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'Cross-platform controller and slicer frontend for FlashForge printers on Android, Windows, and Linux.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () => AppUpdater.checkAndPrompt(
                        context,
                        notifyIfUpToDate: true,
                        notifyOnError: true,
                      ),
                      icon: const Icon(Icons.system_update_rounded, size: 18),
                      label: const Text('Check for Updates'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => AppUpdater.openUrl(AppUpdater.repoUrl),
                      icon: const Icon(Icons.code_rounded, size: 18),
                      label: const Text('GitHub'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => AppUpdater.openUrl('https://ko-fi.com/grimmdev'),
                      icon: const Icon(Icons.favorite_outline_rounded, size: 18),
                      label: const Text('Ko-fi'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => AppUpdater.openUrl('https://discord.gg/9sbGyYCQ4S'),
                      icon: const Icon(Icons.forum_outlined, size: 18),
                      label: const Text('Discord'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );

    return Scaffold(
      body: CustomScrollView(
      slivers: [
        const SliverAppBar(
          floating: true,
          title: Text('Settings'),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
          sliver: SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: LayoutBuilder(
                  builder: (ctx, constraints) {
                    if (constraints.maxWidth >= 860) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                appearanceSection,
                                if (mcpSection != null) ...[
                                  const SizedBox(height: 18),
                                  dependenciesSection,
                                  const SizedBox(height: 18),
                                  aboutSection,
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 20),
                          Expanded(
                            child: mcpSection ??
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    dependenciesSection,
                                    const SizedBox(height: 18),
                                    aboutSection,
                                  ],
                                ),
                          ),
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        appearanceSection,
                        const SizedBox(height: 18),
                        dependenciesSection,
                        if (mcpSection != null) ...[
                          const SizedBox(height: 18),
                          mcpSection,
                        ],
                        const SizedBox(height: 18),
                        aboutSection,
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ],
      ),
    );
  }

  Future<void> _showAlertsDialog(BuildContext context, AppState state) async {
    final webhookCtrl = TextEditingController(text: state.webhookUrl);
    final hostCtrl = TextEditingController(text: state.smtpHost);
    final portCtrl = TextEditingController(text: state.smtpPort.toString());
    final userCtrl = TextEditingController(text: state.smtpUser);
    final passCtrl = TextEditingController(text: state.smtpPass);
    final toCtrl = TextEditingController(text: state.emailTo);
    var emailEnabled = state.emailEnabled;
    String? feedback;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Webhook & Email Alerts'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: webhookCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Webhook URL',
                      hintText: 'Discord, Slack, ntfy, or JSON endpoint',
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final url = webhookCtrl.text.trim();
                      if (url.isEmpty) return;
                      try {
                        await AlertDispatcher.sendWebhook(
                          url: url,
                          title: 'Test alert',
                          body: 'RoamForge webhook notifications are working.',
                          event: 'test',
                        );
                        setDialogState(() => feedback = 'Webhook test sent.');
                      } catch (e) {
                        setDialogState(() => feedback = 'Webhook failed: $e');
                      }
                    },
                    icon: const Icon(Icons.send_rounded, size: 16),
                    label: const Text('Test Webhook'),
                  ),
                  const Divider(height: 24),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Email Alerts'),
                    subtitle: kIsWeb
                        ? const Text('Direct SMTP is unavailable in browsers')
                        : const Text('Send status emails via SMTP'),
                    value: emailEnabled,
                    onChanged: kIsWeb
                        ? null
                        : (v) => setDialogState(() => emailEnabled = v),
                  ),
                  if (emailEnabled && !kIsWeb) ...[
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: hostCtrl,
                            decoration: const InputDecoration(
                              labelText: 'SMTP Host',
                              hintText: 'smtp.example.com',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: portCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Port',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: userCtrl,
                      decoration: const InputDecoration(
                        labelText: 'SMTP Username',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: passCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'SMTP Password',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: toCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Send Alerts To',
                        hintText: 'you@example.com',
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        try {
                          await AlertDispatcher.sendEmail(
                            host: hostCtrl.text,
                            port: int.tryParse(portCtrl.text.trim()) ?? 465,
                            username: userCtrl.text,
                            password: passCtrl.text,
                            toAddress: toCtrl.text,
                            title: 'Test alert',
                            body: 'RoamForge email alerts are working.',
                          );
                          setDialogState(() => feedback = 'Test email sent.');
                        } catch (e) {
                          setDialogState(() => feedback = 'Email failed: $e');
                        }
                      },
                      icon: const Icon(Icons.email_outlined, size: 16),
                      label: const Text('Test Email'),
                    ),
                  ],
                  if (feedback != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      feedback!,
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                await state.saveAlertSettings(
                  webhookUrl: webhookCtrl.text,
                  emailEnabled: emailEnabled,
                  smtpHost: hostCtrl.text,
                  smtpPort: int.tryParse(portCtrl.text.trim()) ?? 465,
                  smtpUser: userCtrl.text,
                  smtpPass: passCtrl.text,
                  emailTo: toCtrl.text,
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  static void showCatalogDialog(BuildContext context, AppState state) {
    final cfg = state.catalogConfig;
    final tvCtrl = TextEditingController(text: cfg.thingiverseToken);
    final mmfCtrl = TextEditingController(text: cfg.myMiniFactoryKey);
    final cultsUserCtrl = TextEditingController(text: cfg.cultsUsername);
    final cultsKeyCtrl = TextEditingController(text: cfg.cultsApiKey);
    final mfUrlCtrl = TextEditingController(text: cfg.manyfoldUrl);
    final mfTokenCtrl = TextEditingController(text: cfg.manyfoldToken);

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Model Catalog Sources'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 10, bottom: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Built-in calibration models are always available. Add optional official API keys to include more sources in Market.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: tvCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Thingiverse API Token',
                    hintText: 'Bearer token from thingiverse.com/apps',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: mmfCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'MyMiniFactory API Key',
                    hintText: 'Key from myminifactory.com/settings/developer',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: mfUrlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Manyfold Server URL',
                    hintText: 'https://models.example.com',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: mfTokenCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Manyfold API Token (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: cultsUserCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Cults3D Username',
                    hintText: 'Browse only, opens in browser',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: cultsKeyCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Cults3D API Key',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              await state.updateCatalogConfig(
                thingiverseToken: tvCtrl.text,
                myMiniFactoryKey: mmfCtrl.text,
                cultsUsername: cultsUserCtrl.text,
                cultsApiKey: cultsKeyCtrl.text,
                manyfoldUrl: mfUrlCtrl.text,
                manyfoldToken: mfTokenCtrl.text,
              );
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
