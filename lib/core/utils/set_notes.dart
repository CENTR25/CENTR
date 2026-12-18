/// Pure helpers for per-set student notes (workout_sessions.set_notes jsonb,
/// shaped like set_logs: `{exerciseId: {setNumber: "note"}}`).
library;

/// Matches the DB length check in add_set_notes_and_multi_dropset.sql.
const int kMaxSetNoteLength = 500;

/// Trimmed note, or null when blank. Longer text is cut to the DB limit.
String? cleanSetNote(String? raw) {
  final t = raw?.trim() ?? '';
  if (t.isEmpty) return null;
  return t.length > kMaxSetNoteLength ? t.substring(0, kMaxSetNoteLength) : t;
}

/// Note of [exerciseId] / [setNumber] in a session's `set_notes` value.
/// Tolerates missing column, nulls and non-string values (Supabase JS on web).
String? setNoteOf(Object? setNotes, String exerciseId, int setNumber) {
  if (setNotes is! Map) return null;
  final perEx = setNotes[exerciseId];
  if (perEx is! Map) return null;
  final v = perEx['$setNumber'];
  return v == null ? null : cleanSetNote(v.toString());
}

/// Does a workout_sessions row carry at least one note?
bool sessionHasNotes(Map<String, dynamic> session) {
  final notes = session['set_notes'];
  if (notes is! Map) return false;
  for (final perEx in notes.values) {
    if (perEx is Map && perEx.values.any((v) => cleanSetNote(v?.toString()) != null)) {
      return true;
    }
  }
  return false;
}

/// `{exerciseId: {"set": note}}` for the DB from in-memory
/// `{exercisePosition: {set: note}}`. Blank notes and unknown ids are dropped,
/// so the result is empty when there is nothing to save.
Map<String, Map<String, String>> buildSetNotes(
  Map<int, Map<int, String>> notes,
  String? Function(int exercisePosition) exerciseIdFor,
) {
  final out = <String, Map<String, String>>{};
  notes.forEach((pos, perSet) {
    final id = exerciseIdFor(pos);
    if (id == null) return;
    final m = <String, String>{};
    perSet.forEach((set, raw) {
      final n = cleanSetNote(raw);
      if (n != null) m['$set'] = n;
    });
    if (m.isNotEmpty) out[id] = m;
  });
  return out;
}

/// Last time's note for [exerciseId] / [setNumber]: looks at the newest
/// session (of [sessionsNewestFirst]) that logged this exercise, so an old
/// note doesn't resurface after a session without one.
String? previousSetNote(
  List<Map<String, dynamic>> sessionsNewestFirst,
  String exerciseId,
  int setNumber,
) {
  for (final s in sessionsNewestFirst) {
    final logged = s['set_logs'];
    final hasLog = logged is Map && logged[exerciseId] is Map &&
        (logged[exerciseId] as Map).isNotEmpty;
    final note = setNoteOf(s['set_notes'], exerciseId, setNumber);
    if (hasLog || note != null) return note;
  }
  return null;
}
