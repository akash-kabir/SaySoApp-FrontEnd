import 'package:flutter/cupertino.dart';

/// Keep the native edge gesture and the avatar flight on the same animation.
class ChatPageRoute<T> extends CupertinoPageRoute<T> {
  ChatPageRoute({required super.builder, super.settings});

  @override
  Duration get transitionDuration => const Duration(milliseconds: 300);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 250);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return super.buildTransitions(
      context,
      animation,
      secondaryAnimation,
      FadeTransition(
        opacity: animation.drive(
          CurveTween(curve: const Interval(0, .55, curve: Curves.easeOut)),
        ),
        child: child,
      ),
    );
  }
}

class ChatPage extends Page<void> {
  const ChatPage({required this.child, super.key});

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) => ChatPageRoute(
    settings: this,
    builder: (context) => (ModalRoute.of(context)!.settings as ChatPage).child,
  );
}
