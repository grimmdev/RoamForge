import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<String> sendTcpLine(String host, int port, String command) async {
  final socket = await Socket.connect(
    host,
    port,
    timeout: const Duration(seconds: 4),
  );
  try {
    socket.write('$command\r\n');
    await socket.flush();
    final chunks = <int>[];
    await socket.timeout(const Duration(seconds: 3)).forEach(chunks.addAll);
    return utf8.decode(chunks, allowMalformed: true).trim();
  } on TimeoutException {
    return 'OK (no response body)';
  } finally {
    socket.destroy();
  }
}
