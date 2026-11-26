import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../data/crash_reporter.dart';

/// Per-feature error isolation.
///
/// Wrap any screen (Cart, Order History, Catalog...) in a [FeatureBoundary].
/// If that feature throws - in build OR while loading data - only THIS
/// boundary is replaced by a clean dark-blue fallback card; the rest of the
/// app (navigation, other tabs, checkout) keeps working. A "Try Again"
/// button rebuilds just the failed feature.
///
/// How build errors are contained: when a widget throws during build,
/// Flutter itself swaps only the failing subtree for an ErrorWidget. We
/// override that ErrorWidget globally (see [installErrorWidgetBuilder])
/// with our styled fallback, which finds the nearest FeatureBoundary and
/// offers the retry button.
class FeatureBoundary extends StatefulWidget {
  final String feature;
  final Widget child;

  const FeatureBoundary({
    super.key,
    required this.feature,
    required this.child,
  });

  @override
  State<FeatureBoundary> createState() => _FeatureBoundaryState();
}

class _FeatureBoundaryState extends State<FeatureBoundary> {
  int _attempt = 0;

  void retry() {
    CrashReporter.log('feature "${widget.feature}" retried by user');
    if (mounted) setState(() => _attempt++);
  }

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(
      // Changing the key fully rebuilds the child - a clean slate for the
      // failed feature without touching the rest of the app.
      key: ValueKey('${widget.feature}#$_attempt'),
      child: widget.child,
    );
  }
}

/// Installs the global build-error fallback. Call once from main().
void installErrorWidgetBuilder() {
  ErrorWidget.builder = (FlutterErrorDetails details) {
    // Report every build failure to the admin console with the widget
    // name so the exact feature + line of code is visible there.
    CrashReporter.record(
      details.exception,
      details.stack ?? StackTrace.empty,
      feature: _featureName(details),
      silent: true,
    );
    return _BuildErrorView(details: details, feature: _featureName(details));
  };
}

String _featureName(FlutterErrorDetails details) {
  final ctx = '${details.context ?? ''} ${details.summary}';
  final m = RegExp(r'building (\w+)').firstMatch(ctx);
  return m?.group(1) ?? 'screen';
}

/// Dark-blue, user-friendly replacement for the grey crash screen.
class _BuildErrorView extends StatelessWidget {
  final FlutterErrorDetails details;
  final String feature;

  const _BuildErrorView({required this.details, required this.feature});

  @override
  Widget build(BuildContext context) {
    final boundary = context.findAncestorStateOfType<_FeatureBoundaryState>();
    return ErrorCard(
      feature: feature,
      message: 'This screen could not be shown, but the rest of the app '
          'keeps working. The issue was reported automatically.',
      onRetry: boundary?.retry,
    );
  }
}

/// The shared fallback card: also used directly by screens when their
/// async loading fails (pair with [CrashReporter.guard]).
class ErrorCard extends StatelessWidget {
  final String feature;
  final String? message;
  final VoidCallback? onRetry;

  const ErrorCard({
    super.key,
    required this.feature,
    this.message,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.bg,
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppColors.surface2,
              border: Border.all(color: AppColors.border, width: 1.5),
            ),
            child: const Icon(Icons.report_gmailerrorred,
                size: 34, color: AppColors.danger),
          ),
          const SizedBox(height: 16),
          Text(
            '$feature hit a snag',
            style: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: AppColors.text,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            message ??
                'This part could not load, but the rest of the app keeps '
                'working. The issue was reported automatically.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14.5,
              color: AppColors.textDim,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 18),
          if (onRetry != null)
            OutlinedButton.icon(
              onPressed: onRetry,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 46),
                padding: const EdgeInsets.symmetric(horizontal: 22),
              ),
              icon: const Icon(Icons.refresh, size: 20),
              label: const Text('Try Again'),
            ),
        ],
      ),
    );
  }
}

/// Reports uncaught zone errors (used by main's runZonedGuarded).
Future<void> reportZoneError(Object error, StackTrace stack) async {
  await CrashReporter.record(error, stack, feature: 'uncaught-zone');
}
