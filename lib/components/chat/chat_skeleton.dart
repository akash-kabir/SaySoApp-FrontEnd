import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart' show BuildContextColors;

enum _Shape { people, messages, media, details, count }

/// Show a quiet placeholder only if the initial lookup outlasts a fast cache hit.
class ChatSkeleton extends StatelessWidget {
  const ChatSkeleton.people({super.key}) : _shape = _Shape.people;
  const ChatSkeleton.messages({super.key}) : _shape = _Shape.messages;
  const ChatSkeleton.media({super.key}) : _shape = _Shape.media;
  const ChatSkeleton.details({super.key}) : _shape = _Shape.details;
  const ChatSkeleton.count({super.key}) : _shape = _Shape.count;

  final _Shape _shape;

  @override
  Widget build(BuildContext context) {
    final tint = context.colors.textPrimary.withValues(alpha: .085);
    Widget block(double height, {double? width, double radius = 18}) =>
        Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: tint,
            borderRadius: BorderRadius.circular(radius),
          ),
        );
    Widget line(double fraction, double height) =>
        FractionallySizedBox(widthFactor: fraction, child: block(height));

    final columns = (MediaQuery.sizeOf(context).width / 140).round().clamp(
      3,
      8,
    );
    final child = switch (_shape) {
      _Shape.people => ListView.builder(
        primary: false,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        itemCount: 4,
        itemBuilder: (_, i) => ListTile(
          leading: block(46, width: 46, radius: 23),
          title: Align(
            alignment: Alignment.centerLeft,
            child: line(i.isEven ? .55 : .4, 12),
          ),
          subtitle: Align(alignment: Alignment.centerLeft, child: line(.32, 9)),
        ),
      ),
      _Shape.messages => ListView(
        primary: false,
        physics: const NeverScrollableScrollPhysics(),
        reverse: true,
        padding: const EdgeInsets.all(14),
        children: [
          for (final width in [.52, .36, .65])
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Align(
                alignment: width == .36
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: line(width, 36),
              ),
            ),
        ],
      ),
      _Shape.media => GridView.count(
        primary: false,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        crossAxisCount: columns,
        crossAxisSpacing: 4,
        mainAxisSpacing: 4,
        children: List.generate(
          columns * 2,
          (_) => block(double.infinity, radius: 8),
        ),
      ),
      _Shape.details => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [block(56), const SizedBox(height: 16), block(48)],
        ),
      ),
      _Shape.count => block(12, width: 22),
    };
    return Semantics(
      label: switch (_shape) {
        _Shape.people => 'Loading people',
        _Shape.messages => 'Loading messages',
        _Shape.media => 'Loading shared media',
        _Shape.details => 'Loading group details',
        _Shape.count => 'Loading count',
      },
      excludeSemantics: true,
      child: IgnorePointer(
        child: MediaQuery.disableAnimationsOf(context)
            ? child
            : TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 280),
                curve: const Interval(.45, 1, curve: Curves.easeOut),
                builder: (_, opacity, child) =>
                    Opacity(opacity: opacity, child: child),
                child: child,
              ),
      ),
    );
  }
}
