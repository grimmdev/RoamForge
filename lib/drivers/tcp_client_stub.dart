Future<String> sendTcpLine(String host, int port, String command) async {
  throw UnsupportedError(
    'Direct TCP sockets are not supported in the browser; use HTTP (:8898) or Moonraker.',
  );
}
