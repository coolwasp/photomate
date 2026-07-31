import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// 匀速向目标进度靠拢，避免进度条跳动。
class SmoothProgressBar extends StatefulWidget {
  const SmoothProgressBar({
    super.key,
    required this.value,
    this.minHeight = 8,
    this.backgroundColor,
    this.valueColor,
    this.onDisplayValueChanged,
  });

  final double value;
  final double minHeight;
  final Color? backgroundColor;
  final Color? valueColor;
  final ValueChanged<double>? onDisplayValueChanged;

  /// 每秒增长的进度比例（0~1），约 0.12 表示 8 秒走满整条。
  static const double progressSpeedPerSecond = 0.12;

  @override
  State<SmoothProgressBar> createState() => _SmoothProgressBarState();
}

class _SmoothProgressBarState extends State<SmoothProgressBar>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;
  double _displayed = 0;
  double _target = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this);
    _target = widget.value.clamp(0.0, 1.0);
    _displayed = _target;
    _animation = AlwaysStoppedAnimation(_displayed);
    _controller.addListener(_handleTick);
  }

  @override
  void didUpdateWidget(SmoothProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _animateTo(widget.value.clamp(0.0, 1.0));
  }

  void _animateTo(double nextTarget) {
    if (nextTarget <= _displayed) {
      _target = nextTarget.clamp(0.0, 1.0);
      return;
    }

    _target = nextTarget.clamp(0.0, 1.0);
    final delta = _target - _displayed;
    final durationMs =
        (delta / SmoothProgressBar.progressSpeedPerSecond * 1000).round().clamp(
              120,
              8000,
            );

    _animation = Tween<double>(begin: _displayed, end: _target).animate(
      CurvedAnimation(
        parent: _controller,
        curve: Curves.linear,
      ),
    );

    _controller
      ..duration = Duration(milliseconds: durationMs)
      ..forward(from: 0);
  }

  void _handleTick() {
    final next = _animation.value.clamp(0.0, 1.0);
    if ((next - _displayed).abs() < 0.0001) return;
    setState(() => _displayed = next);
    widget.onDisplayValueChanged?.call(_displayed);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_handleTick)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: LinearProgressIndicator(
        value: _displayed.clamp(0.0, 1.0),
        minHeight: widget.minHeight,
        backgroundColor: widget.backgroundColor ?? AppTheme.dividerWarm,
        valueColor: AlwaysStoppedAnimation<Color>(
          widget.valueColor ?? AppTheme.primaryWarm,
        ),
      ),
    );
  }
}
