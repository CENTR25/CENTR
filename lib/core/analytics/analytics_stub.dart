/// Non-web stub: android/ios builds have no GTM dataLayer, so every call is a
/// no-op. Same API as analytics_web.dart.
class Analytics {
  const Analytics._();

  static void trainerSignUp() {}
  static void firstStudent() {}
  static void routineAssigned() {}
  static void studentSession() {}
  static void purchase({
    required num value,
    required String currency,
    required String plan,
  }) {}
}
