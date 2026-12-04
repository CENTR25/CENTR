@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/analytics/analytics.dart';

void main() {
  test('events land in window.dataLayer without PII', () {
    globalContext['dataLayer'] = <JSAny?>[].toJS;
    Analytics.trainerSignUp();
    Analytics.firstStudent();
    Analytics.routineAssigned();
    Analytics.studentSession();
    Analytics.purchase(value: 15000, currency: 'ARS', plan: 'Plan Pro');
    final layer = globalContext['dataLayer'] as JSArray;
    final events = layer.toDart
        .map((e) => (e as JSObject).dartify() as Map)
        .toList();
    expect(events.map((e) => e['event']), [
      'sign_up',
      'first_student',
      'routine_assigned',
      'student_session',
      'purchase',
    ]);
    expect(events.last['value'], 15000);
    expect(events.last['currency'], 'ARS');
    expect(events.last['plan'], 'Plan Pro');
    expect(events.first.keys, ['event']);
  });
}
