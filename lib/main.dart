import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'core/app_state.dart';
import 'core/dependency_manager.dart';
import 'core/security/hybrid_encrypted_store.dart';
import 'theme/roamforge_theme.dart';
import 'ui/home_shell.dart';
import 'ui/screens/bootstrap_screen.dart';
import 'ui/screens/splash_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final encryptedStore = HybridEncryptedStore();
  await encryptedStore.init();
  final appState = AppState(store: encryptedStore);
  final depManager = DependencyManager(store: encryptedStore);
  await Future.wait([
    appState.init(),
    depManager.init(autoCheck: true),
  ]);
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: appState),
        ChangeNotifierProvider.value(value: depManager),
      ],
      child: const RoamForgeApp(),
    ),
  );
}

class RoamForgeApp extends StatefulWidget {
  const RoamForgeApp({super.key});

  @override
  State<RoamForgeApp> createState() => _RoamForgeAppState();
}

class _RoamForgeAppState extends State<RoamForgeApp> {
  bool _dismissedBootstrap = false;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final deps = context.watch<DependencyManager>();
    final showBootstrap = !deps.firstRunComplete && !_dismissedBootstrap;

    return DynamicColorBuilder(
      builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
        final lightScheme = (state.useDynamicColor && lightDynamic != null)
            ? lightDynamic.harmonized()
            : ColorScheme.fromSeed(
                seedColor: state.seedColor,
                brightness: Brightness.light,
              );
        final darkScheme = (state.useDynamicColor && darkDynamic != null)
            ? darkDynamic.harmonized()
            : ColorScheme.fromSeed(
                seedColor: state.seedColor,
                brightness: Brightness.dark,
              );

        return MaterialApp(
          title: 'RoamForge',
          debugShowCheckedModeBanner: false,
          themeMode: state.themeMode,
          theme: RoamForgeTheme.build(
            scheme: lightScheme,
            isDark: false,
          ),
          darkTheme: RoamForgeTheme.build(
            scheme: darkScheme,
            isDark: true,
            pureBlack: state.pureBlack,
          ),
          builder: (context, child) {
            if (!kIsWeb &&
                defaultTargetPlatform == TargetPlatform.windows &&
                child != null) {
              return ExcludeSemantics(child: child);
            }
            return child ?? const SizedBox.shrink();
          },
          home: AnimatedSplashGate(
            child: showBootstrap
                ? BootstrapScreen(
                    onContinue: () => setState(() => _dismissedBootstrap = true),
                  )
                : const HomeShell(),
          ),
        );
      },
    );
  }
}
