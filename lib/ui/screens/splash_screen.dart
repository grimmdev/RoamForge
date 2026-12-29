import 'package:material_ui/material_ui.dart';

/// Smooth animated splash overlay matching the native Android `#121216` launch
/// background, fading and scaling cleanly into the app content.
class AnimatedSplashGate extends StatefulWidget {
  final Widget child;

  const AnimatedSplashGate({super.key, required this.child});

  @override
  State<AnimatedSplashGate> createState() => _AnimatedSplashGateState();
}

class _AnimatedSplashGateState extends State<AnimatedSplashGate>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _scale;
  late final Animation<double> _opacity;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
    _scale = Tween<double>(begin: 0.86, end: 1.0).animate(
      CurvedAnimation(parent: _ctrl, curve: const Interval(0.0, 0.55, curve: Curves.easeOutBack)),
    );
    _opacity = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(parent: _ctrl, curve: const Interval(0.55, 1.0, curve: Curves.easeOut)),
    );
    _ctrl.forward().whenComplete(() {
      if (mounted) setState(() => _done = true);
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return widget.child;

    return Stack(
      children: [
        widget.child,
        AnimatedBuilder(
          animation: _ctrl,
          builder: (ctx, _) => IgnorePointer(
            ignoring: _opacity.value < 0.05,
            child: Opacity(
              opacity: _opacity.value,
              child: ColoredBox(
                color: const Color(0xFF121216),
                child: Center(
                  child: ScaleTransition(
                    scale: _scale,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(28),
                      child: Image.asset(
                        'assets/roamforge_icon.png',
                        width: 112,
                        height: 112,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
