import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/services/student_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _SignedInStudentService extends StudentService {
  _SignedInStudentService(super.client);

  @override
  String? get currentUserId => 'user-1';
}

void main() {
  test('intake height lands on athletes, where Mi perfil reads it', () async {
    final writes = <(String table, Map<String, dynamic> body)>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final raw = await utf8.decodeStream(request);
      if (request.method != 'GET') {
        final body = jsonDecode(raw);
        if (body is Map<String, dynamic>) {
          writes.add((request.uri.pathSegments.last, body));
        }
      }
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode([
          {'id': 'athlete-1'}
        ]));
      await request.response.close();
    });
    final client =
        SupabaseClient('http://127.0.0.1:${server.port}', 'anon');
    addTearDown(client.dispose);

    await _SignedInStudentService(client)
        .submitIntake({'height_cm': '156', 'weight_kg': '59.8'});

    final heights = [
      for (final (table, body) in writes)
        for (final key in ['height_cm', 'current_height'])
          if (body.containsKey(key)) (table, key, body[key]),
    ];
    expect(heights, [('athletes', 'height_cm', 156)]);
    expect(
      writes.where((w) => w.$1 == 'body_progress').single.$2['body_weight'],
      59.8,
    );
  });
}
