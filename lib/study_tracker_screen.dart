// ─────────────────────────────────────────────────────────────────────────────
// study_tracker_screen.dart
// ─────────────────────────────────────────────────────────────────────────────

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:ramotrainer/dictionary_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'consts.dart';
// import 'dictionary_screen.dart'; // DictionaryService, DictionaryEntry

// ─────────────────────────────────────────────────────────────────────────────
// Data model
// ─────────────────────────────────────────────────────────────────────────────

enum SessionType {
  shadowing,
  dailyLesson,
  wordCoach,
  phraseTrainer,
  listening,
  other,
}

extension SessionTypeX on SessionType {
  String get label {
    switch (this) {
      case SessionType.shadowing:
        return 'Shadowing';
      case SessionType.dailyLesson:
        return 'Daily lesson';
      case SessionType.wordCoach:
        return 'Word coach';
      case SessionType.phraseTrainer:
        return 'Phrase trainer';
      case SessionType.listening:
        return 'Video listening';
      case SessionType.other:
        return 'Study';
    }
  }

  Color get color {
    switch (this) {
      case SessionType.shadowing:
        return AppTokens.accent;
      case SessionType.dailyLesson:
        return AppTokens.teal;
      case SessionType.wordCoach:
        return AppTokens.gold;
      case SessionType.phraseTrainer:
        return AppTokens.orange;
      case SessionType.listening:
        return AppTokens.blue;
      case SessionType.other:
        return AppTokens.blue;
    }
  }

  IconData get icon {
    switch (this) {
      case SessionType.shadowing:
        return Icons.mic_rounded;
      case SessionType.dailyLesson:
        return Icons.calendar_today_rounded;
      case SessionType.wordCoach:
        return Icons.bar_chart_rounded;
      case SessionType.phraseTrainer:
        return Icons.edit_note_rounded;
      case SessionType.listening:
        return Icons.headphones_rounded;
      case SessionType.other:
        return Icons.school_rounded;
    }
  }

  String get key => name;
}

class StudySession {
  const StudySession({
    required this.type,
    required this.startedAt,
    required this.durationMinutes,
    this.wordsCount = 0,
    this.shadowingRounds = 0,
    this.subtitle = '',
  });

  final SessionType type;
  final DateTime startedAt;
  final int durationMinutes;
  final int wordsCount;
  final int shadowingRounds;
  final String subtitle;

  Map<String, dynamic> toJson() => {
        'type': type.key,
        'startedAt': startedAt.toIso8601String(),
        'durationMinutes': durationMinutes,
        'wordsCount': wordsCount,
        'shadowingRounds': shadowingRounds,
        'subtitle': subtitle,
      };

  factory StudySession.fromJson(Map<String, dynamic> j) => StudySession(
        type: SessionType.values.firstWhere(
          (e) => e.key == j['type'],
          orElse: () => SessionType.other,
        ),
        startedAt: DateTime.parse(j['startedAt'] as String),
        durationMinutes: j['durationMinutes'] as int,
        wordsCount: (j['wordsCount'] as int?) ?? 0,
        shadowingRounds: (j['shadowingRounds'] as int?) ?? 0,
        subtitle: (j['subtitle'] as String?) ?? '',
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// BrainReviewService
// Stores which words the user has marked as "stored in brain" today.
// Key: brain_review_v1 → List<{ word, markedAt }>
// ─────────────────────────────────────────────────────────────────────────────

class BrainReviewService {
  BrainReviewService._();

  static const _kKey = 'brain_review_v1';

  // ── Internal helpers ─────────────────────────────────────────────────────

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  static Future<List<Map<String, dynamic>>> _loadRaw() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kKey) ?? '[]';
    try {
      return (jsonDecode(raw) as List)
          .cast<Map<String, dynamic>>()
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _saveRaw(List<Map<String, dynamic>> list) async {
    // Prune entries older than 30 days to keep storage lean
    final cutoff = DateTime.now().subtract(const Duration(days: 30));
    final pruned = list.where((e) {
      try {
        final marked = DateTime.parse(e['markedAt'] as String);
        return !marked.isBefore(cutoff);
      } catch (_) {
        return false;
      }
    }).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKey, jsonEncode(pruned));
  }

  // ── Public API ───────────────────────────────────────────────────────────

  /// Returns the set of words marked as memorised TODAY.
  static Future<Set<String>> loadTodayMarked() async {
    final all = await _loadRaw();
    final todayStr = _today().toIso8601String();
    return all
        .where((e) {
          final marked = DateTime.parse(e['markedAt'] as String);
          final markedDay =
              DateTime(marked.year, marked.month, marked.day).toIso8601String();
          return markedDay == todayStr;
        })
        .map((e) => e['word'] as String)
        .toSet();
  }

  /// Returns count of words marked today.
  static Future<int> countToday() async =>
      (await loadTodayMarked()).length;

  /// Toggles a word's brain-mark for today.
  /// Returns true if the word is now marked, false if it was removed.
  static Future<bool> toggleMark(String word) async {
    final all = await _loadRaw();
    final todayStr = _today().toIso8601String();

    // Check if already marked today
    final existingIndex = all.indexWhere((e) {
      if ((e['word'] as String).toLowerCase() != word.toLowerCase())
        return false;
      final marked = DateTime.parse(e['markedAt'] as String);
      final markedDay =
          DateTime(marked.year, marked.month, marked.day).toIso8601String();
      return markedDay == todayStr;
    });

    if (existingIndex != -1) {
      // Already marked → remove (toggle off)
      all.removeAt(existingIndex);
      await _saveRaw(all);
      return false;
    } else {
      // Not marked → add (toggle on)
      // Remove any older marks for same word first (keep history clean)
      all.removeWhere(
          (e) => (e['word'] as String).toLowerCase() == word.toLowerCase());
      all.insert(0, {
        'word': word,
        'markedAt': DateTime.now().toIso8601String(),
      });
      await _saveRaw(all);
      return true;
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// StudyLog
// ─────────────────────────────────────────────────────────────────────────────

class StudyLog {
  StudyLog._();

  static const _kSessions = 'study_sessions_v1';
  static const _kGoal = 'study_goal_minutes';
  static const _kStreak = 'study_streak';
  static const _kLastDate = 'study_streak_date';

  static final ValueNotifier<int> onChange = ValueNotifier(0);

  static DateTime? _activeStart;
  static SessionType? _activeType;
  static int _activeRounds = 0;
  static int _activeWords = 0;
  static String _activeSubtitle = '';

  static void start({
    required SessionType type,
    String subtitle = '',
  }) {
    _activeStart = DateTime.now();
    _activeType = type;
    _activeSubtitle = subtitle;
    _activeRounds = 0;
    _activeWords = 0;
  }

  static void addRound() => _activeRounds++;
  static void addWords(int n) => _activeWords += n;

  static Future<void> end() async {
    final start = _activeStart;
    final type = _activeType;
    if (start == null || type == null) return;

    final mins = DateTime.now().difference(start).inMinutes;
    if (mins > 0) {
      await record(StudySession(
        type: type,
        startedAt: start,
        durationMinutes: mins,
        shadowingRounds: _activeRounds,
        wordsCount: _activeWords,
        subtitle: _activeSubtitle,
      ));
    }

    _activeStart = null;
    _activeType = null;
    _activeRounds = 0;
    _activeWords = 0;
    _activeSubtitle = '';
  }

  static Future<void> record(StudySession session) async {
    final prefs = await SharedPreferences.getInstance();

    final raw = prefs.getString(_kSessions) ?? '[]';
    final list = (jsonDecode(raw) as List)
        .map((e) => StudySession.fromJson(e as Map<String, dynamic>))
        .toList();
    list.insert(0, session);

    final cutoff = DateTime.now().subtract(const Duration(days: 90));
    final trimmed =
        list.where((s) => s.startedAt.isAfter(cutoff)).toList();
    await prefs.setString(
      _kSessions,
      jsonEncode(trimmed.map((s) => s.toJson()).toList()),
    );

    await _updateStreak(prefs);
    onChange.value++;
  }

  static Future<List<StudySession>> loadToday() async {
    final all = await _loadAll();
    final today = _dateOnly(DateTime.now());
    return all.where((s) => _dateOnly(s.startedAt) == today).toList();
  }

  static Future<List<int>> loadWeekMinutes() async {
    final all = await _loadAll();
    final result = List<int>.filled(7, 0);
    final now = DateTime.now();
    for (final s in all) {
      final diff =
          _dateOnly(now).difference(_dateOnly(s.startedAt)).inDays;
      if (diff >= 0 && diff < 7) {
        result[6 - diff] += s.durationMinutes;
      }
    }
    return result;
  }

  static Future<int> loadGoal() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_kGoal) ?? 60;
  }

  static Future<void> saveGoal(int minutes) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kGoal, minutes);
  }

  static Future<int> loadStreak() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_kStreak) ?? 0;
  }

  static Future<List<StudySession>> _loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kSessions) ?? '[]';
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) =>
              StudySession.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _updateStreak(SharedPreferences prefs) async {
    final today = _dateOnly(DateTime.now());
    final lastStr = prefs.getString(_kLastDate);
    final last =
        lastStr != null ? DateTime.parse(lastStr) : null;

    if (last == null) {
      await prefs.setInt(_kStreak, 1);
      await prefs.setString(_kLastDate, today.toIso8601String());
      return;
    }

    final diff = today.difference(last).inDays;
    if (diff == 0) return;
    if (diff == 1) {
      final cur = prefs.getInt(_kStreak) ?? 0;
      await prefs.setInt(_kStreak, cur + 1);
    } else {
      await prefs.setInt(_kStreak, 1);
    }
    await prefs.setString(_kLastDate, today.toIso8601String());
  }

  static DateTime _dateOnly(DateTime d) =>
      DateTime(d.year, d.month, d.day);
}

// ─────────────────────────────────────────────────────────────────────────────
// StudyTrackerScreen
// ─────────────────────────────────────────────────────────────────────────────

class StudyTrackerScreen extends StatefulWidget {
  const StudyTrackerScreen({super.key});

  @override
  State<StudyTrackerScreen> createState() => _StudyTrackerScreenState();
}

class _StudyTrackerScreenState extends State<StudyTrackerScreen> {
  bool _loading = true;

  List<StudySession> _todaySessions = [];
  List<int> _weekMinutes = List.filled(7, 0);
  int _streak = 0;
  int _goalMinutes = 60;
  int _brainCountToday = 0;

  int get _todayMinutes =>
      _todaySessions.fold(0, (s, e) => s + e.durationMinutes);
  int get _todayWords =>
      _todaySessions.fold(0, (s, e) => s + e.wordsCount);
  int get _shadowingRounds =>
      _todaySessions.fold(0, (s, e) => s + e.shadowingRounds);
  int get _listeningMinutes => _todaySessions
      .where((s) => s.type == SessionType.listening)
      .fold(0, (s, e) => s + e.durationMinutes);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final results = await Future.wait([
      StudyLog.loadToday(),
      StudyLog.loadWeekMinutes(),
      StudyLog.loadStreak(),
      StudyLog.loadGoal(),
      BrainReviewService.countToday(),
    ]);
    if (!mounted) return;
    setState(() {
      _todaySessions = results[0] as List<StudySession>;
      _weekMinutes = results[1] as List<int>;
      _streak = results[2] as int;
      _goalMinutes = results[3] as int;
      _brainCountToday = results[4] as int;
      _loading = false;
    });
  }

  Future<void> _editGoal() async {
    int temp = _goalMinutes;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTokens.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppTokens.radiusLg)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTokens.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'Daily goal',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: AppTokens.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'How many minutes do you want to study each day?',
                style: TextStyle(
                    fontSize: 14, color: AppTokens.textSecondary),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Text(
                    '$temp min',
                    style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w600,
                      color: AppTokens.teal,
                    ),
                  ),
                  const Spacer(),
                ],
              ),
              Slider(
                value: temp.toDouble(),
                min: 10,
                max: 180,
                divisions: 17,
                activeColor: AppTokens.teal,
                inactiveColor: AppTokens.bgElevated,
                onChanged: (v) => setSt(() => temp = v.round()),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTokens.teal,
                    foregroundColor: AppTokens.bgDeep,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                          AppTokens.radiusMd),
                    ),
                    padding:
                        const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: () async {
                    await StudyLog.saveGoal(temp);
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted)
                      setState(() => _goalMinutes = temp);
                  },
                  child: const Text('Save goal',
                      style: TextStyle(fontSize: 16)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Opens the brain review bottom sheet.
  /// On close, records a net StudySession for any newly marked words,
  /// then reloads the tracker state.
  Future<void> _openBrainReview() async {
    // Snapshot count before opening
    final countBefore = _brainCountToday;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _BrainReviewSheet(),
    );

    // After sheet closes, get new count
    final countAfter = await BrainReviewService.countToday();
    final netNew = countAfter - countBefore;

    // Record session only if user marked new words
    if (netNew > 0) {
      await StudyLog.record(StudySession(
        type: SessionType.wordCoach,
        startedAt: DateTime.now(),
        durationMinutes: 0,
        wordsCount: netNew,
        subtitle: 'Brain review',
      ));
    }

    // Reload everything
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgDeep,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon:
              const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          color: AppTokens.textSecondary,
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Study tracker',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: AppTokens.textPrimary,
              ),
            ),
            Text(
              _todayDateLabel(),
              style: const TextStyle(
                  fontSize: 12, color: AppTokens.textSecondary),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune_rounded, size: 20),
            color: AppTokens.textSecondary,
            tooltip: 'Edit goal',
            onPressed: _editGoal,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.5),
          child:
              Container(height: 0.5, color: AppTokens.border),
        ),
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(
                color: AppTokens.accent,
                strokeWidth: 2,
              ),
            )
          : RefreshIndicator(
              color: AppTokens.teal,
              backgroundColor: AppTokens.bgCard,
              onRefresh: _load,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding:
                    const EdgeInsets.fromLTRB(20, 16, 20, 40),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── Streak banner ──────────────────────────────
                    _StreakBanner(
                      streak: _streak,
                      daysThisWeek: _weekMinutes
                          .where((m) => m > 0)
                          .length,
                    ),
                    const SizedBox(height: 14),

                    // ── Stat grid ──────────────────────────────────
                    _StatGrid(
                      minutes: _todayMinutes,
                      words: _todayWords,
                      shadowingRounds: _shadowingRounds,
                      listeningMinutes: _listeningMinutes,
                    ),
                    const SizedBox(height: 20),

                    // ── Today's sessions ───────────────────────────
                    _sectionLabel("Today's sessions"),
                    const SizedBox(height: 10),
                    _todaySessions.isEmpty
                        ? _EmptySessionsCard()
                        : Column(
                            children: _todaySessions
                                .map((s) => Padding(
                                      padding:
                                          const EdgeInsets.only(
                                              bottom: 8),
                                      child:
                                          _SessionRow(session: s),
                                    ))
                                .toList(),
                          ),
                    const SizedBox(height: 20),

                    // ── Week chart ─────────────────────────────────
                    _sectionLabel('This week'),
                    const SizedBox(height: 10),
                    _WeekChart(minutesPerDay: _weekMinutes),
                    const SizedBox(height: 20),

                    // ── Goal card ──────────────────────────────────
                    _GoalCard(
                      minutesToday: _todayMinutes,
                      goal: _goalMinutes,
                      onEdit: _editGoal,
                    ),
                    const SizedBox(height: 20),

                    // ── Brain review section ───────────────────────
                    _sectionLabel('Brain review'),
                    const SizedBox(height: 10),
                    _BrainReviewEntryCard(
                      markedToday: _brainCountToday,
                      onTap: _openBrainReview,
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _sectionLabel(String text) => Text(
        text.toUpperCase(),
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: AppTokens.textMuted,
          letterSpacing: 0.8,
        ),
      );

  String _todayDateLabel() {
    final now = DateTime.now();
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final day = days[now.weekday - 1];
    final month = months[now.month - 1];
    return 'Today · $day ${now.day} $month';
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// _BrainReviewEntryCard
// The tappable card shown at the bottom of StudyTrackerScreen.
// ─────────────────────────────────────────────────────────────────────────────

class _BrainReviewEntryCard extends StatelessWidget {
  const _BrainReviewEntryCard({
    required this.markedToday,
    required this.onTap,
  });

  final int markedToday;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
            horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: AppTokens.bgCard,
          borderRadius:
              BorderRadius.circular(AppTokens.radiusLg),
          border: Border.all(color: AppTokens.border),
        ),
        child: Row(
          children: [
            // Brain icon container
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: const Color(0xFF7C3AED).withOpacity(0.12),
                borderRadius:
                    BorderRadius.circular(AppTokens.radiusMd),
              ),
              child: const Center(
                child: Text('🧠', style: TextStyle(fontSize: 22)),
              ),
            ),
            const SizedBox(width: 14),

            // Text column
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Review saved words',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppTokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    markedToday == 0
                        ? 'Tap to mark words you know today'
                        : '$markedToday word${markedToday == 1 ? '' : 's'} marked as memorised today',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),

            // Badge + chevron
            if (markedToday > 0) ...[
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color:
                      const Color(0xFF7C3AED).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '$markedToday 🧠',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF7C3AED),
                  ),
                ),
              ),
              const SizedBox(width: 6),
            ],
            const Icon(
              Icons.chevron_right_rounded,
              color: AppTokens.textMuted,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// _BrainReviewSheet
// Full bottom sheet listing all saved dictionary words.
// ─────────────────────────────────────────────────────────────────────────────

class _BrainReviewSheet extends StatefulWidget {
  const _BrainReviewSheet();

  @override
  State<_BrainReviewSheet> createState() => _BrainReviewSheetState();
}

class _BrainReviewSheetState extends State<_BrainReviewSheet> {
  bool _loading = true;
  List<DictionaryEntry> _words = [];
  Set<String> _markedToday = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final results = await Future.wait([
      DictionaryService.loadDictionary(),
      BrainReviewService.loadTodayMarked(),
    ]);
    if (!mounted) return;

    final words = results[0] as List<DictionaryEntry>;
    final marked = results[1] as Set<String>;

    // Sort: unmarked first (in original dict order), marked today at bottom
    final unmarked = words
        .where((w) => !marked.contains(w.word))
        .toList();
    final markedList = words
        .where((w) => marked.contains(w.word))
        .toList();

    setState(() {
      _words = [...unmarked, ...markedList];
      _markedToday = marked;
      _loading = false;
    });
  }

  Future<void> _toggle(String word) async {
    final nowMarked =
        await BrainReviewService.toggleMark(word);

    setState(() {
      if (nowMarked) {
        _markedToday.add(word);
      } else {
        _markedToday.remove(word);
      }

      // Re-sort in place: unmarked first, marked at bottom
      final unmarked = _words
          .where((w) => !_markedToday.contains(w.word))
          .toList();
      final marked = _words
          .where((w) => _markedToday.contains(w.word))
          .toList();
      _words = [...unmarked, ...marked];
    });
  }

  Color _articleColor(String? article) {
    switch (article?.toLowerCase()) {
      case 'der':
        return Colors.blue;
      case 'die':
        return Colors.pink;
      case 'das':
        return Colors.green;
      default:
        return Colors.grey;
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.of(context).size.height;
    final markedCount = _markedToday.length;
    final totalCount = _words.length;

    return Container(
      height: screenH * 0.88,
      decoration: const BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppTokens.radiusLg),
        ),
      ),
      child: Column(
        children: [
          // ── Handle ────────────────────────────────────────────────
          const SizedBox(height: 12),
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppTokens.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // ── Header ────────────────────────────────────────────────
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                const Text('🧠',
                    style: TextStyle(fontSize: 22)),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Brain review',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AppTokens.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded,
                      color: AppTokens.textSecondary,
                      size: 20),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),

          // ── Progress pill ─────────────────────────────────────────
          if (!_loading) ...[
            const SizedBox(height: 6),
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  // Progress bar
                  Expanded(
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment:
                              MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              totalCount == 0
                                  ? 'No words saved yet'
                                  : '$markedCount / $totalCount words memorised today',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTokens.textSecondary,
                              ),
                            ),
                            if (totalCount > 0)
                              Text(
                                '${totalCount == 0 ? 0 : (markedCount / totalCount * 100).round()}%',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTokens.textMuted,
                                ),
                              ),
                          ],
                        ),
                        if (totalCount > 0) ...[
                          const SizedBox(height: 6),
                          ClipRRect(
                            borderRadius:
                                BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: totalCount == 0
                                  ? 0
                                  : markedCount / totalCount,
                              minHeight: 4,
                              backgroundColor:
                                  AppTokens.bgElevated,
                              valueColor:
                                  const AlwaysStoppedAnimation(
                                Color(0xFF7C3AED),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 12),
          Divider(
              height: 1, color: AppTokens.border, thickness: 1),

          // ── Word list ─────────────────────────────────────────────
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(
                      color: AppTokens.accent,
                      strokeWidth: 2,
                    ),
                  )
                : _words.isEmpty
                    ? _EmptyBrainState()
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        itemCount: _words.length,
                        separatorBuilder: (_, __) =>
                            const SizedBox(height: 8),
                        itemBuilder: (context, i) {
                          final entry = _words[i];
                          final isMarked = _markedToday
                              .contains(entry.word);
                          return _BrainWordCard(
                            entry: entry,
                            isMarked: isMarked,
                            articleColor:
                                _articleColor(entry.article),
                            onToggle: () =>
                                _toggle(entry.word),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// _BrainWordCard
// A single row: [article] word  Arabic  [🧠 button]
// ─────────────────────────────────────────────────────────────────────────────

class _BrainWordCard extends StatefulWidget {
  const _BrainWordCard({
    required this.entry,
    required this.isMarked,
    required this.articleColor,
    required this.onToggle,
  });

  final DictionaryEntry entry;
  final bool isMarked;
  final Color articleColor;
  final VoidCallback onToggle;

  @override
  State<_BrainWordCard> createState() => _BrainWordCardState();
}

class _BrainWordCardState extends State<_BrainWordCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _scale = Tween<double>(begin: 1.0, end: 1.25).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeOut),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _handleTap() {
    _ctrl.forward().then((_) => _ctrl.reverse());
    widget.onToggle();
  }

  @override
  Widget build(BuildContext context) {
    final isMarked = widget.isMarked;
    const purple = Color(0xFF7C3AED);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      padding:
          const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isMarked
            ? purple.withOpacity(0.08)
            : AppTokens.bgElevated,
        borderRadius:
            BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(
          color: isMarked
              ? purple.withOpacity(0.35)
              : AppTokens.border,
          width: isMarked ? 1.5 : 1,
        ),
      ),
      child: Row(
        children: [
          // ── Article pill ─────────────────────────────────────────
          if (widget.entry.article != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: widget.articleColor.withOpacity(0.12),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                    color: widget.articleColor.withOpacity(0.4)),
              ),
              child: Text(
                widget.entry.article!,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: widget.articleColor,
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],

          // ── Word ─────────────────────────────────────────────────
          Expanded(
            child: Text(
              widget.entry.word,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: isMarked
                    ? purple
                    : AppTokens.textPrimary,
                decoration: isMarked
                    ? TextDecoration.none
                    : null,
              ),
            ),
          ),

          // ── Arabic translation ────────────────────────────────────
          Directionality(
            textDirection: TextDirection.rtl,
            child: Text(
              widget.entry.arabicTranslation,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: isMarked
                    ? purple.withOpacity(0.75)
                    : AppTokens.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 12),

          // ── Brain toggle button ───────────────────────────────────
          GestureDetector(
            onTap: _handleTap,
            child: AnimatedBuilder(
              animation: _scale,
              builder: (_, child) => Transform.scale(
                scale: _scale.value,
                child: child,
              ),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: isMarked
                      ? purple.withOpacity(0.15)
                      : AppTokens.bgCard,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isMarked
                        ? purple.withOpacity(0.5)
                        : AppTokens.border,
                    width: isMarked ? 1.5 : 1,
                  ),
                ),
                child: Center(
                  child: isMarked
                      ? const Text('🧠',
                          style: TextStyle(fontSize: 18))
                      : Icon(
                          Icons.add_rounded,
                          size: 20,
                          color: AppTokens.textMuted,
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// _EmptyBrainState
// Shown inside the sheet when the dictionary is empty.
// ─────────────────────────────────────────────────────────────────────────────

class _EmptyBrainState extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: 32, vertical: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('📖', style: TextStyle(fontSize: 48)),
            const SizedBox(height: 16),
            const Text(
              'No saved words yet',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: AppTokens.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Save words first from the dictionary.\nLong-press any word while studying to add it.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: AppTokens.textSecondary,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// StudyTrackerBanner
// ─────────────────────────────────────────────────────────────────────────────

class StudyTrackerBanner extends StatefulWidget {
  const StudyTrackerBanner({super.key});

  @override
  State<StudyTrackerBanner> createState() =>
      _StudyTrackerBannerState();
}

class _StudyTrackerBannerState
    extends State<StudyTrackerBanner> {
  int _minutesToday = 0;
  int _streak = 0;
  int _goalMinutes = 60;

  @override
  void initState() {
    super.initState();
    _load();
    StudyLog.onChange.addListener(_load);
  }

  @override
  void dispose() {
    StudyLog.onChange.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final results = await Future.wait([
      StudyLog.loadToday(),
      StudyLog.loadStreak(),
      StudyLog.loadGoal(),
    ]);
    if (!mounted) return;
    final sessions = results[0] as List<StudySession>;
    setState(() {
      _minutesToday =
          sessions.fold(0, (s, e) => s + e.durationMinutes);
      _streak = results[1] as int;
      _goalMinutes = results[2] as int;
    });
  }

  @override
  Widget build(BuildContext context) {
    final progress =
        (_minutesToday / _goalMinutes).clamp(0.0, 1.0);
    final done = progress >= 1.0;

    return GestureDetector(
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => const StudyTrackerScreen()),
        );
        _load();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: AppTokens.bgCard,
          borderRadius:
              BorderRadius.circular(AppTokens.radiusLg),
          border: Border.all(color: AppTokens.border),
        ),
        child: Row(
          children: [
            const Text('🔥', style: TextStyle(fontSize: 20)),
            const SizedBox(width: 6),
            Text(
              '$_streak',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppTokens.gold,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment:
                        MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          done
                              ? 'Goal reached! 🎉'
                              : '$_minutesToday / $_goalMinutes min today',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: done
                                ? AppTokens.teal
                                : AppTokens.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${(progress * 100).round()}%',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTokens.textMuted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 4,
                      backgroundColor: AppTokens.bgElevated,
                      valueColor: AlwaysStoppedAnimation(
                        done
                            ? AppTokens.teal
                            : AppTokens.accent,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            const Icon(Icons.chevron_right_rounded,
                color: AppTokens.textMuted, size: 18),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// _StreakBanner
// ─────────────────────────────────────────────────────────────────────────────

class _StreakBanner extends StatelessWidget {
  const _StreakBanner(
      {required this.streak, required this.daysThisWeek});

  final int streak;
  final int daysThisWeek;

  @override
  Widget build(BuildContext context) {
    return _AppCard(
      child: Row(
        children: [
          const Text('🔥', style: TextStyle(fontSize: 28)),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$streak',
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  color: AppTokens.gold,
                ),
              ),
              const Text(
                'day streak',
                style: TextStyle(
                    fontSize: 12,
                    color: AppTokens.textSecondary),
              ),
            ],
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment:
                      MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Weekly goal',
                      style: TextStyle(
                          fontSize: 11,
                          color: AppTokens.textMuted),
                    ),
                    Text(
                      '$daysThisWeek / 7 days',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppTokens.gold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: daysThisWeek / 7,
                    minHeight: 5,
                    backgroundColor: AppTokens.bgElevated,
                    valueColor: const AlwaysStoppedAnimation(
                        AppTokens.gold),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// _StatGrid
// ─────────────────────────────────────────────────────────────────────────────

class _StatGrid extends StatelessWidget {
  const _StatGrid({
    required this.minutes,
    required this.words,
    required this.shadowingRounds,
    required this.listeningMinutes,
  });

  final int minutes, words, shadowingRounds, listeningMinutes;

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisSpacing: 10,
      mainAxisSpacing: 10,
      childAspectRatio: 1.6,
      children: [
        _StatCard(
          value: _minStr(minutes),
          label: 'studied today',
          color: AppTokens.teal,
        ),
        _StatCard(
          value: '$words',
          label: 'words practiced',
          color: AppTokens.accent,
        ),
        _StatCard(
          value: '$shadowingRounds',
          label: 'shadowing rounds',
          color: AppTokens.gold,
        ),
        _StatCard(
          value: _minStr(listeningMinutes),
          label: 'video listening',
          color: AppTokens.blue,
        ),
      ],
    );
  }

  String _minStr(int m) =>
      m >= 60 ? '${m ~/ 60}h ${m % 60}m' : '${m}m';
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.value,
    required this.label,
    required this.color,
  });

  final String value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return _AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(
                fontSize: 12,
                color: AppTokens.textSecondary),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// _SessionRow
// ─────────────────────────────────────────────────────────────────────────────

class _SessionRow extends StatelessWidget {
  const _SessionRow({required this.session});

  final StudySession session;

  @override
  Widget build(BuildContext context) {
    final color = session.type.color;
    final timeStr =
        '${session.startedAt.hour.toString().padLeft(2, '0')}:${session.startedAt.minute.toString().padLeft(2, '0')}';

    return _AppCard(
      padding: const EdgeInsets.symmetric(
          horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: color.withOpacity(0.15),
              borderRadius:
                  BorderRadius.circular(AppTokens.radiusSm),
            ),
            child:
                Icon(session.type.icon, color: color, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  session.type.label,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppTokens.textPrimary,
                  ),
                ),
                if (session.subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    session.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTokens.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                session.durationMinutes > 0
                    ? '${session.durationMinutes} min'
                    : '${session.wordsCount} word${session.wordsCount == 1 ? '' : 's'}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
              Text(
                timeStr,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTokens.textMuted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// _EmptySessionsCard
// ─────────────────────────────────────────────────────────────────────────────

class _EmptySessionsCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return _AppCard(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: Column(
            children: [
              Icon(Icons.wb_sunny_outlined,
                  color: AppTokens.textMuted, size: 32),
              const SizedBox(height: 10),
              const Text(
                'No sessions yet today',
                style: TextStyle(
                    fontSize: 14,
                    color: AppTokens.textSecondary),
              ),
              const SizedBox(height: 4),
              const Text(
                'Start studying and your progress will appear here',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 12, color: AppTokens.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// _WeekChart
// ─────────────────────────────────────────────────────────────────────────────

class _WeekChart extends StatelessWidget {
  const _WeekChart({required this.minutesPerDay});

  final List<int> minutesPerDay;

  @override
  Widget build(BuildContext context) {
    const days = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
    final maxVal =
        minutesPerDay.fold(0, math.max).clamp(1, double.infinity);

    return _AppCard(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: List.generate(7, (i) {
              final mins = minutesPerDay[i];
              final frac = mins / maxVal;
              final isToday = i == 6;
              final color =
                  isToday ? AppTokens.teal : AppTokens.accent;
              return Expanded(
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 3),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (mins > 0)
                        Padding(
                          padding:
                              const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '${mins}m',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: color,
                            ),
                          ),
                        ),
                      AnimatedContainer(
                        duration:
                            const Duration(milliseconds: 600),
                        curve: Curves.easeOutCubic,
                        height: math.max(
                            frac * 60, mins > 0 ? 4.0 : 0.0),
                        decoration: BoxDecoration(
                          color: mins > 0
                              ? color
                              : AppTokens.bgElevated,
                          borderRadius:
                              const BorderRadius.vertical(
                            top: Radius.circular(4),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 8),
          Row(
            children: List.generate(7, (i) {
              final isToday = i == 6;
              return Expanded(
                child: Text(
                  days[i],
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    color: isToday
                        ? AppTokens.teal
                        : AppTokens.textMuted,
                    fontWeight: isToday
                        ? FontWeight.w600
                        : FontWeight.normal,
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// _GoalCard
// ─────────────────────────────────────────────────────────────────────────────

class _GoalCard extends StatelessWidget {
  const _GoalCard({
    required this.minutesToday,
    required this.goal,
    required this.onEdit,
  });

  final int minutesToday, goal;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final progress =
        (minutesToday / goal).clamp(0.0, 1.0);
    final remaining = math.max(0, goal - minutesToday);
    final done = progress >= 1.0;
    final pct = (progress * 100).round();

    return GestureDetector(
      onTap: onEdit,
      child: _AppCard(
        child: Row(
          children: [
            SizedBox(
              width: 52,
              height: 52,
              child: CustomPaint(
                painter: _RingPainter(
                  progress: progress,
                  fg: AppTokens.teal,
                  bg: AppTokens.bgElevated,
                ),
                child: Center(
                  child: Text(
                    '$pct%',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTokens.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    done
                        ? 'Daily goal reached!'
                        : 'Daily goal: $goal min',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppTokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    done
                        ? '$minutesToday min studied today'
                        : '$minutesToday min done · $remaining min left',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppTokens.textMuted,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.fg,
    required this.bg,
  });

  final double progress;
  final Color fg, bg;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r = (size.shortestSide / 2) - 4;

    final bgPaint = Paint()
      ..color = bg
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4;

    final fgPaint = Paint()
      ..color = fg
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(Offset(cx, cy), r, bgPaint);

    final sweepAngle = 2 * math.pi * progress;
    canvas.drawArc(
      Rect.fromCircle(center: Offset(cx, cy), radius: r),
      -math.pi / 2,
      sweepAngle,
      false,
      fgPaint,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress ||
      old.fg != fg ||
      old.bg != bg;
}

// ─────────────────────────────────────────────────────────────────────────────
// _AppCard
// ─────────────────────────────────────────────────────────────────────────────

class _AppCard extends StatelessWidget {
  const _AppCard({
    required this.child,
    this.padding = const EdgeInsets.all(14),
  });

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius:
            BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: AppTokens.border),
      ),
      child: child,
    );
  }
}