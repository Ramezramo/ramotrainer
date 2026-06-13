import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dictionary_service.dart'; // your existing file
import 'dart:async' show unawaited;
import 'package:ramotrainer/study_tracker_screen.dart';
// ─────────────────────────────────────────────────────────────────────────────
// SPACED REPETITION MODEL  (SM-2 + consecutiveCorrect mastery)
// ─────────────────────────────────────────────────────────────────────────────

class CoachRecord {
  final String word;
  int correctCount;
  int incorrectCount;
  int consecutiveCorrect; // resets to 0 on any wrong answer
  double easeFactor;      // 1.3 – 2.5
  int intervalDays;
  DateTime nextDue;

  CoachRecord({
    required this.word,
    this.correctCount = 0,
    this.incorrectCount = 0,
    this.consecutiveCorrect = 0,
    this.easeFactor = 2.5,
    this.intervalDays = 1,
    DateTime? nextDue,
  }) : nextDue = nextDue ?? DateTime.now();

  static const int masteryThreshold = 3;

  bool get isMastered => consecutiveCorrect >= masteryThreshold;

  /// quality: 0 = wrong, 1 = hard, 2 = easy
  void update(int quality) {
    if (quality == 0) {
      incorrectCount++;
      consecutiveCorrect = 0;
      intervalDays = 1;
      easeFactor = max(1.3, easeFactor - 0.2);
    } else {
      correctCount++;
      consecutiveCorrect++;
      if (quality == 2) {
        easeFactor = min(2.5, easeFactor + 0.1);
      }
      intervalDays = max(1, (intervalDays * easeFactor).round());
    }
    nextDue = DateTime.now().add(Duration(days: intervalDays));
  }

  bool get isDue => DateTime.now().isAfter(nextDue);

  Map<String, dynamic> toJson() => {
        'word': word,
        'correctCount': correctCount,
        'incorrectCount': incorrectCount,
        'consecutiveCorrect': consecutiveCorrect,
        'easeFactor': easeFactor,
        'intervalDays': intervalDays,
        'nextDue': nextDue.toIso8601String(),
      };

  factory CoachRecord.fromJson(Map<String, dynamic> j) => CoachRecord(
        word: j['word'] as String,
        correctCount: j['correctCount'] as int? ?? 0,
        incorrectCount: j['incorrectCount'] as int? ?? 0,
        consecutiveCorrect: j['consecutiveCorrect'] as int? ?? 0,
        easeFactor: (j['easeFactor'] as num?)?.toDouble() ?? 2.5,
        intervalDays: j['intervalDays'] as int? ?? 1,
        nextDue: j['nextDue'] != null
            ? DateTime.parse(j['nextDue'] as String)
            : DateTime.now(),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// COACH SERVICE
// ─────────────────────────────────────────────────────────────────────────────

class CoachService {
  static const _recordsKey = 'coach_records_v1';
  static const _streakKey = 'coach_streak_v1';
  static const _lastSessionKey = 'coach_last_session_v1';

  static Future<Map<String, CoachRecord>> loadRecords() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_recordsKey);
      if (raw == null) return {};
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return map.map((k, v) =>
          MapEntry(k, CoachRecord.fromJson(v as Map<String, dynamic>)));
    } catch (_) {
      return {};
    }
  }

  static Future<void> saveRecords(Map<String, CoachRecord> records) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _recordsKey,
        jsonEncode(records.map((k, v) => MapEntry(k, v.toJson()))));
  }

  static Future<int> loadStreak() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_streakKey) ?? 0;
  }

  static Future<void> recordSession() async {
    final prefs = await SharedPreferences.getInstance();
    final lastRaw = prefs.getString(_lastSessionKey);
    final today = DateTime.now();
    int streak = prefs.getInt(_streakKey) ?? 0;

    if (lastRaw != null) {
      final last = DateTime.parse(lastRaw);
      final diff = today.difference(last).inDays;
      if (diff == 0) {
        // same day — no change
      } else if (diff == 1) {
        streak++;
      } else {
        streak = 1;
      }
    } else {
      streak = 1;
    }

    await prefs.setInt(_streakKey, streak);
    await prefs.setString(_lastSessionKey, today.toIso8601String());
  }

  /// Returns up to [count] words.
  /// [endless] = true  → pick from ALL entries regardless of due date,
  ///                      sorted by most overdue / least recently seen first.
  /// [endless] = false → only due words (original behaviour).
  static List<DictionaryEntry> pickSession(
    List<DictionaryEntry> allEntries,
    Map<String, CoachRecord> records, {
    int count = 10,
    bool endless = false,
  }) {
    final candidates = endless
        ? List<DictionaryEntry>.from(allEntries)
        : allEntries.where((e) {
            final r = records[e.word];
            return r == null || r.isDue;
          }).toList();

    candidates.sort((a, b) {
      final ra = records[a.word];
      final rb = records[b.word];
      final da = ra?.nextDue ?? DateTime.fromMillisecondsSinceEpoch(0);
      final db = rb?.nextDue ?? DateTime.fromMillisecondsSinceEpoch(0);
      return da.compareTo(db);
    });

    return candidates.take(count).toList();
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// QUIZ QUESTION MODEL
// ─────────────────────────────────────────────────────────────────────────────

enum QuizType { multipleChoice, fillBlank, arabicToGerman }

class QuizQuestion {
  final DictionaryEntry entry;
  final QuizType type;
  final List<String> choices;
  final String correctAnswer;
  final String? blankSentence;
  int attempts;

  QuizQuestion({
    required this.entry,
    required this.type,
    required this.choices,
    required this.correctAnswer,
    this.blankSentence,
    this.attempts = 0,
  });
}

QuizQuestion buildQuestion(
    DictionaryEntry entry, List<DictionaryEntry> pool, Random rng) {
  final types = [
    QuizType.multipleChoice,
    QuizType.fillBlank,
    QuizType.arabicToGerman,
  ];
  final type = types[rng.nextInt(types.length)];

  switch (type) {
    case QuizType.multipleChoice:
      final wrong = pool.where((e) => e.word != entry.word).toList()
        ..shuffle(rng);
      final distractors =
          wrong.take(3).map((e) => e.arabicTranslation).toList();
      final choices = [...distractors, entry.arabicTranslation]..shuffle(rng);
      return QuizQuestion(
        entry: entry,
        type: type,
        choices: choices,
        correctAnswer: entry.arabicTranslation,
      );

    case QuizType.fillBlank:
      final blank = entry.exampleSentence.replaceAll(
        RegExp(RegExp.escape(entry.word), caseSensitive: false),
        '___',
      );
      return QuizQuestion(
        entry: entry,
        type: type,
        choices: [],
        correctAnswer: entry.word,
        blankSentence: blank,
      );

    case QuizType.arabicToGerman:
      final wrong = pool.where((e) => e.word != entry.word).toList()
        ..shuffle(rng);
      final distractors = wrong.take(3).map((e) => e.word).toList();
      final choices = [...distractors, entry.word]..shuffle(rng);
      return QuizQuestion(
        entry: entry,
        type: type,
        choices: choices,
        correctAnswer: entry.word,
      );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// WORD COACH SCREEN
// ─────────────────────────────────────────────────────────────────────────────

class WordCoachScreen extends StatefulWidget {
  const WordCoachScreen({super.key});

  @override
  State<WordCoachScreen> createState() => _WordCoachScreenState();
}

class _WordCoachScreenState extends State<WordCoachScreen>
    with TickerProviderStateMixin {
  List<DictionaryEntry> _allEntries = [];
  Map<String, CoachRecord> _records = {};
  List<QuizQuestion> _queue = [];
  final Set<String> _uniqueWords = {};
  final Set<String> _clearedWords = {};
  int _streak = 0;

  int _currentIndex = 0;
  int _sessionCorrect = 0;
  int _sessionWrong = 0;
  bool _answered = false;
  String? _selectedAnswer;

  bool _loading = true;
  bool _sessionDone = false;

  /// Whether the current (or about-to-start) session is endless mode.
  bool _endlessMode = false;

  late AnimationController _shakeCtrl;
  late AnimationController _popCtrl;
  late Animation<double> _shakeAnim;
  late Animation<double> _popAnim;

  final _fillController = TextEditingController();
  final _rng = Random();

  @override
  void initState() {
    super.initState();
    _shakeCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 400));
    _popCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 300));
    _shakeAnim = Tween(begin: 0.0, end: 1.0).animate(_shakeCtrl);
    _popAnim = CurvedAnimation(parent: _popCtrl, curve: Curves.elasticOut);
    _init();
    StudyLog.start(type: SessionType.wordCoach);
  }

  @override
  void dispose() {
    unawaited(StudyLog.end());
    _shakeCtrl.dispose();
    _popCtrl.dispose();
    _fillController.dispose();
    super.dispose();
  }

  Future<void> _init({bool endless = false}) async {
    setState(() => _loading = true);
    _allEntries = await DictionaryService.loadDictionary();
    _records = await CoachService.loadRecords();
    _streak = await CoachService.loadStreak();

    if (_allEntries.length < 2) {
      setState(() => _loading = false);
      return;
    }

    final sessionEntries = CoachService.pickSession(
      _allEntries,
      _records,
      count: 10,
      endless: endless,
    );

    _queue = sessionEntries
        .map((e) => buildQuestion(e, _allEntries, _rng))
        .toList();

    _uniqueWords
      ..clear()
      ..addAll(sessionEntries.map((e) => e.word));
    _clearedWords.clear();

    setState(() {
      _loading = false;
      _endlessMode = endless;
      _currentIndex = 0;
      _sessionCorrect = 0;
      _sessionWrong = 0;
      _answered = false;
      _selectedAnswer = null;
      _sessionDone = false;
    });
  }

  QuizQuestion get _current => _queue[_currentIndex];

  void _answer(String answer) {
    if (_answered) return;
    final correct = answer.toLowerCase().trim() ==
        _current.correctAnswer.toLowerCase().trim();

    setState(() {
      _answered = true;
      _selectedAnswer = answer;
    });

    final record =
        _records[_current.entry.word] ?? CoachRecord(word: _current.entry.word);
    record.update(correct ? 2 : 0);
    _records[_current.entry.word] = record;
    CoachService.saveRecords(_records);

   if (correct) {
      _sessionCorrect++;
      _clearedWords.add(_current.entry.word);
      _popCtrl.forward(from: 0);
      StudyLog.addWords(1);
    } else {
      _sessionWrong++;
      _clearedWords.remove(_current.entry.word);
      _shakeCtrl.forward(from: 0);

     final requeue = buildQuestion(_current.entry, _allEntries, _rng);
requeue.attempts = _current.attempts + 1;
_queue.add(requeue);
      _uniqueWords.add(_current.entry.word);
    }
  }

  void _next() {
    if (_currentIndex + 1 >= _queue.length) {
      CoachService.recordSession();
      setState(() => _sessionDone = true);
    } else {
      setState(() {
        _currentIndex++;
        _answered = false;
        _selectedAnswer = null;
        _fillController.clear();
      });
    }
  }

  double get _progressValue {
    if (_uniqueWords.isEmpty) return 0;
    return _clearedWords.length / _uniqueWords.length;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (_allEntries.length < 2) {
      return Scaffold(
        appBar: AppBar(title: const Text('Word Coach')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.school_outlined,
                    size: 72, color: cs.onSurfaceVariant.withOpacity(0.4)),
                const SizedBox(height: 16),
                Text(
                  'Save at least 2 words to your Dictionary\nto start coaching!',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: cs.onSurfaceVariant, fontSize: 15, height: 1.6),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // ── All caught up screen ──────────────────────────────────────────────────
    if (_queue.isEmpty && !_endlessMode) {
      return _AllCaughtUpScreen(
        cs: cs,
        onStartEndless: () => _init(endless: true),
      );
    }

    // ── Session done ──────────────────────────────────────────────────────────
    if (_sessionDone) {
      return _SessionResultScreen(
        correct: _sessionCorrect,
        wrong: _sessionWrong,
        streak: _streak,
        endlessMode: _endlessMode,
        masteredWords: _records.values
            .where((r) => r.isMastered)
            .map((r) => r.word)
            .toList(),
        onRestart: () => _init(),
        onKeepGoing: () => _init(endless: true),
      );
    }

    final attempts = _current.attempts;

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Row(children: [
          Icon(Icons.school_rounded, color: cs.primary, size: 22),
          const SizedBox(width: 8),
          const Text('Word Coach',
              style: TextStyle(fontWeight: FontWeight.bold)),
          if (_endlessMode) ...[
            const SizedBox(width: 8),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: cs.tertiaryContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                '∞ Endless',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: cs.onTertiaryContainer),
              ),
            ),
          ],
        ]),
        actions: [
          Container(
            margin: const EdgeInsets.only(right: 8),
            padding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.orange.withOpacity(0.15),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(children: [
              const Text('🔥', style: TextStyle(fontSize: 14)),
              const SizedBox(width: 4),
              Text('$_streak',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, color: Colors.orange)),
            ]),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${_clearedWords.length} / ${_uniqueWords.length} words',
                      style: TextStyle(
                          fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                    Row(children: [
                      const Icon(Icons.check_circle_rounded,
                          size: 13, color: Colors.green),
                      const SizedBox(width: 3),
                      Text('$_sessionCorrect',
                          style: const TextStyle(
                              fontSize: 12,
                              color: Colors.green,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(width: 10),
                      Icon(Icons.cancel_rounded,
                          size: 13, color: Colors.red.shade300),
                      const SizedBox(width: 3),
                      Text('$_sessionWrong',
                          style: TextStyle(
                              fontSize: 12,
                              color: Colors.red.shade300,
                              fontWeight: FontWeight.w600)),
                    ]),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: _progressValue,
                    minHeight: 6,
                    backgroundColor: cs.surfaceContainerHighest,
                    valueColor: AlwaysStoppedAnimation(cs.primary),
                  ),
                ),
              ],
            ),
          ),

          if (attempts > 0)
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.orange.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.replay_rounded,
                        size: 14, color: Colors.orange),
                    const SizedBox(width: 6),
                    Text(
                      attempts == 1
                          ? 'You got this wrong once — try again!'
                          : 'Keep going — attempt ${attempts + 1}!',
                      style: const TextStyle(
                          fontSize: 12,
                          color: Colors.orange,
                          fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ),

          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: _buildQuestionCard(cs),
            ),
          ),

          AnimatedOpacity(
            opacity: _answered ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _answered ? _next : null,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  child: Text(
                    _currentIndex + 1 >= _queue.length
                        ? 'Finish Session'
                        : 'Next →',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuestionCard(ColorScheme cs) {
    switch (_current.type) {
      case QuizType.multipleChoice:
        return _MultipleChoiceCard(
          question: _current,
          answered: _answered,
          selectedAnswer: _selectedAnswer,
          shakeAnim: _shakeAnim,
          popAnim: _popAnim,
          onAnswer: _answer,
          cs: cs,
        );
      case QuizType.fillBlank:
       return _MultipleChoiceCard(
          question: _current,
          answered: _answered,
          selectedAnswer: _selectedAnswer,
          shakeAnim: _shakeAnim,
          popAnim: _popAnim,
          onAnswer: _answer,
          cs: cs,
        );
      case QuizType.arabicToGerman:
        return _ArabicToGermanCard(
          question: _current,
          answered: _answered,
          selectedAnswer: _selectedAnswer,
          shakeAnim: _shakeAnim,
          popAnim: _popAnim,
          onAnswer: _answer,
          cs: cs,
        );
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ALL CAUGHT UP SCREEN  (with endless mode entry point)
// ─────────────────────────────────────────────────────────────────────────────

class _AllCaughtUpScreen extends StatelessWidget {
  final ColorScheme cs;
  final VoidCallback onStartEndless;

  const _AllCaughtUpScreen({
    required this.cs,
    required this.onStartEndless,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Word Coach')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.celebration_outlined,
                  size: 72, color: cs.primary.withOpacity(0.7)),
              const SizedBox(height: 16),
              Text('All caught up!',
                  style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface)),
              const SizedBox(height: 8),
              Text(
                'No words are due for review right now.\nCheck back later — or keep practising!',
                textAlign: TextAlign.center,
                style:
                    TextStyle(color: cs.onSurfaceVariant, height: 1.6),
              ),
              const SizedBox(height: 32),

              // ── Endless mode card ────────────────────────────────────────
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: cs.tertiaryContainer.withOpacity(0.35),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                      color: cs.tertiary.withOpacity(0.4), width: 1.5),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.all_inclusive_rounded,
                            color: cs.tertiary, size: 22),
                        const SizedBox(width: 8),
                        Text(
                          'Endless Mode',
                          style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                              color: cs.onSurface),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Practice all your saved words — not just the ones that are due. '
                      'Great for extra drilling before a test.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                          height: 1.5),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonal(
                        onPressed: onStartEndless,
                        style: FilledButton.styleFrom(
                          backgroundColor: cs.tertiaryContainer,
                          foregroundColor: cs.onTertiaryContainer,
                          padding:
                              const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        child: const Text(
                          'Start Endless Session  ∞',
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// MULTIPLE CHOICE CARD
// ─────────────────────────────────────────────────────────────────────────────

class _MultipleChoiceCard extends StatelessWidget {
  final QuizQuestion question;
  final bool answered;
  final String? selectedAnswer;
  final Animation<double> shakeAnim;
  final Animation<double> popAnim;
  final void Function(String) onAnswer;
  final ColorScheme cs;

  const _MultipleChoiceCard({
    required this.question,
    required this.answered,
    required this.selectedAnswer,
    required this.shakeAnim,
    required this.popAnim,
    required this.onAnswer,
    required this.cs,
  });

  @override
  Widget build(BuildContext context) {
    final e = question.entry;
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: cs.primaryContainer.withOpacity(0.3),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            children: [
              Text('What does this word mean?',
                  style: TextStyle(
                      fontSize: 13,
                      color: cs.onSurfaceVariant,
                      letterSpacing: 0.5)),
              const SizedBox(height: 12),
              if (e.article != null)
                Text(e.article!,
                    style: TextStyle(
                        fontSize: 14,
                        color: _articleColor(e.article!),
                        fontWeight: FontWeight.w600)),
              Text(e.word,
                  style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface)),
              const SizedBox(height: 8),
              Text(e.exampleSentence,
                  style: TextStyle(
                      fontSize: 13,
                      color: cs.onSurfaceVariant,
                      fontStyle: FontStyle.italic)),
            ],
          ),
        ),
        const SizedBox(height: 24),
        ...question.choices.map((choice) {
          final isCorrect = choice == question.correctAnswer;
          final isSelected = choice == selectedAnswer;
          Color bgColor = cs.surfaceContainerHighest;
          Color borderColor = Colors.transparent;
          Color textColor = cs.onSurface;
          IconData? icon;

          if (answered) {
            if (isCorrect) {
              bgColor = Colors.green.withOpacity(0.15);
              borderColor = Colors.green;
              textColor = Colors.green;
              icon = Icons.check_circle_rounded;
            } else if (isSelected && !isCorrect) {
              bgColor = Colors.red.withOpacity(0.1);
              borderColor = Colors.red;
              textColor = Colors.red;
              icon = Icons.cancel_rounded;
            }
          }

          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: GestureDetector(
              onTap: answered ? null : () => onAnswer(choice),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(
                    horizontal: 18, vertical: 14),
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: borderColor, width: 1.5),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Directionality(
                        textDirection: TextDirection.rtl,
                        child: Text(choice,
                            style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: textColor)),
                      ),
                    ),
                    if (icon != null)
                      Icon(icon, color: textColor, size: 20),
                  ],
                ),
              ),
            ),
          );
        }),
        if (answered) _AnswerRevealBanner(entry: question.entry, cs: cs),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// FILL IN THE BLANK CARD
// ─────────────────────────────────────────────────────────────────────────────

class _FillBlankCard extends StatelessWidget {
  final QuizQuestion question;
  final bool answered;
  final TextEditingController controller;
  final void Function(String) onAnswer;
  final ColorScheme cs;

  const _FillBlankCard({
    required this.question,
    required this.answered,
    required this.controller,
    required this.onAnswer,
    required this.cs,
  });

  @override
  Widget build(BuildContext context) {
    final e = question.entry;
    final isCorrect = answered &&
        controller.text.toLowerCase().trim() ==
            question.correctAnswer.toLowerCase().trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: cs.primaryContainer.withOpacity(0.3),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            children: [
              Text('Fill in the blank',
                  style: TextStyle(
                      fontSize: 13,
                      color: cs.onSurfaceVariant,
                      letterSpacing: 0.5)),
              const SizedBox(height: 12),
              Directionality(
                textDirection: TextDirection.rtl,
                child: Text(
                  e.arabicTranslation,
                  style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: cs.primary),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 8),
              if (e.article != null)
                Text('(${e.article})',
                    style: TextStyle(
                        fontSize: 12, color: cs.onSurfaceVariant)),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Text(
          question.blankSentence ?? '',
          style:
              TextStyle(fontSize: 16, color: cs.onSurface, height: 1.6),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: controller,
          enabled: !answered,
          textCapitalization: TextCapitalization.none,
          style: TextStyle(fontSize: 18, color: cs.onSurface),
          decoration: InputDecoration(
            hintText: 'Type the missing word...',
            hintStyle: TextStyle(color: cs.onSurfaceVariant),
            filled: true,
            fillColor: cs.surfaceContainerHighest,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: cs.primary, width: 2),
            ),
            suffixIcon: answered
                ? Icon(
                    isCorrect ? Icons.check_circle : Icons.cancel,
                    color: isCorrect ? Colors.green : Colors.red,
                  )
                : null,
            contentPadding: const EdgeInsets.symmetric(
                horizontal: 16, vertical: 14),
          ),
          onSubmitted: answered ? null : (v) => onAnswer(v.trim()),
        ),
        if (!answered)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => onAnswer(controller.text.trim()),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                child: const Text('Check Answer'),
              ),
            ),
          ),
        if (answered) _AnswerRevealBanner(entry: question.entry, cs: cs),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ARABIC → GERMAN CARD
// ─────────────────────────────────────────────────────────────────────────────

class _ArabicToGermanCard extends StatelessWidget {
  final QuizQuestion question;
  final bool answered;
  final String? selectedAnswer;
  final Animation<double> shakeAnim;
  final Animation<double> popAnim;
  final void Function(String) onAnswer;
  final ColorScheme cs;

  const _ArabicToGermanCard({
    required this.question,
    required this.answered,
    required this.selectedAnswer,
    required this.shakeAnim,
    required this.popAnim,
    required this.onAnswer,
    required this.cs,
  });

  @override
  Widget build(BuildContext context) {
    final e = question.entry;
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: cs.primaryContainer.withOpacity(0.3),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            children: [
              Text('Which German word means…',
                  style: TextStyle(
                      fontSize: 13,
                      color: cs.onSurfaceVariant,
                      letterSpacing: 0.5)),
              const SizedBox(height: 12),
              Directionality(
                textDirection: TextDirection.rtl,
                child: Text(e.arabicTranslation,
                    style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                        color: cs.primary),
                    textAlign: TextAlign.center),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        ...question.choices.map((choice) {
          final isCorrect = choice == question.correctAnswer;
          final isSelected = choice == selectedAnswer;
          Color bgColor = cs.surfaceContainerHighest;
          Color borderColor = Colors.transparent;
          Color textColor = cs.onSurface;
          IconData? icon;

          if (answered) {
            if (isCorrect) {
              bgColor = Colors.green.withOpacity(0.15);
              borderColor = Colors.green;
              textColor = Colors.green;
              icon = Icons.check_circle_rounded;
            } else if (isSelected && !isCorrect) {
              bgColor = Colors.red.withOpacity(0.1);
              borderColor = Colors.red;
              textColor = Colors.red;
              icon = Icons.cancel_rounded;
            }
          }

          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: GestureDetector(
              onTap: answered ? null : () => onAnswer(choice),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(
                    horizontal: 18, vertical: 14),
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: borderColor, width: 1.5),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
// Replace your old Text(choice, ...) with this:
TappableWordText(
  text: choice,
  // We use alignment to ensure the words stay centered if your button is centered
  alignment: WrapAlignment.center, 
  style: TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.w600,
    color: textColor,
    // A height of 1.4 - 1.6 is usually best for tappable areas 
    // to prevent fingers from hitting two lines at once.
    height: 1.4, 
  ),
),
                    if (icon != null)
                      Icon(icon, color: textColor, size: 20),
                  ],
                ),
              ),
            ),
          );
        }),
        if (answered) _AnswerRevealBanner(entry: question.entry, cs: cs),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ANSWER REVEAL BANNER
// ─────────────────────────────────────────────────────────────────────────────

class _AnswerRevealBanner extends StatelessWidget {
  final DictionaryEntry entry;
  final ColorScheme cs;

  const _AnswerRevealBanner({required this.entry, required this.cs});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outline.withOpacity(0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            if (entry.article != null)
              Text('${entry.article} ',
                  style: TextStyle(
                      fontSize: 13,
                      color: _articleColor(entry.article!),
                      fontWeight: FontWeight.w600)),
            Text(entry.word,
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: cs.onSurface)),
            const SizedBox(width: 8),
            Text('→', style: TextStyle(color: cs.onSurfaceVariant)),
            const SizedBox(width: 8),
            Directionality(
              textDirection: TextDirection.rtl,
              child: Text(entry.arabicTranslation,
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: cs.primary)),
            ),
          ]),
          const SizedBox(height: 6),
          Text(entry.exampleSentence,
              style: TextStyle(
                  fontSize: 12,
                  color: cs.onSurfaceVariant,
                  fontStyle: FontStyle.italic)),
          const SizedBox(height: 2),
          Directionality(
            textDirection: TextDirection.rtl,
            child: Text(entry.exampleSentenceArabic,
                style:
                    TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
          ),
        ],
      ),
    );
  }
}

Color _articleColor(String article) {
  switch (article.toLowerCase()) {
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

// ─────────────────────────────────────────────────────────────────────────────
// SESSION RESULT SCREEN
// ─────────────────────────────────────────────────────────────────────────────

class _SessionResultScreen extends StatelessWidget {
  final int correct;
  final int wrong;
  final int streak;
  final bool endlessMode;
  final List<String> masteredWords;
  final VoidCallback onRestart;
  final VoidCallback onKeepGoing;

  const _SessionResultScreen({
    required this.correct,
    required this.wrong,
    required this.streak,
    required this.endlessMode,
    required this.masteredWords,
    required this.onRestart,
    required this.onKeepGoing,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final total = correct + wrong;
    final percent = total == 0 ? 0.0 : correct / total;
    final emoji =
        percent >= 0.8 ? '🏆' : percent >= 0.5 ? '💪' : '📚';
    final message = percent >= 0.8
        ? 'Excellent work!'
        : percent >= 0.5
            ? 'Good progress!'
            : 'Keep practicing!';

    return Scaffold(
      backgroundColor: cs.surface,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(emoji, style: const TextStyle(fontSize: 72)),
              const SizedBox(height: 16),
              Text(message,
                  style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface)),
              const SizedBox(height: 24),

              // Score ring
              Container(
                width: 140,
                height: 140,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: cs.primaryContainer.withOpacity(0.3),
                  border: Border.all(color: cs.primary, width: 4),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('$correct/$total',
                        style: TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.bold,
                            color: cs.primary)),
                    Text('correct',
                        style: TextStyle(
                            fontSize: 12, color: cs.onSurfaceVariant)),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Streak
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 20, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.orange.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('🔥', style: TextStyle(fontSize: 20)),
                    const SizedBox(width: 8),
                    Text('$streak day streak',
                        style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.orange)),
                  ],
                ),
              ),

              // Mastered words
              if (masteredWords.isNotEmpty) ...[
                const SizedBox(height: 20),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.green.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                        color: Colors.green.withOpacity(0.3)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        const Icon(Icons.emoji_events_rounded,
                            color: Colors.green, size: 16),
                        const SizedBox(width: 6),
                        Text(
                          '${masteredWords.length} word${masteredWords.length > 1 ? 's' : ''} mastered!',
                          style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: Colors.green),
                        ),
                      ]),
                      const SizedBox(height: 6),
                      Text(
                        masteredWords.join(', '),
                        style: TextStyle(
                            fontSize: 12, color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 32),

              // ── Keep Going (endless only) ──────────────────────────────
              if (endlessMode) ...[
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: onKeepGoing,
                    icon: const Icon(Icons.all_inclusive_rounded),
                    label: const Text('Keep Going  ∞',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold)),
                    style: FilledButton.styleFrom(
                      backgroundColor: cs.tertiaryContainer,
                      foregroundColor: cs.onTertiaryContainer,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14)),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],

              SizedBox(
                width: double.infinity,
                child: endlessMode
                    ? OutlinedButton(
                        onPressed: onRestart,
                        style: OutlinedButton.styleFrom(
                          padding:
                              const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        child: const Text('New Normal Session',
                            style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold)),
                      )
                    : FilledButton(
                        onPressed: onRestart,
                        style: FilledButton.styleFrom(
                          padding:
                              const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        child: const Text('New Session',
                            style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold)),
                      ),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Back to Dictionary'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}