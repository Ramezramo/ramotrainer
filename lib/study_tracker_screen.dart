// ─────────────────────────────────────────────────────────────────────────────
// study_tracker_screen.dart
//
// Drop this file into lib/ and add a nav route to it from HomeScreen.
//
// Tracks:
//  • Total minutes studied today (per session type)
//  • Words practiced (Word Coach)
//  • Shadowing rounds completed
//  • Daily-lesson opens
//  • 7-day bar chart
//  • Streak counter
//  • Configurable daily goal (minutes)
//
// Each screen in the app calls StudyLog.record(...) once when a session ends.
// This file handles all persistence via SharedPreferences.
// ─────────────────────────────────────────────────────────────────────────────

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'consts.dart'; // AppTokens

// ─────────────────────────────────────────────────────────────────────────────
// Data model
// ─────────────────────────────────────────────────────────────────────────────

enum SessionType { shadowing, dailyLesson, wordCoach, phraseTrainer, listening, other }

extension SessionTypeX on SessionType {
  String get label {
    switch (this) {
      case SessionType.shadowing:      return 'Shadowing';
      case SessionType.dailyLesson:    return 'Daily lesson';
      case SessionType.wordCoach:      return 'Word coach';
      case SessionType.phraseTrainer:  return 'Phrase trainer';
      case SessionType.listening:      return 'Video listening';
      case SessionType.other:          return 'Study';
    }
  }

  Color get color {
    switch (this) {
      case SessionType.shadowing:      return AppTokens.accent;
      case SessionType.dailyLesson:    return AppTokens.teal;
      case SessionType.wordCoach:      return AppTokens.gold;
      case SessionType.phraseTrainer:  return AppTokens.orange;
      case SessionType.listening:      return AppTokens.blue;
      case SessionType.other:          return AppTokens.blue;
    }
  }

  IconData get icon {
    switch (this) {
      case SessionType.shadowing:      return Icons.mic_rounded;
      case SessionType.dailyLesson:    return Icons.calendar_today_rounded;
      case SessionType.wordCoach:      return Icons.bar_chart_rounded;
      case SessionType.phraseTrainer:  return Icons.edit_note_rounded;
      case SessionType.listening:      return Icons.headphones_rounded;
      case SessionType.other:          return Icons.school_rounded;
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
// StudyLog — simple start / end API
//
// Every screen needs exactly 2 lines:
//
//   initState  →  StudyLog.start(type: SessionType.shadowing, subtitle: '…');
//   dispose    →  unawaited(StudyLog.end());
//
// Optional mid-session counters:
//   StudyLog.addRound();      // shadowing: call after each completed round
//   StudyLog.addWords(n);     // word coach: call with number of words answered
//
// YouTube is the one exception — it uses manual tracking because it needs
// actual watch-time, not screen-open time.
// ─────────────────────────────────────────────────────────────────────────────

class StudyLog {
  StudyLog._();

  static const _kSessions = 'study_sessions_v1';
  static const _kGoal     = 'study_goal_minutes';
  static const _kStreak   = 'study_streak';
  static const _kLastDate = 'study_streak_date';

  // ── Simple start / end helpers ───────────────────────────────────────────
    static final ValueNotifier<int> onChange = ValueNotifier(0);
  static DateTime?    _activeStart;
  static SessionType? _activeType;
  static int          _activeRounds   = 0;
  static int          _activeWords    = 0;
  static String       _activeSubtitle = '';

  /// Call once in initState.
  static void start({
    required SessionType type,
    String subtitle = '',
  }) {
    _activeStart    = DateTime.now();
    _activeType     = type;
    _activeSubtitle = subtitle;
    _activeRounds   = 0;
    _activeWords    = 0;
  }

  /// Increment shadowing round counter — call after each completed round.
  static void addRound() => _activeRounds++;

  /// Increment word counter — call with how many words were answered.
  static void addWords(int n) => _activeWords += n;

  /// Call at the top of dispose() via unawaited(StudyLog.end()).
  static Future<void> end() async {
    final start = _activeStart;
    final type  = _activeType;
    if (start == null || type == null) return;

    final mins = DateTime.now().difference(start).inMinutes;
    if (mins > 0) {
      await record(StudySession(
        type:            type,
        startedAt:       start,
        durationMinutes: mins,
        shadowingRounds: _activeRounds,
        wordsCount:      _activeWords,
        subtitle:        _activeSubtitle,
      ));
    }

    _activeStart    = null;
    _activeType     = null;
    _activeRounds   = 0;
    _activeWords    = 0;
    _activeSubtitle = '';
  }

  // ── Record a completed session ───────────────────────────────────────────
  static Future<void> record(StudySession session) async {
    final prefs = await SharedPreferences.getInstance();

    // Persist session
    final raw = prefs.getString(_kSessions) ?? '[]';
    final list = (jsonDecode(raw) as List)
        .map((e) => StudySession.fromJson(e as Map<String, dynamic>))
        .toList();
    list.insert(0, session);

    // Keep only last 90 days to avoid bloat
    final cutoff = DateTime.now().subtract(const Duration(days: 90));
    final trimmed = list.where((s) => s.startedAt.isAfter(cutoff)).toList();
    await prefs.setString(
      _kSessions,
      jsonEncode(trimmed.map((s) => s.toJson()).toList()),
    );

    // Update streak
      await _updateStreak(prefs);
    onChange.value++;          // ← notify all listeners
  }

  // ── Load today's sessions ────────────────────────────────────────────────
  static Future<List<StudySession>> loadToday() async {
    final all = await _loadAll();
    final today = _dateOnly(DateTime.now());
    return all.where((s) => _dateOnly(s.startedAt) == today).toList();
  }

  // ── Load last 7 days (minutes per day) ──────────────────────────────────
  static Future<List<int>> loadWeekMinutes() async {
    final all = await _loadAll();
    final result = List<int>.filled(7, 0);
    final now = DateTime.now();
    for (final s in all) {
      final diff = _dateOnly(now).difference(_dateOnly(s.startedAt)).inDays;
      if (diff >= 0 && diff < 7) {
        result[6 - diff] += s.durationMinutes;
      }
    }
    return result;
  }

  // ── Load / save goal ────────────────────────────────────────────────────
  static Future<int> loadGoal() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_kGoal) ?? 60;
  }

  static Future<void> saveGoal(int minutes) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kGoal, minutes);
  }

  // ── Load streak ─────────────────────────────────────────────────────────
  static Future<int> loadStreak() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_kStreak) ?? 0;
  }

  // ── Internals ────────────────────────────────────────────────────────────
  static Future<List<StudySession>> _loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kSessions) ?? '[]';
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => StudySession.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _updateStreak(SharedPreferences prefs) async {
    final today = _dateOnly(DateTime.now());
    final lastStr = prefs.getString(_kLastDate);
    final last = lastStr != null ? DateTime.parse(lastStr) : null;

    if (last == null) {
      await prefs.setInt(_kStreak, 1);
      await prefs.setString(_kLastDate, today.toIso8601String());
      return;
    }

    final diff = today.difference(last).inDays;
    if (diff == 0) return; // already recorded today
    if (diff == 1) {
      final cur = prefs.getInt(_kStreak) ?? 0;
      await prefs.setInt(_kStreak, cur + 1);
    } else {
      await prefs.setInt(_kStreak, 1); // streak broken
    }
    await prefs.setString(_kLastDate, today.toIso8601String());
  }

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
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

  // ── Derived today totals ────────────────────────────────────────────────
  int get _todayMinutes =>
      _todaySessions.fold(0, (s, e) => s + e.durationMinutes);
  int get _todayWords =>
      _todaySessions.fold(0, (s, e) => s + e.wordsCount);
  int get _shadowingRounds =>
      _todaySessions.fold(0, (s, e) => s + e.shadowingRounds);
  int get _listeningMinutes =>
      _todaySessions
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
    ]);
    if (!mounted) return;
    setState(() {
      _todaySessions  = results[0] as List<StudySession>;
      _weekMinutes    = results[1] as List<int>;
      _streak         = results[2] as int;
      _goalMinutes    = results[3] as int;
      _loading        = false;
    });
  }

  // ── Goal editor ──────────────────────────────────────────────────────────
  Future<void> _editGoal() async {
    int temp = _goalMinutes;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTokens.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppTokens.radiusLg)),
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
                  width: 40, height: 4,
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
                  fontSize: 18, fontWeight: FontWeight.w600,
                  color: AppTokens.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'How many minutes do you want to study each day?',
                style: TextStyle(fontSize: 14, color: AppTokens.textSecondary),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Text(
                    '$temp min',
                    style: const TextStyle(
                      fontSize: 28, fontWeight: FontWeight.w600,
                      color: AppTokens.teal,
                    ),
                  ),
                  const Spacer(),
                ],
              ),
              Slider(
                value: temp.toDouble(),
                min: 10, max: 180, divisions: 17,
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
                      borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: () async {
                    await StudyLog.saveGoal(temp);
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) setState(() => _goalMinutes = temp);
                  },
                  child: const Text('Save goal', style: TextStyle(fontSize: 16)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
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
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          color: AppTokens.textSecondary,
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Study tracker',
              style: TextStyle(
                fontSize: 17, fontWeight: FontWeight.w600,
                color: AppTokens.textPrimary,
              ),
            ),
            Text(
              _todayDateLabel(),
              style: const TextStyle(fontSize: 12, color: AppTokens.textSecondary),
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
          child: Container(height: 0.5, color: AppTokens.border),
        ),
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(
                color: AppTokens.accent, strokeWidth: 2,
              ),
            )
          : RefreshIndicator(
              color: AppTokens.teal,
              backgroundColor: AppTokens.bgCard,
              onRefresh: _load,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _StreakBanner(
                      streak: _streak,
                      daysThisWeek: _weekMinutes.where((m) => m > 0).length,
                    ),
                    const SizedBox(height: 14),
                    _StatGrid(
                      minutes: _todayMinutes,
                      words: _todayWords,
                      shadowingRounds: _shadowingRounds,
                      listeningMinutes: _listeningMinutes,
                    ),
                    const SizedBox(height: 20),
                    _sectionLabel("Today's sessions"),
                    const SizedBox(height: 10),
                    _todaySessions.isEmpty
                        ? _EmptySessionsCard()
                        : Column(
                            children: _todaySessions
                                .map((s) => Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: _SessionRow(session: s),
                                    ))
                                .toList(),
                          ),
                    const SizedBox(height: 20),
                    _sectionLabel('This week'),
                    const SizedBox(height: 10),
                    _WeekChart(minutesPerDay: _weekMinutes),
                    const SizedBox(height: 20),
                    _GoalCard(
                      minutesToday: _todayMinutes,
                      goal: _goalMinutes,
                      onEdit: _editGoal,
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
          fontSize: 11, fontWeight: FontWeight.w600,
          color: AppTokens.textMuted, letterSpacing: 0.8,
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
// StudyTrackerBanner — drop into any page, taps open StudyTrackerScreen
// ─────────────────────────────────────────────────────────────────────────────

class StudyTrackerBanner extends StatefulWidget {
  const StudyTrackerBanner({super.key});

  @override
  State<StudyTrackerBanner> createState() => _StudyTrackerBannerState();
}

class _StudyTrackerBannerState extends State<StudyTrackerBanner> {
  int _minutesToday = 0;
  int _streak       = 0;
  int _goalMinutes  = 60;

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
      _minutesToday = sessions.fold(0, (s, e) => s + e.durationMinutes);
      _streak       = results[1] as int;
      _goalMinutes  = results[2] as int;
    });
  }

  @override
  Widget build(BuildContext context) {
    final progress = (_minutesToday / _goalMinutes).clamp(0.0, 1.0);
    final done     = progress >= 1.0;

    return GestureDetector(
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const StudyTrackerScreen()),
        );
        _load(); // refresh when returning
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: AppTokens.bgCard,
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
          border: Border.all(color: AppTokens.border),
        ),
        child: Row(
          children: [
            // flame + streak
            Text(
              '🔥',
              style: const TextStyle(fontSize: 20),
            ),
            const SizedBox(width: 6),
            Text(
              '$_streak',
              style: const TextStyle(
                fontSize: 16, fontWeight: FontWeight.w700,
                color: AppTokens.gold,
              ),
            ),
            const SizedBox(width: 14),
            // progress bar + label
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        done ? 'Goal reached! 🎉' : '$_minutesToday / $_goalMinutes min today',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: done ? AppTokens.teal : AppTokens.textSecondary,
                        ),
                      ),
                      Text(
                        '${(progress * 100).round()}%',
                        style: const TextStyle(
                          fontSize: 11, color: AppTokens.textMuted,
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
                        done ? AppTokens.teal : AppTokens.accent,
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
// Streak banner
// ─────────────────────────────────────────────────────────────────────────────

class _StreakBanner extends StatelessWidget {
  const _StreakBanner({required this.streak, required this.daysThisWeek});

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
                  fontSize: 26, fontWeight: FontWeight.w700,
                  color: AppTokens.gold,
                ),
              ),
              const Text(
                'day streak',
                style: TextStyle(fontSize: 12, color: AppTokens.textSecondary),
              ),
            ],
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Weekly goal',
                      style: TextStyle(fontSize: 11, color: AppTokens.textMuted),
                    ),
                    Text(
                      '$daysThisWeek / 7 days',
                      style: const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w600,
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
                    valueColor: const AlwaysStoppedAnimation(AppTokens.gold),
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
// Stat grid — 2×2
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

  String _minStr(int m) => m >= 60
      ? '${m ~/ 60}h ${m % 60}m'
      : '${m}m';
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
              fontSize: 24, fontWeight: FontWeight.w700, color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: AppTokens.textSecondary),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Session row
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
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Container(
            width: 36, height: 36,
            decoration: BoxDecoration(
              color: color.withOpacity(0.15),
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            ),
            child: Icon(session.type.icon, color: color, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  session.type.label,
                  style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w600,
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
                      fontSize: 12, color: AppTokens.textSecondary,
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
                '${session.durationMinutes} min',
                style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w600, color: color,
                ),
              ),
              Text(
                timeStr,
                style: const TextStyle(
                  fontSize: 11, color: AppTokens.textMuted,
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
// Empty state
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
              Icon(Icons.wb_sunny_outlined, color: AppTokens.textMuted, size: 32),
              const SizedBox(height: 10),
              const Text(
                'No sessions yet today',
                style: TextStyle(fontSize: 14, color: AppTokens.textSecondary),
              ),
              const SizedBox(height: 4),
              const Text(
                'Start studying and your progress will appear here',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: AppTokens.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Week bar chart (custom painter)
// ─────────────────────────────────────────────────────────────────────────────

class _WeekChart extends StatelessWidget {
  const _WeekChart({required this.minutesPerDay});

  final List<int> minutesPerDay; // [0]=Mon ... [6]=today (Sun)

  @override
  Widget build(BuildContext context) {
    const days = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
    final maxVal = minutesPerDay.fold(0, math.max).clamp(1, double.infinity);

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
              final color = isToday ? AppTokens.teal : AppTokens.accent;
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (mins > 0)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '${mins}m',
                            style: TextStyle(
                              fontSize: 10, fontWeight: FontWeight.w600,
                              color: color,
                            ),
                          ),
                        ),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 600),
                        curve: Curves.easeOutCubic,
                        height: math.max(frac * 60, mins > 0 ? 4.0 : 0.0),
                        decoration: BoxDecoration(
                          color: mins > 0 ? color : AppTokens.bgElevated,
                          borderRadius: const BorderRadius.vertical(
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
                    color: isToday ? AppTokens.teal : AppTokens.textMuted,
                    fontWeight:
                        isToday ? FontWeight.w600 : FontWeight.normal,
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
// Goal card with circular progress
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
    final progress = (minutesToday / goal).clamp(0.0, 1.0);
    final remaining = math.max(0, goal - minutesToday);
    final done = progress >= 1.0;
    final pct = (progress * 100).round();

    return GestureDetector(
      onTap: onEdit,
      child: _AppCard(
        child: Row(
          children: [
            SizedBox(
              width: 52, height: 52,
              child: CustomPaint(
                painter: _RingPainter(
                  progress: progress,
                  fg: done ? AppTokens.teal : AppTokens.teal,
                  bg: AppTokens.bgElevated,
                ),
                child: Center(
                  child: Text(
                    '$pct%',
                    style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600,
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
                    done ? 'Daily goal reached!' : 'Daily goal: $goal min',
                    style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600,
                      color: AppTokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    done
                        ? '$minutesToday min studied today'
                        : '$minutesToday min done · $remaining min left',
                    style: const TextStyle(
                      fontSize: 12, color: AppTokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppTokens.textMuted, size: 20,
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
      old.progress != progress || old.fg != fg || old.bg != bg;
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared card wrapper — matches AppTokens card pattern from project_reference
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
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: AppTokens.border),
      ),
      child: child,
    );
  }
}