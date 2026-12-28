import '../core/app_state.dart';

class McpToolDef {
  final String name;
  final String label;
  final String description;
  final bool defaultEnabled;
  final Map<String, dynamic> inputSchema;

  const McpToolDef({
    required this.name,
    required this.label,
    required this.description,
    this.defaultEnabled = true,
    required this.inputSchema,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'description': description,
        'inputSchema': inputSchema,
      };
}

const List<McpToolDef> kMcpTools = [];

/// Web stub: browser builds cannot host a local HTTP MCP server.
/// The RoamForge server container exposes `POST /mcp` directly.
class RoamForgeMcpServer {
  final AppState appState;

  RoamForgeMcpServer(this.appState);

  bool get isRunning => false;

  String get endpointUrl => '';

  Future<void> start({int? port}) async {}

  Future<void> stop() async {}
}
