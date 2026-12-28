import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:roamforge/core/app_state.dart';
import 'package:roamforge/core/app_updater.dart';
import 'package:roamforge/core/dependency_manager.dart';
import 'package:roamforge/core/security/hybrid_encrypted_store.dart';
import 'package:roamforge/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('AppUpdater.isNewerVersion compares semver correctly', () {
    expect(AppUpdater.isNewerVersion('v1.0.1', '1.0.0'), isTrue);
    expect(AppUpdater.isNewerVersion('v1.2.0', '1.1.9'), isTrue);
    expect(AppUpdater.isNewerVersion('v1.0.0', '1.0.0'), isFalse);
    expect(AppUpdater.isNewerVersion('1.0.0', '1.0.1'), isFalse);
  });

  test('HybridEncryptedStore encrypts and decrypts with X-Wing + AES-256-GCM', () async {
    SharedPreferences.setMockInitialValues({});
    final store = HybridEncryptedStore(seedBackend: InMemoryRootSeedBackend());
    await store.init();

    await store.writeString('printer_secret', 'checkcode-9988');
    final prefs = await SharedPreferences.getInstance();

    // Ensure plaintext is never persisted.
    expect(prefs.getString('printer_secret'), isNull);
    final raw = prefs.getString('rf_enc_v1:printer_secret');
    expect(raw, isNotNull);
    expect(raw!.contains('checkcode-9988'), isFalse);

    // Ensure round-trip decrypt succeeds.
    expect(await store.readString('printer_secret'), 'checkcode-9988');

    // Ensure AAD binding blocks swapping ciphertexts across keys.
    await prefs.setString('rf_enc_v1:other_key', raw);
    await expectLater(store.readString('other_key'), throwsA(anything));
  });

  testWidgets('RoamForge shows first-run bootstrap then empty dashboard', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = HybridEncryptedStore(seedBackend: InMemoryRootSeedBackend());
    await store.init();
    final appState = AppState(store: store);
    final deps = DependencyManager(store: store);
    await appState.init();
    await deps.init(autoCheck: false);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: appState),
          ChangeNotifierProvider.value(value: deps),
        ],
        child: const RoamForgeApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Welcome to RoamForge'), findsOneWidget);
    expect(find.text('FlashForge Profile Bundle'), findsOneWidget);
    expect(find.text('OrcaSlicer Backend (Server / Optional CLI)'), findsOneWidget);

    await tester.tap(find.text('Skip for Now'));
    await tester.pumpAndSettle();

    expect(find.text('Add Printer'), findsOneWidget);
    expect(find.text('No printer selected'), findsOneWidget);
  });
}
