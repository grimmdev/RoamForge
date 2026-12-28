import 'package:flutter/material.dart';

import '../core/app_updater.dart';
import 'screens/control_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/files_slice_screen.dart';
import 'screens/printers_settings_screen.dart';
import 'widgets/mini_status_bar.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        AppUpdater.checkAndPrompt(context);
      }
    });
  }

  void _navigate(int target) {
    setState(() => _index = target);
  }

  static const _destinations = [
    NavigationDestination(
      icon: Icon(Icons.dashboard_outlined),
      selectedIcon: Icon(Icons.dashboard_rounded),
      label: 'Home',
    ),
    NavigationDestination(
      icon: Icon(Icons.tune_outlined),
      selectedIcon: Icon(Icons.tune_rounded),
      label: 'Control',
    ),
    NavigationDestination(
      icon: Icon(Icons.layers_outlined),
      selectedIcon: Icon(Icons.layers_rounded),
      label: 'Slice',
    ),
    NavigationDestination(
      icon: Icon(Icons.router_outlined),
      selectedIcon: Icon(Icons.router_rounded),
      label: 'Printers',
    ),
  ];

  static const _railDestinations = [
    NavigationRailDestination(
      icon: Icon(Icons.dashboard_outlined),
      selectedIcon: Icon(Icons.dashboard_rounded),
      label: Text('Home'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.tune_outlined),
      selectedIcon: Icon(Icons.tune_rounded),
      label: Text('Control'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.layers_outlined),
      selectedIcon: Icon(Icons.layers_rounded),
      label: Text('Slice'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.router_outlined),
      selectedIcon: Icon(Icons.router_rounded),
      label: Text('Printers'),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final useRail = width >= 720;

    final activeScreen = switch (_index) {
      0 => KeyedSubtree(key: const ValueKey(0), child: DashboardScreen(onNavigate: _navigate)),
      1 => const KeyedSubtree(key: ValueKey(1), child: ControlScreen()),
      2 => const KeyedSubtree(key: ValueKey(2), child: FilesSliceScreen()),
      _ => const KeyedSubtree(key: ValueKey(3), child: PrintersSettingsScreen()),
    };

    final body = AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.025),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: activeScreen,
    );

    if (useRail) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: _navigate,
              leading: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset(
                    'assets/roamforge_icon.png',
                    width: 36,
                    height: 36,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
              destinations: _railDestinations,
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Stack(
                children: [
                  body,
                  if (_index != 0)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 8,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 680),
                          child: MiniStatusBar(onTap: () => _navigate(0)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      body: Stack(
        children: [
          body,
          if (_index != 0)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: MiniStatusBar(onTap: () => _navigate(0)),
            ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _navigate,
        destinations: _destinations,
      ),
    );
  }
}
