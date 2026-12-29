import 'package:material_ui/material_ui.dart';

import '../widgets/animated_pill_tabs.dart';
import 'inventory_screen.dart';
import 'printers_settings_screen.dart';

enum _ManageTab { printers, inventory }

/// Consolidated tab combining saved Printers and filament Inventory
/// behind a centered inline switcher.
class ManageScreen extends StatefulWidget {
  final int initialTab;

  const ManageScreen({super.key, this.initialTab = 0});

  @override
  State<ManageScreen> createState() => _ManageScreenState();
}

class _ManageScreenState extends State<ManageScreen> {
  late _ManageTab _tab =
      widget.initialTab == 1 ? _ManageTab.inventory : _ManageTab.printers;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        AppBar(
          title: const Text('Manage'),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: AnimatedPillTabs(
            labels: const ['Printers', 'Inventory'],
            selectedIndex: _tab == _ManageTab.printers ? 0 : 1,
            onChanged: (i) => setState(
              () => _tab = i == 0 ? _ManageTab.printers : _ManageTab.inventory,
            ),
          ),
        ),
        Expanded(
          child: _tab == _ManageTab.printers
              ? const PrintersSettingsScreen(showAppBar: false)
              : const InventoryScreen(showAppBar: false),
        ),
      ],
    );
  }
}
