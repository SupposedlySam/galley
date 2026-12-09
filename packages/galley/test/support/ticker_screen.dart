import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// What a screen's controller does with its periodic timer when the screen goes. The ticker has
/// the cadence of an audio position ticker.
enum TimerEnding {
  /// Cancels in `dispose`, as a well-behaved State does.
  inDispose,

  /// Cancels one zero-length tick after `dispose`, as a controller whose teardown is scheduled.
  nextTick,

  /// Cancels from an `async` teardown that awaits a short delay first.
  asyncTeardown,

  /// Never cancels: a real leak.
  never,
}

/// A screen that owns a 16 ms periodic timer and ends it as [ending] says.
class TickerScreen extends StatefulWidget {
  const TickerScreen(this.ending, {super.key});

  final TimerEnding ending;

  @override
  State<TickerScreen> createState() => _TickerScreenState();
}

class _TickerScreenState extends State<TickerScreen> {
  late final Timer _ticker;
  var _ticks = 0;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(milliseconds: 16), (_) => _ticks++);
  }

  @override
  void dispose() {
    switch (widget.ending) {
      case TimerEnding.inDispose:
        _ticker.cancel();
      case TimerEnding.nextTick:
        Timer(Duration.zero, _ticker.cancel);
      case TimerEnding.asyncTeardown:
        unawaited(_stop());
      case TimerEnding.never:
        break;
    }
    super.dispose();
  }

  Future<void> _stop() async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    _ticker.cancel();
  }

  @override
  Widget build(BuildContext context) => Scaffold(body: Center(child: Text('ticker $_ticks')));
}

/// A screen whose teardown starts three timers as it goes: on the next tick, 150 ms on, and
/// 500 ms on. [onEnded] hears each as it fires.
class TeardownTimers extends StatefulWidget {
  const TeardownTimers({required this.onEnded, super.key});

  final void Function(String) onEnded;

  @override
  State<TeardownTimers> createState() => _TeardownTimersState();
}

class _TeardownTimersState extends State<TeardownTimers> {
  @override
  void dispose() {
    final onEnded = widget.onEnded;
    Timer(Duration.zero, () => onEnded('next tick'));
    Timer(const Duration(milliseconds: 150), () => onEnded('within the bound'));
    Timer(const Duration(milliseconds: 500), () => onEnded('past the bound'));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}
