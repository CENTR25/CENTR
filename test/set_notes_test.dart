import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/utils/set_notes.dart';

void main() {
  test('cleanSetNote trims, drops blanks and caps length', () {
    expect(cleanSetNote(null), isNull);
    expect(cleanSetNote('   '), isNull);
    expect(cleanSetNote('  ok '), 'ok');
    expect(cleanSetNote('x' * 600)!.length, kMaxSetNoteLength);
  });

  test('setNoteOf tolerates missing column and odd shapes', () {
    expect(setNoteOf(null, 'e1', 1), isNull);
    expect(setNoteOf({'e1': 'bad'}, 'e1', 1), isNull);
    expect(
        setNoteOf({
          'e1': {'1': 'pesado', '2': ' '}
        }, 'e1', 1),
        'pesado');
    expect(
        setNoteOf({
          'e1': {'2': ' '}
        }, 'e1', 2),
        isNull);
  });

  test('sessionHasNotes', () {
    expect(sessionHasNotes({}), isFalse);
    expect(sessionHasNotes({'set_notes': {}}), isFalse);
    expect(
        sessionHasNotes({
          'set_notes': {
            'e1': {'1': ''}
          }
        }),
        isFalse);
    expect(
        sessionHasNotes({
          'set_notes': {
            'e1': {'3': 'Rodilla'}
          }
        }),
        isTrue);
  });

  test('buildSetNotes keys by exercise id and drops blanks', () {
    final ids = {0: 'e0', 1: 'e1'};
    expect(
        buildSetNotes({
          0: {1: ' nota ', 2: ''},
          1: {1: '  '},
          5: {1: 'sin id'},
        }, (p) => ids[p]),
        {
          'e0': {'1': 'nota'},
        });
    expect(buildSetNotes({}, (p) => 'x'), isEmpty);
  });

  test('previousSetNote reads the newest session that logged the exercise',
      () {
    final sessions = <Map<String, dynamic>>[
      // Newest: other exercise only.
      {
        'set_logs': {
          'e2': {'1': 50}
        },
      },
      {
        'set_logs': {
          'e1': {'1': 40, '2': 42}
        },
        'set_notes': {
          'e1': {'2': 'Costó la última'}
        },
      },
      {
        'set_logs': {
          'e1': {'1': 38}
        },
        'set_notes': {
          'e1': {'1': 'vieja'}
        },
      },
    ];
    expect(previousSetNote(sessions, 'e1', 2), 'Costó la última');
    // The newest session that logged e1 has no note for set 1: no hint.
    expect(previousSetNote(sessions, 'e1', 1), isNull);
    expect(previousSetNote(sessions, 'e9', 1), isNull);
  });
}
