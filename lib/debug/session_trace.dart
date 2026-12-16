import 'package:flutter/foundation.dart';

/// Development-only lifecycle tracing for reproducing navigation/persistence
/// races. Profile builds keep the trace; release builds do not.
void sessionTrace(String event, [Map<String, Object?> fields = const {}]) {
  if (kReleaseMode) return;
  final details = fields.entries.map((e) => '${e.key}=${e.value}').join(' ');
  debugPrint('[session] $event${details.isEmpty ? '' : ' $details'}');
}
