import 'package:flutter/material.dart';

Route<T> powerampPlayerRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    opaque: true,
    transitionDuration: const Duration(milliseconds: 380),
    reverseTransitionDuration: const Duration(milliseconds: 300),
    pageBuilder: (context, animation, secondaryAnimation) => page,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curve = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      final slide = Tween<Offset>(
        begin: const Offset(0, 0.14),
        end: Offset.zero,
      ).animate(curve);
      final scale = Tween<double>(begin: 0.96, end: 1.0).animate(curve);
      return FadeTransition(
        opacity: curve,
        child: SlideTransition(
          position: slide,
          child: ScaleTransition(
            scale: scale,
            child: RepaintBoundary(child: child),
          ),
        ),
      );
    },
  );
}
