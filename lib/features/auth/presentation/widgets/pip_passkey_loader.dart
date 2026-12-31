import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../pip/pip.dart';

class PipPasskeyLoader extends StatefulWidget {
  final String message;
  final String task;

  const PipPasskeyLoader({
    super.key,
    required this.message,
    required this.task,
  });

  @override
  State<PipPasskeyLoader> createState() => _PipPasskeyLoaderState();
}

class _PipPasskeyLoaderState extends State<PipPasskeyLoader> {
  late final PipController _controller;

  @override
  void initState() {
    super.initState();
    _controller = PipController(
      shape: 'cloud',
      palette: 'white',
      transparentEyes: true,
    );
    _controller.setTask(widget.task);
  }

  @override
  void didUpdateWidget(PipPasskeyLoader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.task != widget.task) {
      _controller.setTask(widget.task);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            color: Colors.black.withValues(alpha: 0.55),
            alignment: Alignment.center,
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Builder(
                    builder: (context) {
                      final screenSize = MediaQuery.sizeOf(context);
                      final scale = (screenSize.width / 360.0)
                          .clamp(0.0, screenSize.height / 780.0);
                      final pipSize = (210.0 * scale).clamp(140.0, 260.0);
                      return Pip(controller: _controller, size: pipSize);
                    },
                  ),
                  Transform.translate(
                    offset: const Offset(0, -14),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: Text(
                        widget.message,
                        key: ValueKey(widget.message),
                        textAlign: TextAlign.center,
                        style: GoogleFonts.syne(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
