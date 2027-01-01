import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;

/// Cross-platform pure-Dart MJPEG stream viewer (Android, Windows, Linux).
/// Parses JPEG SOI (`0xFF 0xD8`) to EOI (`0xFF 0xD9`) frames directly from an
/// HTTP `multipart/x-mixed-replace` stream without requiring native codecs.
///
/// When [touchBaseUrl] is provided (e.g. Z-Mod's `/screen/touch`), pointer
/// taps and drags are mapped to `[touchWidth] x [touchHeight]` coordinates and
/// sent sequentially with coalesced `move` events (matching Z-Mod's protocol).
class MjpegCameraView extends StatefulWidget {
  final String streamUrl;
  final String? label;
  final String? touchBaseUrl;
  final int touchWidth;
  final int touchHeight;
  final bool fullscreen;

  const MjpegCameraView({
    super.key,
    required this.streamUrl,
    this.label,
    this.touchBaseUrl,
    this.touchWidth = 800,
    this.touchHeight = 480,
    this.fullscreen = false,
  });

  @override
  State<MjpegCameraView> createState() => _MjpegCameraViewState();
}

class _MjpegCameraViewState extends State<MjpegCameraView>
    with WidgetsBindingObserver {
  static const int _tapThresholdPx = 8;

  http.Client? _client;
  StreamSubscription<List<int>>? _sub;
  Uint8List? _frame;
  String? _error;
  bool _connecting = true;
  bool _pausedForFullscreen = false;
  bool _pausedForLifecycle = false;
  bool _pausedForTab = false;
  bool _initialStreamStarted = false;

  bool get _canStream =>
      !_pausedForFullscreen && !_pausedForLifecycle && !_pausedForTab;

  // Touch forwarding queue (matches Z-Mod /screen/ JS implementation)
  final List<String> _touchQueue = [];
  bool _touchBusy = false;
  bool _dragging = false;
  bool _moved = false;
  int _startX = 0;
  int _startY = 0;
  int _lastX = 0;
  int _lastY = 0;
  DateTime _lastMoveSent = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _moveTimer;
  final http.Client _touchClient = http.Client();

  bool get _isInteractive =>
      widget.touchBaseUrl != null && widget.touchBaseUrl!.isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (!_initialStreamStarted) {
      _initialStreamStarted = true;
      _pausedForTab = !visible;
      if (_canStream) {
        _startStream();
      }
      return;
    }
    if (!visible && !_pausedForTab) {
      _pausedForTab = true;
      _stopStream();
    } else if (visible && _pausedForTab) {
      _pausedForTab = false;
      if (_canStream && mounted) {
        _startStream();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (!_pausedForLifecycle) {
        _pausedForLifecycle = true;
        _stopStream();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_pausedForLifecycle) {
        _pausedForLifecycle = false;
        if (_canStream && mounted) {
          _startStream();
        }
      }
    }
  }

  @override
  void didUpdateWidget(covariant MjpegCameraView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.streamUrl != widget.streamUrl) {
      _stopStream();
      if (_canStream) {
        _startStream();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _moveTimer?.cancel();
    _stopStream();
    _touchClient.close();
    super.dispose();
  }

  void _stopStream() {
    _sub?.cancel();
    _sub = null;
    _client?.close();
    _client = null;
  }

  Future<void> _startStream() async {
    setState(() {
      _connecting = true;
      _error = null;
      _frame = null;
    });

    final client = http.Client();
    _client = client;

    try {
      final req = http.Request('GET', Uri.parse(widget.streamUrl));
      final res = await client.send(req).timeout(const Duration(seconds: 6));
      if (res.statusCode >= 300) {
        if (!mounted) return;
        setState(() {
          _connecting = false;
          _error = 'HTTP ${res.statusCode}';
        });
        return;
      }

      final buffer = <int>[];
      var inFrame = false;

      _sub = res.stream.listen(
        (chunk) {
          for (var i = 0; i < chunk.length; i++) {
            final b = chunk[i];
            if (!inFrame) {
              buffer.add(b);
              final len = buffer.length;
              if (len >= 2 && buffer[len - 2] == 0xFF && buffer[len - 1] == 0xD8) {
                buffer
                  ..clear()
                  ..add(0xFF)
                  ..add(0xD8);
                inFrame = true;
              } else if (len > 4096) {
                buffer.removeRange(0, len - 2);
              }
            } else {
              buffer.add(b);
              final len = buffer.length;
              if (len >= 2 && buffer[len - 2] == 0xFF && buffer[len - 1] == 0xD9) {
                final jpeg = Uint8List.fromList(buffer);
                buffer.clear();
                inFrame = false;
                if (mounted) {
                  setState(() {
                    _frame = jpeg;
                    _connecting = false;
                    _error = null;
                  });
                }
              } else if (len > 5 * 1024 * 1024) {
                buffer.clear();
                inFrame = false;
              }
            }
          }
        },
        onError: (_) {
          if (!mounted) return;
          setState(() {
            _connecting = false;
            _error = 'Stream lost';
          });
        },
        onDone: () {
          if (!mounted) return;
          if (_frame == null) {
            setState(() {
              _connecting = false;
              _error = 'Stream ended';
            });
          }
        },
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _connecting = false;
        _error = 'Could not connect to stream';
      });
    }
  }

  (int, int)? _mapCoords(Offset localPos, Size boxSize) {
    final targetW = widget.touchWidth.toDouble();
    final targetH = widget.touchHeight.toDouble();
    final imgRatio = targetW / targetH;
    final boxRatio = boxSize.width / boxSize.height;

    var drawW = boxSize.width;
    var drawH = boxSize.height;
    var offsetX = 0.0;
    var offsetY = 0.0;

    if (boxRatio > imgRatio) {
      drawW = boxSize.height * imgRatio;
      offsetX = (boxSize.width - drawW) / 2;
    } else {
      drawH = boxSize.width / imgRatio;
      offsetY = (boxSize.height - drawH) / 2;
    }

    final cx = localPos.dx - offsetX;
    final cy = localPos.dy - offsetY;
    final x = (cx * (targetW / drawW)).round();
    final y = (cy * (targetH / drawH)).round();
    if (x >= 0 && x <= widget.touchWidth && y >= 0 && y <= widget.touchHeight) {
      return (x, y);
    }
    return null;
  }

  void _enqueueTouch(String url) {
    final movePrefix = '${widget.touchBaseUrl}?act=move';
    if (url.startsWith(movePrefix) &&
        _touchQueue.isNotEmpty &&
        _touchQueue.last.startsWith(movePrefix)) {
      _touchQueue[_touchQueue.length - 1] = url;
    } else {
      _touchQueue.add(url);
    }
    _pumpTouchQueue();
  }

  Future<void> _pumpTouchQueue() async {
    if (_touchBusy) return;
    _touchBusy = true;
    while (_touchQueue.isNotEmpty) {
      final next = _touchQueue.removeAt(0);
      try {
        await _touchClient.get(Uri.parse(next)).timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    _touchBusy = false;
  }

  void _onPointerDown(PointerDownEvent e, Size size) {
    if (!_isInteractive || _frame == null) return;
    final mapped = _mapCoords(e.localPosition, size);
    if (mapped == null) return;
    _dragging = true;
    _moved = false;
    _startX = _lastX = mapped.$1;
    _startY = _lastY = mapped.$2;
    _enqueueTouch('${widget.touchBaseUrl}?act=down&x=$_startX&y=$_startY');
  }

  void _onPointerMove(PointerMoveEvent e, Size size) {
    if (!_isInteractive || !_dragging) return;
    final mapped = _mapCoords(e.localPosition, size);
    if (mapped == null) return;
    _lastX = mapped.$1;
    _lastY = mapped.$2;
    if ((_lastX - _startX).abs() + (_lastY - _startY).abs() >= _tapThresholdPx) {
      _moved = true;
    }
    if (_moveTimer != null) return;
    final elapsed = DateTime.now().difference(_lastMoveSent).inMilliseconds;
    final delay = 50 - elapsed;
    if (delay <= 0) {
      _lastMoveSent = DateTime.now();
      _enqueueTouch('${widget.touchBaseUrl}?act=move&x=$_lastX&y=$_lastY');
    } else {
      _moveTimer = Timer(Duration(milliseconds: delay), () {
        _moveTimer = null;
        if (!_dragging) return;
        _lastMoveSent = DateTime.now();
        _enqueueTouch('${widget.touchBaseUrl}?act=move&x=$_lastX&y=$_lastY');
      });
    }
  }

  void _onPointerUp(PointerUpEvent e) {
    if (!_isInteractive || !_dragging) return;
    _dragging = false;
    _moveTimer?.cancel();
    _moveTimer = null;
    final tapParam = _moved ? '' : '&tap=1';
    _enqueueTouch('${widget.touchBaseUrl}?act=up&x=$_lastX&y=$_lastY$tapParam');
  }

  void _onPointerCancel(PointerCancelEvent e) {
    if (!_isInteractive || !_dragging) return;
    _dragging = false;
    _moveTimer?.cancel();
    _moveTimer = null;
    _enqueueTouch('${widget.touchBaseUrl}?act=up&x=$_lastX&y=$_lastY');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final aspectRatio = _isInteractive
        ? widget.touchWidth / widget.touchHeight
        : 16 / 9;

    final viewport = LayoutBuilder(
      builder: (context, constraints) {
        final boxSize = Size(constraints.maxWidth, constraints.maxHeight);
        return Stack(
          fit: StackFit.expand,
          children: [
            Container(color: scheme.surfaceContainerLowest),
            if (_frame != null)
              Listener(
                onPointerDown: (e) => _onPointerDown(e, boxSize),
                onPointerMove: (e) => _onPointerMove(e, boxSize),
                onPointerUp: _onPointerUp,
                onPointerCancel: _onPointerCancel,
                child: MouseRegion(
                  cursor: _isInteractive
                      ? SystemMouseCursors.click
                      : MouseCursor.defer,
                  child: RepaintBoundary(
                    child: Image.memory(
                      _frame!,
                      fit: _isInteractive ? BoxFit.contain : BoxFit.cover,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
              )
            else if (_connecting)
              const Center(child: CircularProgressIndicator())
            else
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _isInteractive
                          ? Icons.tv_off_outlined
                          : Icons.videocam_off_outlined,
                      size: 32,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _error ?? 'No feed available',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 6),
                    FilledButton.tonalIcon(
                      onPressed: () {
                        _stopStream();
                        _startStream();
                      },
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            // Live badge overlay
            Positioned(
              top: 10,
              left: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _isInteractive ? Icons.touch_app_rounded : Icons.circle,
                      size: _isInteractive ? 13 : 8,
                      color: _frame != null ? scheme.primary : scheme.tertiary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _isInteractive
                          ? (widget.label ?? 'Screen')
                          : (widget.label ?? 'Camera'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 6,
              right: 6,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!widget.fullscreen)
                    IconButton.filledTonal(
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black54,
                        foregroundColor: Colors.white,
                      ),
                      tooltip: 'Expand view',
                      onPressed: () async {
                        setState(() => _pausedForFullscreen = true);
                        _stopStream();
                        // Give single-stream printer cameras a moment to release the socket.
                        await Future<void>.delayed(const Duration(milliseconds: 120));
                        if (!context.mounted) return;
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (ctx) => Scaffold(
                              backgroundColor: Colors.black,
                              appBar: AppBar(
                                backgroundColor: Colors.black,
                                foregroundColor: Colors.white,
                                title: Text(widget.label ?? 'Live View'),
                              ),
                              body: SafeArea(
                                child: Center(
                                  child: MjpegCameraView(
                                    streamUrl: widget.streamUrl,
                                    label: widget.label,
                                    touchBaseUrl: widget.touchBaseUrl,
                                    touchWidth: widget.touchWidth,
                                    touchHeight: widget.touchHeight,
                                    fullscreen: true,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                        if (!mounted) return;
                        setState(() => _pausedForFullscreen = false);
                        _startStream();
                      },
                      icon: const Icon(Icons.open_in_full_rounded, size: 18),
                    ),
                  IconButton.filledTonal(
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black54,
                      foregroundColor: Colors.white,
                    ),
                    tooltip: 'Reconnect stream',
                    onPressed: () {
                      _stopStream();
                      _startStream();
                    },
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );

    if (widget.fullscreen) {
      return AspectRatio(aspectRatio: aspectRatio, child: viewport);
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 230),
        child: AspectRatio(
          aspectRatio: aspectRatio,
          child: viewport,
        ),
      ),
    );
  }
}
