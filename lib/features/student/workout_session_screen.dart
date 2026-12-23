import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:audioplayers/audioplayers.dart';
import '../../core/theme/theme_redesign.dart';
import '../../core/utils/dropset.dart';
import '../../core/utils/set_notes.dart';
import '../../core/utils/superset_groups.dart';
import '../../services/student_service.dart';
import '../../services/active_workout_service.dart';
import '../../services/workout_draft_service.dart';
import '../../services/notification_service.dart';
import 'exercise_detail_screen.dart';
import 'student_meal_plan_screen.dart';
import 'student_workout_history_screen.dart';
import 'widgets/student_bottom_nav.dart';
import 'widgets/workout_summary_view.dart';
import '../../core/utils/billing_format.dart' show asStr;
import '../../core/utils/workout_summary.dart';

const _monthAbbr = [
  'ene', 'feb', 'mar', 'abr', 'may', 'jun',
  'jul', 'ago', 'sep', 'oct', 'nov', 'dic',
];

/// Workout Session Screen — PRGS navy/teal redesign (Figma). Guided workout:
/// per-set logging, rest timer, "Series de hoy" + edit modal. All timer/audio/
/// lifecycle/persistence logic is preserved from the original implementation.
class WorkoutSessionScreen extends ConsumerStatefulWidget {
  final Map<String, dynamic> routine;
  final List<Map<String, dynamic>> exercises;
  final int dayNumber;

  const WorkoutSessionScreen({
    super.key,
    required this.routine,
    required this.exercises,
    required this.dayNumber,
  });

  @override
  ConsumerState<WorkoutSessionScreen> createState() =>
      _WorkoutSessionScreenState();
}

class _WorkoutSessionScreenState extends ConsumerState<WorkoutSessionScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  // Workout state
  late List<Map<String, dynamic>> _orderedExercises;
  // Visit order as indices into _orderedExercises. Skipping an exercise moves
  // its index to the end here, so _orderedExercises (and the position-keyed
  // recorded/history maps) stay stable. _currentExerciseIndex is always
  // _visitOrder[_visitPos].
  late List<int> _visitOrder;
  int _visitPos = 0;
  int _currentExerciseIndex = 0;
  int _currentSet = 1;
  bool _draftRestored = false;
  // Superset blocks: positions in _orderedExercises, consecutive exercises
  // sharing a superset_group (a normal exercise is a block of one). Members of
  // a block are always contiguous in _visitOrder and _currentExerciseIndex is
  // always the block's first member.
  late List<List<int>> _blocks;
  bool _isResting = false;
  bool _isPaused = false;
  bool _isCountingDown = true;
  bool _isCompleted = false;
  int _countdownValue = 3;
  DateTime? _startTime;

  // Timers
  Timer? _restTimer;
  Timer? _countdownTimer;

  // Rest timer — wall-clock deadline is the source of truth so background /
  // lock-screen suspension never drifts. _restSecondsRemaining is a derived
  // display value recomputed each tick from the deadline, not a counter.
  DateTime? _restDeadline; // absolute moment the rest ends
  DateTime? _restPausedAt; // non-null while the timer is paused
  int _restSecondsRemaining = 0; // recomputed; kept for display / progress bar

  // Background tracking — only the rest-time stat needs background
  // reconciliation now that total elapsed is derived from wall-clock anchors.
  DateTime? _backgroundEnterTime;
  Duration _restElapsedAtBackground = Duration.zero;

  // Time tracking. Total session time is wall-clock based (now - startTime,
  // minus any paused spans) so it never drifts or jumps when the app is
  // backgrounded/minimized — see _totalElapsed.
  final Stopwatch _restStopwatch = Stopwatch();
  Duration _totalRestTime = Duration.zero;
  Duration _pausedAccumulated = Duration.zero; // total time spent paused
  DateTime? _pauseStartedAt; // non-null while the whole session is paused
  // Frozen snapshot captured at completion — null while the workout is live.
  Duration? _completedElapsed;
  Duration? _completedRestTime;

  // Anchor for the session duration, set when training (re)starts on THIS
  // screen open. Separate from _startTime (which may be restored from a draft
  // to the original start for `started_at`) so a draft resumed hours later
  // doesn't count the time the app was closed.
  DateTime? _elapsedAnchor;
  // Session time carried over from a restored draft.
  Duration _elapsedBeforeResume = Duration.zero;

  // Wall-clock session duration: time carried over from a restored draft plus
  // elapsed since the anchor minus paused spans.
  // Immune to background suspension because it measures, never counts.
  Duration get _totalElapsed {
    final anchor = _elapsedAnchor;
    if (anchor == null) return _elapsedBeforeResume;
    var elapsed = _elapsedBeforeResume +
        DateTime.now().difference(anchor) -
        _pausedAccumulated;
    if (_pauseStartedAt != null) {
      elapsed -= DateTime.now().difference(_pauseStartedAt!);
    }
    return elapsed.isNegative ? Duration.zero : elapsed;
  }

  // Audio — duck (lower) the athlete's music for the beep instead of pausing
  // it. iOS -> playback + duckOthers; Android -> gainTransientMayDuck. Web
  // ignores this and mixes by default. respectSilence:false so the timer alert
  // still fires on silent/vibrate in a loud gym.
  final AudioPlayer _audioPlayer = AudioPlayer()
    ..setAudioContext(
      AudioContextConfig(
        focus: AudioContextConfigFocus.duckOthers,
        respectSilence: false,
      ).build(),
    );

  // Animation
  late AnimationController _countdownController;
  late Animation<double> _scaleAnimation;

  // Weights and Reps tracking
  final TextEditingController _weightController = TextEditingController();
  final FocusNode _weightFocusNode = FocusNode();
  final TextEditingController _repsController = TextEditingController();
  final FocusNode _repsFocusNode = FocusNode();
  // Inputs for superset members after the first (blocks have at most
  // kMaxSupersetSize members, so two extra pairs cover every case).
  final List<TextEditingController> _extraWeightCtrls = [
    TextEditingController(),
    TextEditingController(),
  ];
  final List<TextEditingController> _extraRepsCtrls = [
    TextEditingController(),
    TextEditingController(),
  ];
  final List<FocusNode> _extraWeightFocus = [FocusNode(), FocusNode()];
  final List<FocusNode> _extraRepsFocus = [FocusNode(), FocusNode()];
  final Map<int, Map<int, double>> _recordedWeights = {}; // ex -> {set -> kg}
  final Map<int, Map<int, int>> _recordedReps = {}; // ex -> {set -> reps}
  // Optional per-set student notes, same keys as above: ex -> {set -> note}.
  final Map<int, Map<int, String>> _recordedNotes = {};

  // Local draft persistence — survives the OS killing the app mid-workout.
  final WorkoutDraftService _draftService = WorkoutDraftService();
  String get _routineId => widget.routine['id'].toString();

  // History
  List<Map<String, dynamic>> _recentSessions = [];
  bool _isLoadingHistory = true;

  // Just-completed set tracking (for rest view)
  double? _justCompletedWeight;
  int? _justCompletedReps;

  @override
  void initState() {
    super.initState();
    _orderedExercises = List.from(widget.exercises);
    _orderedExercises.sort(
        (a, b) => (a['order_index'] as int).compareTo(b['order_index'] as int));
    _visitOrder = List<int>.generate(_orderedExercises.length, (i) => i);
    _blocks = foldGroupsToBlocks(
      [for (final e in _orderedExercises) supersetGroupOf(e)],
      maxSize: kMaxSupersetSize,
    );

    _countdownController = AnimationController(
      duration: const Duration(milliseconds: 500),
      vsync: this,
    );
    _scaleAnimation = Tween<double>(begin: 0.5, end: 1.5).animate(
      CurvedAnimation(parent: _countdownController, curve: Curves.easeOut),
    );

    // Live-refresh the reps mismatch warning as the athlete types.
    _repsController.addListener(() {
      if (mounted) setState(() {});
    });
    for (final c in _extraRepsCtrls) {
      c.addListener(() {
        if (mounted) setState(() {});
      });
    }

    _startInitialCountdown();

    // Mark this workout as in progress so the home screen can offer to resume
    // it until it's completed. Deferred past the first frame: start() sets the
    // provider synchronously, and doing that inside initState marks listeners
    // (the home resume row) dirty mid-build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(activeWorkoutProvider.notifier).start(
            ActiveWorkout(
              routineId: widget.routine['id'].toString(),
              dayNumber: widget.dayNumber,
              routineName: (widget.routine['name'] as String?) ?? '',
            ),
          );
    });

    WidgetsBinding.instance.addObserver(this);
    NotificationService().init();
    _fetchLastSession();
    _restoreDraft();
  }

  List<int> get _currentBlock => _blocks.firstWhere(
        (b) => b.first == _currentExerciseIndex,
        orElse: () => [_currentExerciseIndex],
      );

  bool get _hasNextBlock =>
      _visitPos + _currentBlock.length < _visitOrder.length;

  /// Series of a block: the first member's `sets` (same as the single
  /// exercise when the block has one member).
  int _blockTotalSets(List<int> block) =>
      blockSets([for (final i in block) _orderedExercises[i]]);

  /// Rest after each series of a block: the last member's `rest_seconds`.
  int _blockRest(List<int> block) =>
      blockRestSeconds([for (final i in block) _orderedExercises[i]]);

  String _exerciseName(int exIdx) =>
      ((_orderedExercises[exIdx]['exercises']
          as Map<String, dynamic>?)?['name'] as String?) ??
      'Ejercicio';

  /// 1-based position of the current block and the number of blocks.
  ({int pos, int total}) get _blockProgress {
    var pos = 0;
    var total = 0;
    var i = 0;
    while (i < _visitOrder.length) {
      final b = _blocks.firstWhere((b) => b.first == _visitOrder[i],
          orElse: () => [_visitOrder[i]]);
      if (i == _visitPos) pos = total + 1;
      total++;
      i += b.length;
    }
    return (pos: pos == 0 ? _visitPos + 1 : pos, total: total);
  }

  /// Restore an in-progress draft left behind when the OS killed the app
  /// mid-workout. Discards drafts that no longer match the routine (trainer
  /// edited it) or that are stale (> 24 h old).
  Future<void> _restoreDraft() async {
    final draft = await _draftService.load(_routineId, widget.dayNumber);
    if (draft == null || !mounted) return;

    final stale =
        DateTime.now().difference(draft.savedAt) > const Duration(hours: 24);
    if (draft.exerciseCount != _orderedExercises.length || stale) {
      await _draftService.clear(_routineId, widget.dayNumber);
      return;
    }
    if (!mounted) return;

    // A trainer may have grouped exercises since the draft was saved: the
    // saved visit order must still keep every superset together, with the
    // saved position on a block's first member.
    final draftOrder = draft.visitOrder.length == _orderedExercises.length
        ? draft.visitOrder
        : _visitOrder;
    final draftPos = draft.visitPos.clamp(0, draftOrder.length - 1);
    if (!visitOrderKeepsBlocks(draftOrder, _blocks) ||
        !_blocks.any((b) => b.first == draftOrder[draftPos])) {
      await _draftService.clear(_routineId, widget.dayNumber);
      return;
    }

    setState(() {
      _recordedWeights
        ..clear()
        ..addAll(draft.recordedWeights);
      _recordedReps
        ..clear()
        ..addAll(draft.recordedReps);
      _recordedNotes
        ..clear()
        ..addAll({
          for (final e in draft.recordedNotes.entries)
            e.key: Map<int, String>.from(e.value),
        });
      if (draft.visitOrder.length == _orderedExercises.length) {
        _visitOrder = List<int>.from(draft.visitOrder);
      }
      _visitPos = draft.visitPos.clamp(0, _visitOrder.length - 1);
      _currentExerciseIndex = _visitOrder[_visitPos];
      _currentSet = draft.currentSet < 1 ? 1 : draft.currentSet;
      if (draft.startedAt != null) {
        _startTime = DateTime.tryParse(draft.startedAt!) ?? _startTime;
      }
      final now = DateTime.now();
      _elapsedBeforeResume = draft.elapsedAt(now);
      _totalRestTime = draft.restTimeAt(now);
    });

    _draftRestored = true;

    // Pre-fill the inputs: target/recorded value first, then whatever was
    // typed but not yet submitted when the app died.
    _updateWeightController();
    if (draft.pendingWeight.isNotEmpty) {
      _weightController.text = draft.pendingWeight;
    }
    if (draft.pendingReps.isNotEmpty) {
      _repsController.text = draft.pendingReps;
    }
    final block = _currentBlock;
    for (var m = 1; m < block.length && m <= _extraWeightCtrls.length; m++) {
      final extra = draft.pendingExtra[block[m]];
      if (extra == null || extra.length < 2) continue;
      if (extra[0].isNotEmpty) _extraWeightCtrls[m - 1].text = extra[0];
      if (extra[1].isNotEmpty) _extraRepsCtrls[m - 1].text = extra[1];
    }
  }

  /// Persist the current in-progress state so it survives the app being killed.
  /// Fire-and-forget — SharedPreferences writes are fast and must not block the
  /// UI or the timer loop.
  void _saveDraft() {
    if (_isCompleted) return;

    // During rest the set that was just logged is in the recorded maps, but
    // _currentSet only advances when the timer ends (_endRest). A draft saved
    // now must point at the NEXT set — otherwise a kill during the countdown
    // restores the athlete onto the set they already completed. Mirror the
    // advancement _endRest will do, and drop the pending text (it belongs to
    // the finished set, not the one being restored into).
    var visitPos = _visitPos;
    var currentSet = _currentSet;
    var pendingWeight = _weightController.text;
    var pendingReps = _repsController.text;
    final pendingExtra = <int, List<String>>{};
    if (_isResting) {
      final block = _currentBlock;
      final totalSets = _blockTotalSets(block);
      if (_currentSet < totalSets) {
        currentSet = _currentSet + 1;
      } else if (_hasNextBlock) {
        visitPos = _visitPos + block.length;
        currentSet = 1;
      }
      pendingWeight = '';
      pendingReps = '';
    } else {
      final block = _currentBlock;
      for (var m = 1; m < block.length && m <= _extraWeightCtrls.length; m++) {
        pendingExtra[block[m]] = [
          _extraWeightCtrls[m - 1].text,
          _extraRepsCtrls[m - 1].text,
        ];
      }
    }

    unawaited(_draftService.save(WorkoutDraft(
      routineId: _routineId,
      dayNumber: widget.dayNumber,
      startedAt: _startTime?.toIso8601String(),
      exerciseCount: _orderedExercises.length,
      visitOrder: _visitOrder,
      visitPos: visitPos,
      currentSet: currentSet,
      recordedWeights: _recordedWeights,
      recordedReps: _recordedReps,
      pendingWeight: pendingWeight,
      pendingReps: pendingReps,
      pendingExtra: pendingExtra,
      recordedNotes: _recordedNotes,
      elapsed: _totalElapsed,
      restTime: _totalRestTime + _restStopwatch.elapsed,
      restRemaining: Duration(seconds: _isResting ? _restSecondsRemaining : 0),
      isPaused: _isPaused,
      savedAt: DateTime.now(),
    )));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isCompleted) return;

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _backgroundEnterTime = DateTime.now();
      _restElapsedAtBackground = _restStopwatch.elapsed;
      // Flush a draft now — the OS may kill us while backgrounded. Captures
      // even a half-typed set via the current text-field values.
      _saveDraft();
    } else if (state == AppLifecycleState.resumed &&
        _backgroundEnterTime != null) {
      final bgDuration = DateTime.now().difference(_backgroundEnterTime!);
      _backgroundEnterTime = null;

      // Total elapsed is wall-clock based, so it needs no correction here.
      // Only the rest-time stat relies on _restStopwatch, which freezes while
      // the OS suspends Dart execution — add back the frozen span.
      if (_isResting && !_isPaused) {
        final ticked = _restStopwatch.elapsed - _restElapsedAtBackground;
        final frozen = bgDuration - ticked;
        if (frozen > Duration.zero) {
          _totalRestTime += Duration(
            seconds: frozen.inSeconds.clamp(0, _restSecondsRemaining),
          );
        }
      }

      // Rest-timer correction: the deadline is an absolute DateTime, so no
      // arithmetic on _restSecondsRemaining is needed here. We simply
      // recompute the remaining seconds from the deadline and act on it —
      // the periodic timer will do the same when it next fires, but we do it
      // immediately on resume so the display is accurate right away.
      if (_isResting && !_isPaused && mounted && _restDeadline != null) {
        final remaining = _restDeadline!.difference(DateTime.now()).inSeconds;
        if (remaining <= 0) {
          _restTimer?.cancel();
          setState(() => _restSecondsRemaining = 0);
          _endRest();
        } else {
          setState(() => _restSecondsRemaining = remaining);
        }
      } else if (mounted) {
        // Not resting: refresh the elapsed-time display right away.
        setState(() {});
      }
    }
  }

  Future<void> _fetchLastSession() async {
    try {
      final service = ref.read(studentServiceProvider);
      // Fetch sessions across ALL days — history is per exercise_id, not per day.
      final recent = await service.getRecentWorkoutSessions(
          widget.routine['id'],
          limit: 4);
      if (mounted) {
        setState(() {
          _recentSessions = recent;
          _isLoadingHistory = false;
        });
      }
    } catch (e) {
      debugPrint('Error fetching history: $e');
      if (mounted) {
        setState(() => _isLoadingHistory = false);
      }
    }
  }

  @override
  void dispose() {
    _restTimer?.cancel();
    _countdownTimer?.cancel();
    _restStopwatch.stop();
    _audioPlayer.dispose();
    _countdownController.dispose();
    _weightController.dispose();
    _weightFocusNode.dispose();
    _repsController.dispose();
    _repsFocusNode.dispose();
    for (final c in [..._extraWeightCtrls, ..._extraRepsCtrls]) {
      c.dispose();
    }
    for (final f in [..._extraWeightFocus, ..._extraRepsFocus]) {
      f.dispose();
    }
    NotificationService().cancelAll();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _startInitialCountdown() {
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _countdownController.reset();
      _countdownController.forward();

      if (_countdownValue > 1) {
        setState(() => _countdownValue--);
      } else {
        timer.cancel();
        setState(() {
          _isCountingDown = false;
          // Keep the original start time if a draft was restored (used for the
          // DB `started_at`); the duration clock runs from now on top of the
          // time carried over from the draft.
          _startTime ??= DateTime.now();
          _elapsedAnchor = DateTime.now();
        });
        // A restored draft already filled the inputs (incl. half-typed text);
        // don't wipe them when the countdown ends.
        if (!_draftRestored) _updateWeightController();
      }
    });
  }

  String _getCurrentTargetReps() => _targetRepsFor(_currentExerciseIndex);

  String _targetRepsFor(int exIdx) {
    final currentExercise = _orderedExercises[exIdx];
    final targetRepsPattern =
        currentExercise['reps_target']?.toString() ?? '10';

    if (targetRepsPattern.contains('|')) {
      final repsList =
          targetRepsPattern.split('|').map((e) => e.trim()).toList();
      return _currentSet <= repsList.length
          ? repsList[_currentSet - 1]
          : repsList.last;
    }
    if (targetRepsPattern.contains(',')) {
      final repsList =
          targetRepsPattern.split(',').map((e) => e.trim()).toList();
      return _currentSet <= repsList.length
          ? repsList[_currentSet - 1]
          : repsList.last;
    }
    return targetRepsPattern;
  }

  void _updateWeightController() {
    final recordedWeight =
        _recordedWeights[_currentExerciseIndex]?[_currentSet]?.toString();
    _weightController.text = recordedWeight ?? '';

    final recordedReps =
        _recordedReps[_currentExerciseIndex]?[_currentSet]?.toString();
    _repsController.text = recordedReps ?? '';

    final block = _currentBlock;
    for (var m = 1; m <= _extraWeightCtrls.length; m++) {
      if (m < block.length) {
        _extraWeightCtrls[m - 1].text =
            _recordedWeights[block[m]]?[_currentSet]?.toString() ?? '';
        _extraRepsCtrls[m - 1].text =
            _recordedReps[block[m]]?[_currentSet]?.toString() ?? '';
      } else {
        _extraWeightCtrls[m - 1].text = '';
        _extraRepsCtrls[m - 1].text = '';
      }
    }
  }

  void _playBeep() async {
    try {
      await _audioPlayer.play(UrlSource(
          'https://actions.google.com/sounds/v1/cartoon/cartoon_boing.ogg'));
    } catch (e) {
      debugPrint('Audio play error: $e');
    }
  }

  void _playAlertSound() async {
    try {
      await _audioPlayer.play(UrlSource(
          'https://actions.google.com/sounds/v1/alarms/beep_short.ogg'));
    } catch (e) {
      debugPrint('Audio play error: $e');
    }
  }

  void _startRest() {
    final restSeconds = _blockRest(_currentBlock);

    _restDeadline = DateTime.now().add(Duration(seconds: restSeconds));
    _restPausedAt = null;

    setState(() {
      _isResting = true;
      _restSecondsRemaining = restSeconds;
    });

    // The set that just finished is now in the recorded maps — persist it so a
    // kill during rest doesn't lose it. (Only reached on non-final sets, so it
    // never races the draft clear in _completeWorkout.)
    _saveDraft();

    NotificationService().scheduleRestNotification(restSeconds,
        '¡Descanso terminado!', 'Es hora de la siguiente serie. ¡Tú puedes!');

    _restStopwatch.start();

    _restTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_isPaused) return;

      // Recompute from the wall-clock deadline on every tick — this is immune
      // to the periodic timer being throttled or delayed by the OS when the
      // screen is locked, because we never decrement a counter; we measure.
      final remaining = _restDeadline!.difference(DateTime.now()).inSeconds;

      if (!mounted) {
        timer.cancel();
        return;
      }

      // Fire audio cues based on the just-computed remaining time.
      if (remaining == 10) _playAlertSound();
      if (remaining <= 3 && remaining > 0) _playBeep();

      if (remaining <= 0) {
        timer.cancel();
        setState(() => _restSecondsRemaining = 0);
        _endRest();
      } else {
        setState(() => _restSecondsRemaining = remaining);
      }
    });
  }

  void _endRest() {
    _restStopwatch.stop();
    _totalRestTime += _restStopwatch.elapsed;
    _restStopwatch.reset();
    _restDeadline = null;
    _restPausedAt = null;

    final block = _currentBlock;
    final totalSets = _blockTotalSets(block);
    setState(() {
      _isResting = false;

      if (_currentSet < totalSets) {
        _currentSet++;
      } else {
        _currentSet = 1;
        if (_hasNextBlock) {
          _visitPos += block.length;
          _currentExerciseIndex = _visitOrder[_visitPos];
        } else {
          _completeWorkout();
        }
      }
    });

    _updateWeightController();
    _saveDraft();
    NotificationService().cancelAll();
  }

  void _skipRest() {
    _restTimer?.cancel();
    NotificationService().cancelAll();
    _endRest();
  }

  void _completeSet() {
    final block = _currentBlock;

    // Superset: every member needs its reps before the series counts, so one
    // exercise can't be logged without the other.
    if (block.length > 1) {
      for (var m = 0; m < block.length; m++) {
        final r = m == 0 ? _repsController : _extraRepsCtrls[m - 1];
        if ((int.tryParse(r.text.trim()) ?? 0) <= 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                  'Completá las repeticiones de los dos ejercicios para registrar la serie.'),
            ),
          );
          return;
        }
      }
    }

    for (var m = 0; m < block.length; m++) {
      final wc = m == 0 ? _weightController : _extraWeightCtrls[m - 1];
      final rc = m == 0 ? _repsController : _extraRepsCtrls[m - 1];
      // Spanish keyboards type a decimal comma ("52,5").
      final weight =
          double.tryParse(wc.text.trim().replaceAll(',', '.')) ?? 0.0;
      final reps = int.tryParse(rc.text) ?? 0;
      if (m == 0) {
        _justCompletedWeight = weight;
        _justCompletedReps = reps;
      }
      final exIdx = block[m];
      _recordedWeights.putIfAbsent(exIdx, () => {});
      _recordedWeights[exIdx]![_currentSet] = weight;
      _recordedReps.putIfAbsent(exIdx, () => {});
      _recordedReps[exIdx]![_currentSet] = reps;
    }

    final totalSets = _blockTotalSets(block);

    if (_currentSet < totalSets) {
      _startRest();
    } else {
      if (_hasNextBlock) {
        _startRest();
      } else {
        _completeWorkout();
      }
    }
  }

  /// Move the current exercise to the end of the visit order (machine busy).
  Future<void> _confirmSkipExercise() async {
    final confirmed = await _redesignConfirm(
      title: '¿Saltar ejercicio?',
      message:
          'Este ejercicio pasará al final y perderás el progreso registrado en él. Podrás retomarlo más tarde.',
      confirmLabel: 'Saltar',
      destructive: false,
    );
    if (confirmed == true) _skipExercise();
  }

  void _skipExercise() {
    if (!_hasNextBlock) return;
    setState(() {
      // A superset is skipped as a unit: all its members go to the end, in
      // order, so the block stays contiguous.
      final blockLen = _currentBlock.length;
      for (var k = 0; k < blockLen; k++) {
        final skipped = _visitOrder.removeAt(_visitPos);
        _visitOrder.add(skipped);
        _recordedWeights.remove(skipped);
        _recordedReps.remove(skipped);
        _recordedNotes.remove(skipped);
      }
      _currentExerciseIndex = _visitOrder[_visitPos];
      _currentSet = 1;
    });
    _updateWeightController();
    _saveDraft();
  }

  void _completeWorkout() {
    final frozenTotal = _totalElapsed;
    final frozenRest = _totalRestTime;

    _restTimer?.cancel();
    _countdownTimer?.cancel();
    _restStopwatch.stop();
    setState(() {
      _completedElapsed = frozenTotal;
      _completedRestTime = frozenRest;
      _isCompleted = true;
      _isResting = false;
    });

    // Workout finished — clear the in-progress marker so the home card hides,
    // and drop the local draft now that the data is being saved to Supabase.
    ref.read(activeWorkoutProvider.notifier).finish();
    unawaited(_draftService.clear(_routineId, widget.dayNumber));

    _saveWorkoutData(isCompleted: true);
  }

  void _saveWorkoutData({required bool isCompleted}) {
    final service = ref.read(studentServiceProvider);

    int setsCompleted = 0;
    _recordedWeights.forEach((_, sets) {
      setsCompleted += sets.length;
    });

    // Key set_logs / reps_logs by exercise_id (stable UUID) instead of the
    // positional index in _orderedExercises. This lets history lookups work
    // correctly when the same exercise appears on different routine days (where
    // its positional index would differ).
    final setLogsByExerciseId = <String, Map<String, dynamic>>{};
    final repsLogsByExerciseId = <String, Map<String, dynamic>>{};
    for (final entry in _recordedWeights.entries) {
      final exIdx = entry.key;
      final exerciseId = (_orderedExercises[exIdx]['exercises']
          as Map<String, dynamic>?)?['id'] as String?;
      if (exerciseId == null) continue;
      setLogsByExerciseId[exerciseId] =
          entry.value.map((k2, v2) => MapEntry(k2.toString(), v2));
    }
    for (final entry in _recordedReps.entries) {
      final exIdx = entry.key;
      final exerciseId = (_orderedExercises[exIdx]['exercises']
          as Map<String, dynamic>?)?['id'] as String?;
      if (exerciseId == null) continue;
      repsLogsByExerciseId[exerciseId] =
          entry.value.map((k2, v2) => MapEntry(k2.toString(), v2));
    }

    service.saveWorkoutSession({
      'routine_id': widget.routine['id'],
      'day_number': widget.dayNumber,
      'started_at': _startTime?.toUtc().toIso8601String() ??
          DateTime.now().toUtc().toIso8601String(),
      'duration_seconds': _totalElapsed.inSeconds,
      'sets_completed': setsCompleted,
      'is_completed': isCompleted,
      'set_logs': setLogsByExerciseId,
      'reps_logs': repsLogsByExerciseId,
      'set_notes': buildSetNotes(
        _recordedNotes,
        (exIdx) => asStr((_orderedExercises[exIdx]['exercises']
            as Map<String, dynamic>?)?['id']),
      ),
    });
  }

  /// Edit the optional note of the current series of exercise [exIdx].
  Future<void> _editSetNote(int exIdx) async {
    final set = _currentSet;
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _SetNoteDialog(
        setNumber: set,
        initial: _recordedNotes[exIdx]?[set] ?? '',
      ),
    );
    if (result == null || !mounted) return;
    final note = cleanSetNote(result);
    setState(() {
      if (note == null) {
        _recordedNotes[exIdx]?.remove(set);
        if (_recordedNotes[exIdx]?.isEmpty ?? false) {
          _recordedNotes.remove(exIdx);
        }
      } else {
        _recordedNotes.putIfAbsent(exIdx, () => {})[set] = note;
      }
    });
    _saveDraft();
  }

  /// Note button for the current series + last time's note as a hint.
  /// With [showButton] false the add button lives in the "Registra tu
  /// serie" header ([_setNoteLink]); this then only shows the saved note
  /// (tap to edit) and last time's hint.
  Widget _setNoteSection(int exIdx, String exerciseId,
          {bool showButton = true}) =>
      _SetNoteRow(
        key: ValueKey('set-note-$exIdx'),
        note: _recordedNotes[exIdx]?[_currentSet],
        previousNote:
            previousSetNote(_recentSessions, exerciseId, _currentSet),
        onTap: _isPaused ? null : () => _editSetNote(exIdx),
        showButton: showButton,
      );

  /// Compact "Agregar nota" link shown next to the "Registra tu serie" title.
  Widget _setNoteLink(int exIdx) {
    final note = _recordedNotes[exIdx]?[_currentSet];
    final hasNote = note != null && note.isNotEmpty;
    return GestureDetector(
      key: const Key('set-note-button'),
      behavior: HitTestBehavior.opaque,
      onTap: _isPaused ? null : () => _editSetNote(exIdx),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.edit_note_rounded,
                size: 18, color: RedesignColors.secundario300),
            const SizedBox(width: 6),
            Text(
              hasNote ? 'Editar nota' : 'Agregar nota',
              style: const TextStyle(
                fontFamily: 'Metropolis',
                color: RedesignColors.secundario300,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _togglePause() {
    setState(() {
      _isPaused = !_isPaused;
      if (_isPaused) {
        _pauseStartedAt = DateTime.now();
        _restStopwatch.stop();
        // Snapshot the moment we paused so the deadline can be shifted on resume.
        if (_isResting && _restDeadline != null) {
          _restPausedAt = DateTime.now();
        }
      } else {
        if (_pauseStartedAt != null) {
          _pausedAccumulated += DateTime.now().difference(_pauseStartedAt!);
          _pauseStartedAt = null;
        }
        if (_isResting) {
          _restStopwatch.start();
          // Shift the deadline forward by however long we were paused so the
          // remaining time stays exactly where the athlete left it.
          if (_restDeadline != null && _restPausedAt != null) {
            final pausedDuration = DateTime.now().difference(_restPausedAt!);
            _restDeadline = _restDeadline!.add(pausedDuration);
            _restPausedAt = null;
          }
        }
      }
    });
  }

  Future<void> _saveIncompleteWorkout() async {
    _saveWorkoutData(isCompleted: false);
    // Athlete explicitly abandoned — clear both the in-progress marker and the
    // draft so the home card hides and the session can't be resumed.
    ref.read(activeWorkoutProvider.notifier).finish();
    unawaited(_draftService.clear(_routineId, widget.dayNumber));
  }

  // ───────────────────────────── BUILD ──────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: RedesignTheme.theme,
      // While a workout is live, disable the iOS swipe-back / system-back so it
      // can't silently cut the session. Exiting goes through the X button, which
      // asks for confirmation. Once completed, the summary pops normally.
      child: PopScope(
        canPop: _isCompleted,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _showExitDialog();
        },
        child: Builder(builder: (context) {
          if (_isCountingDown) return _buildCountdownView();
          if (_isCompleted) return _buildSummaryView();
          if (_isResting) return _buildRestView();
          return _buildExerciseView();
        }),
      ),
    );
  }

  /// Navigate away from the session WITHOUT abandoning or finishing it.
  /// Draft and activeWorkoutProvider marker stay alive; the student resumes
  /// via the Entrenar FAB or the home "Entrenamiento en curso" card.
  void _goBackground() {
    // Save before the auto-pause below: it isn't a pause the athlete asked
    // for, so the time away still counts.
    _saveDraft();
    // Pause the rest timer while we're away so the athlete doesn't miss it.
    if (_isResting && !_isPaused) _togglePause();
    Navigator.of(context).pop();
  }

  StudentBottomNav _sessionNav() => StudentBottomNav(
        active: StudentNavTab.entrenar,
        onInicioTap: _goBackground,
        onEntrenarTap: () {},
        onNutricionTap: () {
          // Capture the navigator before we pop (context will be unmounted).
          final nav = Navigator.of(context);
          _goBackground();
          // Now push the meal plan screen — nav is still valid after pop.
          nav.push(MaterialPageRoute(
            builder: (_) => const StudentMealPlanScreen(),
          ));
        },
      );

  // ── Countdown (3·2·1) ──────────────────────────────────────────────────────

  Widget _buildCountdownView() {
    return Scaffold(
      backgroundColor: RedesignColors.background,
      body: Center(
        child: AnimatedBuilder(
          animation: _scaleAnimation,
          builder: (context, child) {
            return Transform.scale(
              scale: _scaleAnimation.value,
              child: Text(
                _countdownValue == 0 ? '¡GO!' : '$_countdownValue',
                style: const TextStyle(
                  color: RedesignColors.actionPrimary,
                  fontSize: 120,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'Metropolis',
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  // ── Exercise logging view ──────────────────────────────────────────────────

  Widget _buildExerciseView() {
    if (_currentBlock.length > 1) return _buildSupersetView();
    final exercise = _orderedExercises[_currentExerciseIndex];
    final exerciseData = exercise['exercises'] as Map<String, dynamic>? ?? const <String, dynamic>{};
    final name = exerciseData['name'] ?? 'Ejercicio';
    final totalSets = (exercise['sets'] as int?) ?? 3;
    final notes = exercise['comment'] as String?;
    // Use the stable exercise UUID as the lookup key in set_logs/reps_logs so
    // that history works when the same exercise appears on different routine days
    // (where the positional index would differ).
    final exerciseId = exerciseData['id'] as String? ?? _currentExerciseIndex.toString();

    final todayW = _recordedWeights[_currentExerciseIndex] ?? const {};
    final todayR = _recordedReps[_currentExerciseIndex] ?? const {};
    final todayKeys = todayW.keys.toList()..sort();

    return Scaffold(
      backgroundColor: RedesignColors.background,
      extendBody: true,
      bottomNavigationBar: _sessionNav(),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 22, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _CircleIconButton(
                    icon: Icons.close_rounded,
                    onTap: _showExitDialog,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Ejercicio ${_visitPos + 1} de ${_visitOrder.length}',
                          style: const TextStyle(
                            fontFamily: 'Metropolis',
                            color: RedesignColors.primario400,
                            fontSize: 13,
                          ),
                        ),
                        _AutoScrollText(
                          key: ValueKey(name),
                          text: name,
                          style: const TextStyle(
                            fontFamily: 'Metropolis',
                            color: RedesignColors.primario50,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '$_currentSet/$totalSets',
                        style: const TextStyle(
                          fontFamily: 'Metropolis',
                          color: RedesignColors.primario50,
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          height: 1.0,
                        ),
                      ),
                      const Text(
                        'serie',
                        style: TextStyle(
                          fontFamily: 'Metropolis',
                          color: RedesignColors.primario400,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 130),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Ver cómo se hace
                    _VerComoSeHace(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ExerciseDetailScreen(
                            exerciseData: exercise,
                            coachComment: notes,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),

                    // Historial de peso
                    _HistorialDePeso(
                      sessions: _recentSessions,
                      exIndexStr: exerciseId,
                      isLoading: _isLoadingHistory,
                      onGoToHistory: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const StudentWorkoutHistoryScreen(),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),

                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Registra tu serie',
                            style: TextStyle(
                              fontFamily: 'Metropolis',
                              color: RedesignColors.primario50,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        _setNoteLink(_currentExerciseIndex),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (dropsetOf(exercise) case final ds?)
                      if (isDropsetSet(exercise, _currentSet)) ...[
                        _DropsetBanner(
                          key: const Key('dropset-banner'),
                          text: dropsetBannerText(ds.drops),
                        ),
                        const SizedBox(height: 14),
                      ],
                    Row(
                      children: [
                        Expanded(
                          child: _ValueBox(
                            label: 'Peso (KG)',
                            controller: _weightController,
                            focusNode: _weightFocusNode,
                            isInteger: false,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: _ValueBox(
                            label: 'Reps',
                            controller: _repsController,
                            focusNode: _repsFocusNode,
                            isInteger: true,
                            hint: _getCurrentTargetReps(),
                          ),
                        ),
                      ],
                    ),

                    if (_repsMismatch()) ...[
                      const SizedBox(height: 14),
                      _WarningBanner(
                        text:
                            'Ojo, estás colocando otras repeticiones de las indicadas.',
                      ),
                    ],

                    _setNoteSection(_currentExerciseIndex, exerciseId,
                        showButton: false),

                    if (notes != null && notes.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      _CoachNote(text: notes),
                    ],

                    const SizedBox(height: 24),

                    ElevatedButton(
                      onPressed: _isPaused ? null : _completeSet,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: RedesignColors.actionPrimary,
                        foregroundColor: RedesignColors.onActionPrimary,
                        minimumSize: const Size(double.infinity, 54),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(30)),
                      ),
                      child: const Text(
                        'Comenzar descanso',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'Metropolis',
                        ),
                      ),
                    ),

                    if (_hasNextBlock) ...[
                      const SizedBox(height: 8),
                      Center(
                        child: TextButton(
                          onPressed: _isPaused ? null : _confirmSkipExercise,
                          child: const Text(
                            'Saltar ejercicio (máquina ocupada)',
                            style: TextStyle(
                              color: RedesignColors.primario400,
                              fontFamily: 'Metropolis',
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 20),

                    // Series de hoy
                    Row(
                      children: [
                        const Text(
                          'Series de hoy',
                          style: TextStyle(
                            fontFamily: 'Metropolis',
                            color: RedesignColors.primario50,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        if (todayKeys.isNotEmpty)
                          GestureDetector(
                            onTap: () => _showEditSeriesModal(name),
                            child: const Text(
                              'Editar',
                              style: TextStyle(
                                fontFamily: 'Metropolis',
                                color: RedesignColors.secundario300,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (todayKeys.isEmpty)
                      const Text(
                        'Todavía no registraste series hoy.',
                        style: TextStyle(
                          fontFamily: 'Metropolis',
                          color: RedesignColors.primario400,
                          fontSize: 14,
                        ),
                      )
                    else
                      for (final k in todayKeys)
                        _SerieHoyRow(
                          setNumber: k,
                          weight: todayW[k],
                          reps: todayR[k],
                        ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Superset logging view ──────────────────────────────────────────────────

  bool _repsMismatchFor(TextEditingController c, int exIdx) {
    final entered = int.tryParse(c.text.trim());
    if (entered == null) return false;
    final t = _targetRepsFor(exIdx).trim();
    if (t.contains('-')) {
      final parts = t.split('-');
      final lo = int.tryParse(parts.first.trim());
      final hi = int.tryParse(parts.last.trim());
      if (lo != null && hi != null) return entered < lo || entered > hi;
    }
    final tv = int.tryParse(t);
    if (tv == null) return false;
    return entered != tv;
  }

  /// Two (or three) exercises stacked: one "Completar serie" records the
  /// current series of every member, then the shared rest starts.
  Widget _buildSupersetView() {
    final block = _currentBlock;
    final totalSets = _blockTotalSets(block);
    final progress = _blockProgress;
    const letters = ['A', 'B', 'C'];

    Widget member(int m) {
      final exIdx = block[m];
      final exercise = _orderedExercises[exIdx];
      final exerciseData = exercise['exercises'] as Map<String, dynamic>? ??
          const <String, dynamic>{};
      final notes = exercise['comment'] as String?;
      final exerciseId = exerciseData['id'] as String? ?? exIdx.toString();
      final wc = m == 0 ? _weightController : _extraWeightCtrls[m - 1];
      final rc = m == 0 ? _repsController : _extraRepsCtrls[m - 1];
      final wf = m == 0 ? _weightFocusNode : _extraWeightFocus[m - 1];
      final rf = m == 0 ? _repsFocusNode : _extraRepsFocus[m - 1];
      return Container(
        key: ValueKey('superset-member-$exIdx'),
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: RedesignColors.secundario300.withValues(alpha: 0.25),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: RedesignColors.actionPrimary
                        .withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    letters[m.clamp(0, letters.length - 1)],
                    style: const TextStyle(
                      fontFamily: 'Metropolis',
                      color: RedesignColors.actionPrimary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    exerciseData['name'] ?? 'Ejercicio',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Metropolis',
                      color: RedesignColors.primario50,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _VerComoSeHace(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ExerciseDetailScreen(
                    exerciseData: exercise,
                    coachComment: notes,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            _HistorialDePeso(
              sessions: _recentSessions,
              exIndexStr: exerciseId,
              isLoading: _isLoadingHistory,
              onGoToHistory: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const StudentWorkoutHistoryScreen(),
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (dropsetOf(exercise) case final ds?)
              if (isDropsetSet(exercise, _currentSet)) ...[
                _DropsetBanner(
                  key: ValueKey('dropset-banner-$exIdx'),
                  text: dropsetBannerText(
                    ds.drops,
                    exerciseName: exerciseData['name']?.toString() ?? 'Ejercicio',
                  ),
                ),
                const SizedBox(height: 14),
              ],
            Row(
              children: [
                Expanded(
                  child: _ValueBox(
                    label: 'Peso (KG)',
                    controller: wc,
                    focusNode: wf,
                    isInteger: false,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _ValueBox(
                    label: 'Reps',
                    controller: rc,
                    focusNode: rf,
                    isInteger: true,
                    hint: _targetRepsFor(exIdx),
                  ),
                ),
              ],
            ),
            if (_repsMismatchFor(rc, exIdx)) ...[
              const SizedBox(height: 12),
              const _WarningBanner(
                text:
                    'Ojo, estás colocando otras repeticiones de las indicadas.',
              ),
            ],
            const SizedBox(height: 10),
            _setNoteSection(exIdx, exerciseId),
            if (notes != null && notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              _CoachNote(text: notes),
            ],
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: RedesignColors.background,
      extendBody: true,
      bottomNavigationBar: _sessionNav(),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 22, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _CircleIconButton(
                    icon: Icons.close_rounded,
                    onTap: _showExitDialog,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Superserie ${progress.pos} de ${progress.total}',
                          style: const TextStyle(
                            fontFamily: 'Metropolis',
                            color: RedesignColors.primario400,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          block.map(_exerciseName).join(' + '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'Metropolis',
                            color: RedesignColors.primario50,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '$_currentSet/$totalSets',
                        style: const TextStyle(
                          fontFamily: 'Metropolis',
                          color: RedesignColors.primario50,
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          height: 1.0,
                        ),
                      ),
                      const Text(
                        'serie',
                        style: TextStyle(
                          fontFamily: 'Metropolis',
                          color: RedesignColors.primario400,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 130),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var m = 0; m < block.length; m++) member(m),
                    ElevatedButton(
                      onPressed: _isPaused ? null : _completeSet,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: RedesignColors.actionPrimary,
                        foregroundColor: RedesignColors.onActionPrimary,
                        minimumSize: const Size(double.infinity, 54),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(30)),
                      ),
                      child: const Text(
                        'Completar serie',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'Metropolis',
                        ),
                      ),
                    ),
                    if (_hasNextBlock) ...[
                      const SizedBox(height: 8),
                      Center(
                        child: TextButton(
                          onPressed: _isPaused ? null : _confirmSkipExercise,
                          child: const Text(
                            'Saltar superserie (máquina ocupada)',
                            style: TextStyle(
                              color: RedesignColors.primario400,
                              fontFamily: 'Metropolis',
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    const Text(
                      'Series de hoy',
                      style: TextStyle(
                        fontFamily: 'Metropolis',
                        color: RedesignColors.primario50,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    for (final exIdx in block) ...[
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _exerciseName(exIdx),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'Metropolis',
                                color: RedesignColors.secundario300,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if ((_recordedWeights[exIdx] ?? const {}).isNotEmpty)
                            GestureDetector(
                              onTap: () => _showEditSeriesModal(
                                  _exerciseName(exIdx),
                                  exIdx: exIdx),
                              child: const Text(
                                'Editar',
                                style: TextStyle(
                                  fontFamily: 'Metropolis',
                                  color: RedesignColors.secundario300,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if ((_recordedWeights[exIdx] ?? const {}).isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 12),
                          child: Text(
                            'Todavía no registraste series hoy.',
                            style: TextStyle(
                              fontFamily: 'Metropolis',
                              color: RedesignColors.primario400,
                              fontSize: 14,
                            ),
                          ),
                        )
                      else
                        for (final k in ((_recordedWeights[exIdx] ??
                                    const <int, double>{})
                                .keys
                                .toList()
                              ..sort()))
                          _SerieHoyRow(
                            setNumber: k,
                            weight: _recordedWeights[exIdx]![k],
                            reps: _recordedReps[exIdx]?[k],
                          ),
                      const SizedBox(height: 8),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _repsMismatch() {
    final entered = int.tryParse(_repsController.text.trim());
    if (entered == null) return false;
    final t = _getCurrentTargetReps().trim();
    if (t.contains('-')) {
      final parts = t.split('-');
      final lo = int.tryParse(parts.first.trim());
      final hi = int.tryParse(parts.last.trim());
      if (lo != null && hi != null) return entered < lo || entered > hi;
    }
    final tv = int.tryParse(t);
    if (tv == null) return false;
    return entered != tv;
  }

  // ── Rest view ──────────────────────────────────────────────────────────────

  Widget _buildRestView() {
    final block = _currentBlock;
    final totalRest = _blockRest(block);
    final progress = totalRest > 0 ? _restSecondsRemaining / totalRest : 0.0;
    final totalSets = _blockTotalSets(block);

    final currentName = block.map(_exerciseName).join(' + ');

    String nextTitle;
    String? nextSub;
    if (_currentSet < totalSets) {
      nextTitle = currentName;
      nextSub = 'Serie ${_currentSet + 1} de $totalSets';
    } else if (_hasNextBlock) {
      final nextBlock = _blocks.firstWhere(
          (b) => b.first == _visitOrder[_visitPos + block.length],
          orElse: () => [_visitOrder[_visitPos + block.length]]);
      final nextSets = _blockTotalSets(nextBlock);
      nextTitle = nextBlock.map(_exerciseName).join(' + ');
      nextSub = 'Serie 1 de $nextSets';
    } else {
      nextTitle = '¡Último esfuerzo!';
      nextSub = null;
    }

    return Scaffold(
      backgroundColor: RedesignColors.background,
      extendBody: true,
      bottomNavigationBar: _sessionNav(),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
              child: Row(
                children: [
                  _CircleIconButton(
                      icon: Icons.close_rounded, onTap: _showExitDialog),
                  const SizedBox(width: 12),
                  const Text(
                    'Descanso',
                    style: TextStyle(
                      fontFamily: 'Metropolis',
                      color: RedesignColors.primario50,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.info_outline,
                    size: 15, color: RedesignColors.primario400),
                const SizedBox(width: 6),
                Text(
                  'Apretá en el centro del reloj para pausar',
                  style: const TextStyle(
                    fontFamily: 'Metropolis',
                    color: RedesignColors.primario400,
                    fontSize: 13,
                  ),
                ),
              ],
            ),

            // Scrollable middle (prevents overflow on small screens)
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 22, 22, 10),
                child: Column(
                  children: [
                    // Circular timer (tap center → pause); smooth 1s sweep.
                    GestureDetector(
                      onTap: _togglePause,
                      child: SizedBox(
                        width: 206,
                        height: 206,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            SizedBox(
                              width: 206,
                              height: 206,
                              child: TweenAnimationBuilder<double>(
                                duration: Duration(
                                    milliseconds: _isPaused ? 0 : 1000),
                                curve: Curves.linear,
                                tween: Tween<double>(
                                    end: progress.clamp(0.0, 1.0)),
                                builder: (_, value, __) =>
                                    CircularProgressIndicator(
                                  value: value,
                                  strokeWidth: 9,
                                  backgroundColor: RedesignColors.primario50
                                      .withValues(alpha: 0.12),
                                  valueColor:
                                      const AlwaysStoppedAnimation<Color>(
                                          RedesignColors.primario50),
                                  strokeCap: StrokeCap.round,
                                ),
                              ),
                            ),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '$_restSecondsRemaining',
                                  style: const TextStyle(
                                    fontFamily: 'Metropolis',
                                    fontSize: 58,
                                    fontWeight: FontWeight.w700,
                                    color: RedesignColors.primario50,
                                    height: 1.0,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _isPaused ? 'en pausa' : 'segundos',
                                  style: const TextStyle(
                                    fontFamily: 'Metropolis',
                                    fontSize: 15,
                                    color: RedesignColors.primario400,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 28),

                    // Superset: one line per member for the series just logged.
                    if (block.length > 1) ...[
                      const Text(
                        'Serie terminada con:',
                        style: TextStyle(
                          fontFamily: 'Metropolis',
                          color: RedesignColors.primario300,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 14),
                        decoration: BoxDecoration(
                          color: RedesignColors.secundario900,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          children: [
                            for (final exIdx in block)
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        _exerciseName(exIdx),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontFamily: 'Metropolis',
                                          color: RedesignColors.primario300,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Text(
                                      '${_fmtKg(_recordedWeights[exIdx]?[_currentSet] ?? 0)} kg x ${_recordedReps[exIdx]?[_currentSet] ?? 0}',
                                      style: const TextStyle(
                                        fontFamily: 'Metropolis',
                                        color: RedesignColors.primario50,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // Serie terminada con
                    if (block.length == 1 &&
                        _justCompletedWeight != null &&
                        _justCompletedReps != null) ...[
                      const Text(
                        'Serie terminada con:',
                        style: TextStyle(
                          fontFamily: 'Metropolis',
                          color: RedesignColors.primario300,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 16),
                        decoration: BoxDecoration(
                          color: RedesignColors.secundario900,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              '${_justCompletedWeight!.toStringAsFixed(1)} kg',
                              style: const TextStyle(
                                fontFamily: 'Metropolis',
                                color: RedesignColors.primario50,
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Container(
                              margin:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              width: 1,
                              height: 20,
                              color: RedesignColors.secundario500
                                  .withValues(alpha: 0.6),
                            ),
                            Text(
                              '$_justCompletedReps reps',
                              style: const TextStyle(
                                fontFamily: 'Metropolis',
                                color: RedesignColors.primario50,
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // A continuación
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: RedesignColors.primario700,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'A continuación',
                            style: TextStyle(
                              fontFamily: 'Metropolis',
                              color: RedesignColors.primario400,
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            nextTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'Metropolis',
                              color: RedesignColors.primario50,
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (nextSub != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              nextSub,
                              style: const TextStyle(
                                fontFamily: 'Metropolis',
                                color: RedesignColors.primario300,
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Pinned skip button
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 130),
              child: ElevatedButton.icon(
                onPressed: _skipRest,
                icon: const Icon(Icons.skip_next_rounded, size: 20),
                label: const Text(
                  'Saltar descanso',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'Metropolis',
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: RedesignColors.actionPrimary,
                  foregroundColor: RedesignColors.onActionPrimary,
                  minimumSize: const Size(double.infinity, 54),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Summary ────────────────────────────────────────────────────────────────

  Widget _buildSummaryView() {
    final rows = <SummaryExercise>[];
    for (final exIdx in _visitOrder) {
      final w = _recordedWeights[exIdx] ?? const <int, double>{};
      final r = _recordedReps[exIdx] ?? const <int, int>{};
      if (w.isEmpty && r.isEmpty) continue;
      final ex = _orderedExercises[exIdx]['exercises'];
      rows.add(SummaryExercise(
        exerciseId: ex is Map ? asStr(ex['id']) : null,
        name: (ex is Map ? asStr(ex['name']) : null) ?? 'Ejercicio',
        sets: w.length > r.length ? w.length : r.length,
        reps: modeReps(r.values),
        topKg: w.isEmpty ? null : w.values.reduce((a, b) => a > b ? a : b),
      ));
    }

    void finish() => Navigator.of(context).popUntil((route) => route.isFirst);

    return WorkoutSummaryView(
      routine: widget.routine,
      dayNumber: widget.dayNumber,
      startedAt: _startTime,
      totalTime: _completedElapsed ?? _totalElapsed,
      restTime: _completedRestTime ?? _totalRestTime,
      exercises: rows,
      onFinish: finish,
      bottomNav: StudentBottomNav(
        active: StudentNavTab.entrenar,
        onInicioTap: finish,
        onEntrenarTap: () {},
        onNutricionTap: () {
          final nav = Navigator.of(context);
          nav.popUntil((route) => route.isFirst);
          nav.push(MaterialPageRoute(
            builder: (_) => const StudentMealPlanScreen(),
          ));
        },
      ),
    );
  }

  // ── Abandon dialog ─────────────────────────────────────────────────────────

  void _showExitDialog() {
    if (!_isPaused) _togglePause(); // Pause while showing dialog
    final block = _currentBlock;
    final multi = block.length > 1;
    final blockTotal = _blockTotalSets(block);
    // Per member: done series and pending series numbers. A normal exercise is
    // a block of one, so the dialog reads exactly as before.
    final members = <({
      String prefix,
      Map<int, double> w,
      Map<int, int> r,
      List<int> doneKeys,
      List<int> pending,
    })>[
      for (final exIdx in block)
        (
          prefix: multi ? '${_exerciseName(exIdx)} · ' : '',
          w: _recordedWeights[exIdx] ?? const {},
          r: _recordedReps[exIdx] ?? const {},
          doneKeys: (_recordedWeights[exIdx] ?? const <int, double>{})
              .keys
              .toList()
            ..sort(),
          pending: [
            for (var s = 1; s <= blockTotal; s++)
              if (!(_recordedWeights[exIdx] ?? const <int, double>{})
                  .containsKey(s))
                s
          ],
        ),
    ];
    final totalSets = blockTotal * block.length;
    final pendingCount =
        members.fold<int>(0, (sum, m) => sum + m.pending.length);

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Theme(
        data: RedesignTheme.theme,
        child: Dialog(
          backgroundColor: RedesignColors.primario800,
          insetPadding: const EdgeInsets.symmetric(horizontal: 28),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: GestureDetector(
                    onTap: () {
                      Navigator.pop(ctx);
                      if (_isPaused) _togglePause();
                    },
                    child: const Icon(Icons.close_rounded,
                        color: RedesignColors.primario300, size: 22),
                  ),
                ),
                const Text(
                  '¿Querés abandonar el entrenamiento?',
                  style: TextStyle(
                    fontFamily: 'Metropolis',
                    color: RedesignColors.secundario300,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Te faltan $pendingCount/$totalSets series',
                  style: const TextStyle(
                    fontFamily: 'Metropolis',
                    color: RedesignColors.secundario300,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Si salís ahora, el entrenamiento quedará incompleto.',
                  style: TextStyle(
                    fontFamily: 'Metropolis',
                    color: RedesignColors.primario300,
                    fontSize: 14,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 18),
                for (final m in members) ...[
                  for (final k in m.doneKeys) ...[
                    _ExitSerieRow(
                      label: '${m.prefix}Serie $k',
                      value: '${_fmtKg(m.w[k])} kg x ${m.r[k] ?? '-'}',
                      highlight: true,
                    ),
                    const Divider(
                        height: 14, color: RedesignColors.primario700),
                  ],
                  if (m.pending.isNotEmpty)
                    _ExitSerieRow(
                      label: m.pending.length == 1
                          ? '${m.prefix}Serie ${m.pending.first}'
                          : '${m.prefix}Series ${m.pending.map((e) => e).join(' y ')}',
                      value: 'Pendientes',
                      highlight: false,
                    ),
                ],
                const SizedBox(height: 22),
                ElevatedButton(
                  onPressed: () async {
                    // Capture navigators before the async gap so that
                    // post-await use of BuildContext is lint-safe.
                    final dialogNav = Navigator.of(ctx);
                    final screenNav = Navigator.of(context);
                    await _saveIncompleteWorkout();
                    dialogNav.pop();
                    screenNav.pop();
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: RedesignColors.peligro600,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(double.infinity, 52),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30)),
                  ),
                  child: const Text(
                    'Abandonar',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'Metropolis',
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Center(
                  child: TextButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      if (_isPaused) _togglePause();
                    },
                    child: const Text(
                      'Continuar entrenando',
                      style: TextStyle(
                        fontFamily: 'Metropolis',
                        color: RedesignColors.primario50,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _fmtKg(dynamic w) {
    if (w is num) return w % 1 == 0 ? w.toInt().toString() : w.toString();
    return '$w';
  }

  Future<bool?> _redesignConfirm({
    required String title,
    required String message,
    required String confirmLabel,
    bool destructive = false,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => Theme(
        data: RedesignTheme.theme,
        child: AlertDialog(
          backgroundColor: RedesignColors.primario800,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(
            title,
            style: const TextStyle(
              fontFamily: 'Metropolis',
              color: RedesignColors.primario50,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: Text(
            message,
            style: const TextStyle(
              fontFamily: 'Metropolis',
              color: RedesignColors.primario300,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar',
                  style: TextStyle(color: RedesignColors.primario300)),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: destructive
                    ? RedesignColors.peligro600
                    : RedesignColors.actionPrimary,
                foregroundColor: destructive
                    ? Colors.white
                    : RedesignColors.onActionPrimary,
                elevation: 0,
              ),
              child: Text(confirmLabel),
            ),
          ],
        ),
      ),
    );
  }

  // ── Editar series modal ────────────────────────────────────────────────────

  void _showEditSeriesModal(String exerciseName, {int? exIdx}) {
    final ex = exIdx ?? _currentExerciseIndex;
    final w = _recordedWeights[ex] ?? const {};
    final r = _recordedReps[ex] ?? const {};
    final keys = w.keys.toList()..sort();

    // Local editable rows.
    final rows = <({TextEditingController wc, TextEditingController rc})>[
      for (final k in keys)
        (
          wc: TextEditingController(text: _fmtKg(w[k])),
          rc: TextEditingController(text: (r[k] ?? '').toString()),
        ),
    ];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Theme(
        data: RedesignTheme.theme,
        child: StatefulBuilder(
          builder: (ctx, setModal) {
            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: Container(
                decoration: const BoxDecoration(
                  color: RedesignColors.primario800,
                  borderRadius:
                      BorderRadius.vertical(top: Radius.circular(24)),
                ),
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Align(
                      alignment: Alignment.centerRight,
                      child: GestureDetector(
                        onTap: () => Navigator.pop(ctx),
                        child: const Icon(Icons.close_rounded,
                            color: RedesignColors.primario300),
                      ),
                    ),
                    const Text(
                      'Editar series',
                      style: TextStyle(
                        fontFamily: 'Metropolis',
                        color: RedesignColors.primario50,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      exerciseName,
                      style: const TextStyle(
                        fontFamily: 'Metropolis',
                        color: RedesignColors.secundario300,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: const [
                        SizedBox(width: 24, child: Text('#',
                            style: TextStyle(
                                color: RedesignColors.primario400,
                                fontFamily: 'Metropolis',
                                fontSize: 13))),
                        SizedBox(width: 10),
                        Expanded(
                            child: Text('Peso',
                                style: TextStyle(
                                    color: RedesignColors.primario400,
                                    fontFamily: 'Metropolis',
                                    fontSize: 13))),
                        SizedBox(width: 10),
                        Expanded(
                            child: Text('Repeticiones',
                                style: TextStyle(
                                    color: RedesignColors.primario400,
                                    fontFamily: 'Metropolis',
                                    fontSize: 13))),
                        SizedBox(width: 40),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          children: [
                            for (var i = 0; i < rows.length; i++) ...[
                              Row(
                                children: [
                                  SizedBox(
                                    width: 24,
                                    child: Text(
                                      '${i + 1}',
                                      style: const TextStyle(
                                        fontFamily: 'Metropolis',
                                        color: RedesignColors.primario50,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _MiniField(
                                      controller: rows[i].wc,
                                      suffix: 'kg',
                                      isInteger: false,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _MiniField(
                                      controller: rows[i].rc,
                                      suffix: 'reps',
                                      isInteger: true,
                                    ),
                                  ),
                                  SizedBox(
                                    width: 40,
                                    child: IconButton(
                                      onPressed: () =>
                                          setModal(() => rows.removeAt(i)),
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        color: RedesignColors.primario400,
                                        size: 20,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                            ],
                          ],
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => setModal(() => rows.add((
                              wc: TextEditingController(),
                              rc: TextEditingController(),
                            ))),
                        icon: const Icon(Icons.add_rounded,
                            color: RedesignColors.secundario300, size: 18),
                        label: const Text(
                          'Agregar serie',
                          style: TextStyle(
                            fontFamily: 'Metropolis',
                            color: RedesignColors.secundario300,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(0, 36)),
                      ),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: () {
                        final newW = <int, double>{};
                        final newR = <int, int>{};
                        for (var i = 0; i < rows.length; i++) {
                          final wv = double.tryParse(
                              rows[i].wc.text.trim().replaceAll(',', '.'));
                          final rv = int.tryParse(rows[i].rc.text.trim());
                          newW[i + 1] = wv ?? 0;
                          newR[i + 1] = rv ?? 0;
                        }
                        setState(() {
                          if (newW.isEmpty) {
                            _recordedWeights.remove(ex);
                            _recordedReps.remove(ex);
                          } else {
                            _recordedWeights[ex] = newW;
                            _recordedReps[ex] = newR;
                          }
                        });
                        _saveDraft();
                        Navigator.pop(ctx);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: RedesignColors.actionPrimary,
                        foregroundColor: RedesignColors.onActionPrimary,
                        minimumSize: const Size(double.infinity, 52),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(30)),
                      ),
                      child: const Text(
                        'Guardar series',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'Metropolis',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Helper widgets
// ---------------------------------------------------------------------------

/// Single-line text that, when it overflows, slowly scrolls to reveal the
/// rest and loops back (marquee), instead of being cut with an ellipsis.
class _AutoScrollText extends StatefulWidget {
  final String text;
  final TextStyle style;
  const _AutoScrollText({super.key, required this.text, required this.style});

  @override
  State<_AutoScrollText> createState() => _AutoScrollTextState();
}

class _AutoScrollTextState extends State<_AutoScrollText> {
  final _controller = ScrollController();
  bool _running = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loop());
  }

  Future<void> _loop() async {
    if (_running) return;
    _running = true;
    while (mounted && _controller.hasClients) {
      final max = _controller.position.maxScrollExtent;
      if (max <= 0) break;
      await Future.delayed(const Duration(milliseconds: 1500));
      if (!mounted || !_controller.hasClients) break;
      await _controller.animateTo(
        max,
        duration: Duration(milliseconds: (max * 30).round()),
        curve: Curves.linear,
      );
      await Future.delayed(const Duration(milliseconds: 1200));
      if (!mounted || !_controller.hasClients) break;
      await _controller.animateTo(
        0,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOut,
      );
    }
    _running = false;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: Text(widget.text, maxLines: 1, softWrap: false, style: widget.style),
    );
  }
}

class _CircleIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _CircleIconButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: const BoxDecoration(
          color: RedesignColors.primario700,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: Colors.white, size: 22),
      ),
    );
  }
}

class _VerComoSeHace extends StatelessWidget {
  final VoidCallback onTap;
  const _VerComoSeHace({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: RedesignColors.primario700,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(
                color: RedesignColors.actionPrimary,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.play_arrow_rounded,
                  color: RedesignColors.onActionPrimary, size: 26),
            ),
            const SizedBox(width: 14),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Ver cómo se hace',
                    style: TextStyle(
                      fontFamily: 'Metropolis',
                      color: RedesignColors.primario50,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Video y técnica',
                    style: TextStyle(
                      fontFamily: 'Metropolis',
                      color: RedesignColors.primario400,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded,
                color: RedesignColors.primario300),
          ],
        ),
      ),
    );
  }
}

class _HistorialDePeso extends StatelessWidget {
  final List<Map<String, dynamic>> sessions;
  final String exIndexStr;
  final bool isLoading;
  final VoidCallback onGoToHistory;

  const _HistorialDePeso({
    required this.sessions,
    required this.exIndexStr,
    required this.isLoading,
    required this.onGoToHistory,
  });

  String _line(Map<String, dynamic> session) {
    final sl = (session['set_logs'] as Map?)?[exIndexStr] as Map?;
    final rl = (session['reps_logs'] as Map?)?[exIndexStr] as Map?;
    if (sl == null || sl.isEmpty) return '';
    final keys = sl.keys.map((k) => int.tryParse(k.toString()) ?? 0).toList()
      ..sort();
    return keys.map((k) {
      final wv = sl[k.toString()];
      final rv = rl?[k.toString()];
      final wStr = wv is num
          ? (wv % 1 == 0 ? wv.toInt().toString() : wv.toString())
          : '$wv';
      return '$wStr kg x ${rv ?? '-'}';
    }).join(' | ');
  }

  String _date(Map<String, dynamic> session) {
    final raw = session['created_at'] ?? session['started_at'];
    if (raw is! String) return '';
    final d = DateTime.tryParse(raw)?.toLocal();
    if (d == null) return '';
    return '${d.day} ${_monthAbbr[d.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    final rows = <Map<String, dynamic>>[
      for (final s in sessions)
        if (_line(s).isNotEmpty) s
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: RedesignColors.primario700,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Historial de peso',
            style: TextStyle(
              fontFamily: 'Metropolis',
              color: RedesignColors.primario50,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          const Text(
            'peso | reps por serie',
            style: TextStyle(
              fontFamily: 'Metropolis',
              color: RedesignColors.primario400,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 12),
          if (isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('Cargando…',
                  style: TextStyle(
                      color: RedesignColors.primario400,
                      fontFamily: 'Metropolis',
                      fontSize: 13)),
            )
          else if (rows.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('Sin registros previos de este ejercicio.',
                  style: TextStyle(
                      color: RedesignColors.primario400,
                      fontFamily: 'Metropolis',
                      fontSize: 13)),
            )
          else
            for (var i = 0; i < rows.length; i++) ...[
              const Divider(height: 1, color: RedesignColors.primario600),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 52,
                      child: Text(
                        _date(rows[i]),
                        style: TextStyle(
                          fontFamily: 'Metropolis',
                          color: i == 0
                              ? RedesignColors.secundario300
                              : RedesignColors.primario400,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _line(rows[i]),
                        style: TextStyle(
                          fontFamily: 'Metropolis',
                          color: i == 0
                              ? RedesignColors.secundario300
                              : RedesignColors.primario200,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          const SizedBox(height: 6),
          GestureDetector(
            onTap: onGoToHistory,
            child: const Text(
              'Ir al historial',
              style: TextStyle(
                fontFamily: 'Metropolis',
                color: RedesignColors.secundario300,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ValueBox extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool isInteger;
  final String? hint;

  const _ValueBox({
    required this.label,
    required this.controller,
    required this.focusNode,
    required this.isInteger,
    this.hint,
  });

  static const double _maxFont = 34;
  static const double _minFont = 16;

  static TextStyle _style(double size, Color color) => TextStyle(
        fontFamily: 'Metropolis',
        color: color,
        fontSize: size,
        fontWeight: FontWeight.w700,
        height: 1.0,
      );

  /// Largest font (<= 34) at which [text] fits in [maxWidth]. Superset cards
  /// make the boxes narrow, so a range hint like "10-12" got clipped.
  static double fitFontSize(String text, double maxWidth) {
    if (text.isEmpty || maxWidth <= 0) return _maxFont;
    final tp = TextPainter(
      text: TextSpan(text: text, style: _style(_maxFont, Colors.white)),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();
    final w = tp.width;
    tp.dispose();
    if (w <= maxWidth) return _maxFont;
    return (_maxFont * maxWidth / w).clamp(_minFont, _maxFont);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 110,
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
      decoration: BoxDecoration(
        color: RedesignColors.primario800,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: 'Metropolis',
              color: RedesignColors.primario300,
              fontSize: 14,
            ),
          ),
          Expanded(
            child: Center(
              child: LayoutBuilder(
                builder: (context, constraints) =>
                    ValueListenableBuilder<TextEditingValue>(
                  valueListenable: controller,
                  builder: (context, value, _) {
                    final shown =
                        value.text.isNotEmpty ? value.text : (hint ?? '0');
                    // Leave room for the cursor.
                    final size =
                        fitFontSize(shown, constraints.maxWidth - 4);
                    return TextField(
                      controller: controller,
                      focusNode: focusNode,
                      keyboardType:
                          TextInputType.numberWithOptions(decimal: !isInteger),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(isInteger
                            ? RegExp(r'[0-9]')
                            : RegExp(r'[0-9.,]')),
                      ],
                      textAlign: TextAlign.center,
                      cursorColor: RedesignColors.actionPrimary,
                      style: _style(size, RedesignColors.primario50),
                      decoration: InputDecoration(
                        isCollapsed: true,
                        border: InputBorder.none,
                        hintText: hint ?? '0',
                        hintMaxLines: 1,
                        hintStyle: _style(size, RedesignColors.primario500),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WarningBanner extends StatelessWidget {
  final String text;
  const _WarningBanner({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: RedesignColors.peligro600,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline, color: Colors.white, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontFamily: 'Metropolis',
                color: Colors.white,
                fontSize: 14,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Reminder shown on the series that carries a dropset. Drops are not logged.
class _DropsetBanner extends StatelessWidget {
  final String text;
  const _DropsetBanner({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: RedesignColors.actionPrimary.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: RedesignColors.actionPrimary),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.trending_down_rounded,
              color: RedesignColors.actionPrimary, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontFamily: 'Metropolis',
                color: RedesignColors.primario50,
                fontSize: 14,
                fontWeight: FontWeight.w600,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CoachNote extends StatelessWidget {
  final String text;
  const _CoachNote({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: RedesignColors.primario700,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.lightbulb_outline_rounded,
              color: RedesignColors.advertencia400, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontFamily: 'Metropolis',
                color: RedesignColors.primario200,
                fontSize: 14,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Edits one series' note. Owns its controller so it outlives the route's
/// exit animation.
class _SetNoteDialog extends StatefulWidget {
  final int setNumber;
  final String initial;

  const _SetNoteDialog({required this.setNumber, required this.initial});

  @override
  State<_SetNoteDialog> createState() => _SetNoteDialogState();
}

class _SetNoteDialogState extends State<_SetNoteDialog> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: RedesignTheme.theme,
      child: AlertDialog(
        backgroundColor: RedesignColors.primario800,
        title: Text(
          'Nota · serie ${widget.setNumber}',
          style: const TextStyle(
            fontFamily: 'Metropolis',
            color: RedesignColors.primario50,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: TextField(
          key: const Key('set-note-field'),
          controller: _ctrl,
          autofocus: true,
          maxLines: 3,
          minLines: 1,
          maxLength: kMaxSetNoteLength,
          textCapitalization: TextCapitalization.sentences,
          style: const TextStyle(
            fontFamily: 'Metropolis',
            color: RedesignColors.primario50,
            fontSize: 15,
          ),
          decoration: const InputDecoration(
            hintText: 'Ej: me costó la última rep',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          TextButton(
            key: const Key('set-note-save'),
            onPressed: () => Navigator.pop(context, _ctrl.text),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
  }
}

/// "Agregar nota" link for the current series (or the note itself, tap to
/// edit) plus last time's note for the same series as a subtle hint.
class _SetNoteRow extends StatelessWidget {
  final String? note;
  final String? previousNote;
  final VoidCallback? onTap;

  /// False when the add button is rendered in the section header: only the
  /// saved note (tap to edit) and last time's hint are shown, with top gap.
  final bool showButton;

  const _SetNoteRow({
    super.key,
    required this.note,
    required this.previousNote,
    required this.onTap,
    this.showButton = true,
  });

  @override
  Widget build(BuildContext context) {
    final hasNote = note != null && note!.isNotEmpty;
    if (!showButton && !hasNote && previousNote == null) {
      return const SizedBox.shrink();
    }
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (previousNote != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              'La vez pasada: $previousNote',
              key: const Key('previous-set-note'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: 'Metropolis',
                color: RedesignColors.primario400,
                fontSize: 13,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        if (showButton || hasNote)
          GestureDetector(
            key: showButton ? const Key('set-note-button') : null,
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    hasNote ? Icons.sticky_note_2_outlined : Icons.edit_note_rounded,
                    size: 18,
                    color: RedesignColors.secundario300,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      hasNote ? note! : 'Agregar nota a esta serie',
                      style: TextStyle(
                        fontFamily: 'Metropolis',
                        color: hasNote
                            ? RedesignColors.primario200
                            : RedesignColors.secundario300,
                        fontSize: 14,
                        fontWeight: hasNote ? FontWeight.w500 : FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
    return showButton
        ? column
        : Padding(padding: const EdgeInsets.only(top: 12), child: column);
  }
}

class _SerieHoyRow extends StatelessWidget {
  final int setNumber;
  final double? weight;
  final int? reps;

  const _SerieHoyRow({
    required this.setNumber,
    required this.weight,
    required this.reps,
  });

  @override
  Widget build(BuildContext context) {
    final wStr = weight == null
        ? '-'
        : (weight! % 1 == 0 ? weight!.toInt().toString() : weight!.toString());
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: RedesignColors.primario700,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Text(
            'Serie $setNumber',
            style: const TextStyle(
              fontFamily: 'Metropolis',
              color: RedesignColors.primario300,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          const Spacer(),
          Text(
            '$wStr kg x ${reps ?? '-'} reps',
            style: const TextStyle(
              fontFamily: 'Metropolis',
              color: RedesignColors.primario50,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _ExitSerieRow extends StatelessWidget {
  final String label;
  final String value;
  final bool highlight;

  const _ExitSerieRow({
    required this.label,
    required this.value,
    required this.highlight,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          label,
          style: const TextStyle(
            fontFamily: 'Metropolis',
            color: RedesignColors.primario400,
            fontSize: 14,
          ),
        ),
        const Spacer(),
        Text(
          value,
          style: TextStyle(
            fontFamily: 'Metropolis',
            color: highlight
                ? RedesignColors.primario50
                : RedesignColors.primario400,
            fontSize: 14,
            fontWeight: highlight ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
      ],
    );
  }
}

class _MiniField extends StatelessWidget {
  final TextEditingController controller;
  final String suffix;
  final bool isInteger;

  const _MiniField({
    required this.controller,
    required this.suffix,
    required this.isInteger,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: RedesignColors.secundario900,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              keyboardType:
                  TextInputType.numberWithOptions(decimal: !isInteger),
              inputFormatters: [
                FilteringTextInputFormatter.allow(
                    isInteger ? RegExp(r'[0-9]') : RegExp(r'[0-9.,]')),
              ],
              style: const TextStyle(
                fontFamily: 'Metropolis',
                color: RedesignColors.primario50,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                suffixText: suffix,
                suffixStyle: const TextStyle(
                  fontFamily: 'Metropolis',
                  color: RedesignColors.primario400,
                  fontSize: 13,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
