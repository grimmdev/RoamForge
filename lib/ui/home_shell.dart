import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_updater.dart';
import 'screens/control_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/files_slice_screen.dart';
import 'screens/manage_screen.dart';
import 'screens/settings_screen.dart';
import 'widgets/mini_status_bar.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell>
    with SingleTickerProviderStateMixin {
  int _index = 0;
  final Set<int> _visited = {0};
  late final AnimationController _tabController;
  late final Animation<double> _fadeAnimation;
  late final Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();
    _tabController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
      value: 1,
    );
    _fadeAnimation = CurvedAnimation(
      parent: _tabController,
      curve: Curves.easeOutCubic,
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.025),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _tabController,
        curve: Curves.easeOutCubic,
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        AppUpdater.checkAndPrompt(context);
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _navigate(int target) {
    if (target == _index) return;
    final isWindows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    setState(() {
      _index = target;
      _visited.add(target);
    });
    if (!isWindows) {
      _tabController.forward(from: 0);
    }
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
      icon: Icon(Icons.widgets_outlined),
      selectedIcon: Icon(Icons.widgets_rounded),
      label: 'Manage',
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
      icon: Icon(Icons.widgets_outlined),
      selectedIcon: Icon(Icons.widgets_rounded),
      label: Text('Manage'),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final useRail = width >= 720;

    final activeScreen = RepaintBoundary(
      child: IndexedStack(
        index: _index,
        children: [
          TickerMode(
            enabled: _index == 0,
            child: DashboardScreen(onNavigate: _navigate),
          ),
          TickerMode(
            enabled: _index == 1,
            child: _visited.contains(1)
                ? const ControlScreen()
                : const SizedBox.shrink(),
          ),
          TickerMode(
            enabled: _index == 2,
            child: _visited.contains(2)
                ? const FilesSliceScreen()
                : const SizedBox.shrink(),
          ),
          TickerMode(
            enabled: _index == 3,
            child: _visited.contains(3)
                ? const ManageScreen()
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );

    final isWindows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

    final body = isWindows
        ? activeScreen
        : FadeTransition(
            opacity: _fadeAnimation,
            child: SlideTransition(
              position: _slideAnimation,
              child: activeScreen,
            ),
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
              trailing: Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: IconButton(
                      tooltip: 'Settings',
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const SettingsScreen(),
                          ),
                        );
                      },
                      icon: const Icon(Icons.settings_outlined),
                    ),
                  ),
                ),
              ),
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
