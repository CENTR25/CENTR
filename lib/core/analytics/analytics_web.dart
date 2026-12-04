// Only reachable on web via the conditional import in analytics.dart.
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Pushes marketing events to the Google Tag Manager `dataLayer` defined in
/// web/index.html. Call each method ONLY after the server confirmed the action.
///
/// Payloads must never contain PII (no names, emails or phone numbers) — that
/// is why every method takes no user data at all.
class Analytics {
  const Analytics._();

  /// A trainer finished signing up (first login after the admin's invitation).
  static void trainerSignUp() => _push({'event': 'sign_up'});

  /// The trainer's first student joined (first time only; caller guards it).
  static void firstStudent() => _push({'event': 'first_student'});

  /// The trainer assigned a routine to a student.
  static void routineAssigned() => _push({'event': 'routine_assigned'});

  /// A student saved a completed training session.
  static void studentSession() => _push({'event': 'student_session'});

  /// The trainer's plan payment was confirmed (server-side authorized).
  /// [value] is the plain amount (no separators or currency sign).
  static void purchase({
    required num value,
    required String currency,
    required String plan,
  }) =>
      _push({
        'event': 'purchase',
        'value': value,
        'currency': currency,
        'plan': plan,
      });

  static void _push(Map<String, Object> payload) {
    try {
      var layer = globalContext['dataLayer'];
      if (!layer.isA<JSArray>()) {
        layer = <JSAny?>[].toJS;
        globalContext['dataLayer'] = layer;
      }
      (layer as JSArray).callMethod('push'.toJS, payload.jsify());
    } catch (_) {
      // Analytics must never break the app.
    }
  }
}
