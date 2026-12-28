import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:roamforge/core/app_state.dart';
import 'package:roamforge/core/security/hybrid_encrypted_store.dart';
import 'package:roamforge/mcp/mcp_server.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('RoamForgeMcpServer handles initialize, tool toggles, and status call', () async {
    SharedPreferences.setMockInitialValues({});
    final store = HybridEncryptedStore(seedBackend: InMemoryRootSeedBackend());
    await store.init();
    final state = AppState(store: store);
    await state.init();

    final server = RoamForgeMcpServer(state);
    await server.start(port: 0);
    final url = Uri.parse(server.endpointUrl);

    try {
      // 1. initialize
      final initRes = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': 'initialize'}),
      );
      expect(initRes.statusCode, 200);
      final initBody = jsonDecode(initRes.body) as Map<String, dynamic>;
      expect((initBody['result'] as Map)['serverInfo']['name'], 'roamforge-mcp');

      // 2. tools/list excludes disabled-by-default send_gcode
      final listRes = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'}),
      );
      final listBody = jsonDecode(listRes.body) as Map<String, dynamic>;
      final toolNames = ((listBody['result'] as Map)['tools'] as List)
          .map((t) => (t as Map)['name'] as String)
          .toSet();
      expect(toolNames.contains('get_printer_status'), isTrue);
      expect(toolNames.contains('send_gcode'), isFalse);

      // 3. calling disabled tool returns error
      final blockedRes = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'jsonrpc': '2.0',
          'id': 3,
          'method': 'tools/call',
          'params': {
            'name': 'send_gcode',
            'arguments': {'script': 'G28'},
          },
        }),
      );
      final blockedBody = jsonDecode(blockedRes.body) as Map<String, dynamic>;
      expect(blockedBody['error'], isNotNull);

      // 4. get_printer_status returns JSON snapshot
      final statusRes = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'jsonrpc': '2.0',
          'id': 4,
          'method': 'tools/call',
          'params': {'name': 'get_printer_status', 'arguments': {}},
        }),
      );
      final statusBody = jsonDecode(statusRes.body) as Map<String, dynamic>;
      expect((statusBody['result'] as Map)['isError'], isFalse);
    } finally {
      await server.stop();
      state.dispose();
    }
  });
}
