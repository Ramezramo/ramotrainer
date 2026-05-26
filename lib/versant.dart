// versant.dart — Versant English Exam Simulator (Self-Score Edition)
// Packages required in pubspec.yaml:
//   flutter_tts: ^4.2.0
//   flutter_sound: ^9.2.13
//   just_audio: ^0.9.40
//   permission_handler: ^11.3.0
//   shared_preferences: ^2.2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_sound/flutter_sound.dart';
import 'package:just_audio/just_audio.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ramotrainer/versant_save_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main_file_api_service.dart';

// ─── PERSISTENCE KEYS ────────────────────────────────────────────────────────

class _Keys {
  static const lastResult = 'versant_last_result';
  static const bestGse = 'versant_best_gse';
  static const attemptCount = 'versant_attempt_count';
}

// ─── AI SERVICE ──────────────────────────────────────────────────────────────
class _VersantAi {
  static const _prefsKey = 'versant_used_items';
  static const _examCountKey = 'versant_exam_count';

  static final List<String> _topics = [
    'travel',
    'technology',
    'food',
    'sports',
    'weather',
    'work',
    'health',
    'family',
    'education',
    'environment',
    'money',
    'hobbies',
    'cities',
    'animals',
    'culture',
    'relationships',
    'science',
    'art',
    'history',
    'politics',
    'fashion',
    'music',
    'movies',
    'books',
    'cooking',
    'nature',
    'transportation',
    'shopping',
    'social media',
    'dreams',
    'celebrations',
    'volunteering',
    'fitness',
    'news',
  ];

  static List<String> _pickTopics(int count) {
    final shuffled = List<String>.from(_topics)..shuffle();
    return shuffled.take(count).toList();
  }

  // ─── Persistence ────────────────────────────────────────────────

  static Future<Map<ExamSection, List<String>>> _loadUsedItems() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null) return {};
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return decoded.map(
      (k, v) => MapEntry(
        ExamSection.values.firstWhere((e) => e.name == k),
        List<String>.from(v),
      ),
    );
  }

  static Future<void> _persistUsedItems(
    Map<ExamSection, List<String>> items,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(items.map((k, v) => MapEntry(k.name, v)));
    await prefs.setString(_prefsKey, encoded);
  }

  static Future<void> _appendUsed(
    ExamSection section,
    List<String> newItems,
  ) async {
    final all = await _loadUsedItems();
    all[section] = [...(all[section] ?? []), ...newItems];
    await _persistUsedItems(all);
  }

  static Future<String> _avoidBlock(ExamSection section) async {
    final all = await _loadUsedItems();
    final used = all[section] ?? [];
    if (used.isEmpty) return '';
    final sample = used.length > 40 ? used.sublist(used.length - 40) : used;
    return '\nDo NOT repeat or closely resemble any of these:\n${sample.join('\n')}\n';
  }

  // ─── Exam counter ────────────────────────────────────────────────

  static Future<void> markExamCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    final count = (prefs.getInt(_examCountKey) ?? 0) + 1;
    if (count >= 3) {
      await prefs.remove(_prefsKey);
      await prefs.remove(_examCountKey);
    } else {
      await prefs.setInt(_examCountKey, count);
    }
  }

  // ─── Main entry ──────────────────────────────────────────────────

  static Future<List<String>> generateQuestions(
    ExamSection section,
    int count,
  ) async {
    final prompt = await _buildGenPrompt(section, count);
    final raw = await AiService.ask(prompt);
    final cleaned = raw
        .replaceAll(RegExp(r'```json\s*'), '')
        .replaceAll(RegExp(r'```\s*'), '')
        .trim();
    final list = jsonDecode(cleaned) as List;
    final result = list.map((e) => e.toString()).toList();
    await _appendUsed(section, result);
    return result;
  }

  // ─── Prompt builder ──────────────────────────────────────────────

  static Future<String> _buildGenPrompt(ExamSection section, int count) async {
    final isEn = AppConfig.learningLang == 'en';
    final lang = isEn ? 'English' : 'German';
    final level = isEn ? 'B1' : 'A2-B1';
    final topics = _pickTopics(count);
    final topicLine =
        'Use these specific topics (one per item): ${topics.join(', ')}.';
    final avoid = await _avoidBlock(section);

    switch (section) {
      case ExamSection.readAloud:
        return '''Generate $count unique $lang sentences at $level level for repetition practice.
Each sentence must be 8-12 words.
Keep vocabulary common and sentences natural. Avoid rare words, idioms, or overly complex structures.
$topicLine
Vary sentence rhythm and vocabulary. No two sentences should have the same opening pattern.
$avoid
Return a JSON array of $count strings. No markdown, no explanation, no examples.''';

      case ExamSection.repeat:
        return '''Generate $count unique $lang sentences at $level level for repetition practice.
Each sentence must be 8-12 words.
Keep vocabulary common and sentences natural. Avoid rare words, idioms, or overly complex structures.
$topicLine
Vary sentence rhythm and vocabulary. No two sentences should have the same opening pattern.
$avoid
Return a JSON array of $count strings. No markdown, no explanation, no examples.''';

      case ExamSection.sentenceBuilds:
        return '''Generate $count unique $lang sentence-building prompts at $level level.
Each prompt is exactly 3 word groups separated by " | " that form one correct $lang sentence when rearranged.
Keep vocabulary common and sentences natural. Avoid rare words, idioms, or overly complex structures.
$topicLine
Each prompt must use different grammar structures (e.g. simple present, simple past, questions).
$avoid
Return a JSON array of $count strings. No markdown, no explanation, no examples.''';

      case ExamSection.storyRetelling:
        return '''Generate $count unique short $lang stories at $level level for retelling practice.
Each story is 4-5 sentences with a clear beginning, middle, and end.
Keep vocabulary common and sentences natural. Avoid rare words, idioms, or overly complex structures.
$topicLine
Each story must have completely different characters, settings, and plot. Mix genres: some funny, some dramatic, some everyday situations.
$avoid
Return a JSON array of $count strings, each string being one complete story. No markdown, no explanation, no examples.''';

      case ExamSection.shortAnswers:
        return '''Generate $count unique everyday $lang questions at $level level requiring a 1-2 sentence spoken answer.
Keep vocabulary common and questions natural. Avoid rare words, idioms, or overly complex structures.
$topicLine
Vary question types: some ask for opinions, some for descriptions, some for personal experiences.
$avoid
Return a JSON array of $count strings. No markdown, no explanation, no examples.''';

      case ExamSection.openQuestions:
        return '''Generate $count unique conversational $lang questions at $level level for a speaking exam.
Each question must be under 12 words.
Keep vocabulary common and questions natural. Avoid rare words, idioms, or overly complex structures.
$topicLine
Mix question starters: What, How, Why, Do you, Have you, Would you, Can you. No two questions should start the same way.
$avoid
Return a JSON array of $count strings. No markdown, no explanation, no examples.''';
      case ExamSection.wordRecall:
        return '''Generate $count unique $lang vocabulary questions at $level level where the answer is exactly 1–3 words.
Each question must be phrased as a natural spoken question ending with a question mark.
The answer must be a single common word or very short phrase — nothing obscure or abstract.
$topicLine
Example style: "What do you call the underground train that runs beneath a city?" → metro
Example style: "What is the word for the meal you eat in the middle of the day?" → lunch
Example style: "What do you call a person who treats sick animals?" → vet
Write only the question. Do NOT include the answer, any brackets, or any hint.
$avoid
Return a JSON array of $count strings. No markdown, no explanation, no examples.''';
    }
  }
}

// ─── DATA MODELS ─────────────────────────────────────────────────────────────

enum ExamSection {
  wordRecall,
  readAloud,
  repeat,
  sentenceBuilds,
  storyRetelling,
  shortAnswers,
  openQuestions,
}

extension ExamSectionX on ExamSection {
  String get name {
    switch (this) {
      case ExamSection.wordRecall:
        return 'Word Recall';
      case ExamSection.readAloud:
        return 'Read Aloud';
      case ExamSection.repeat:
        return 'Repeat';
      case ExamSection.sentenceBuilds:
        return 'Sentence Builds';
      case ExamSection.storyRetelling:
        return 'Story Retelling';
      case ExamSection.shortAnswers:
        return 'Short Answers';
      case ExamSection.openQuestions:
        return 'Open Questions';
    }
  }

  String get icon {
    switch (this) {
      case ExamSection.wordRecall:
        return '🧠';
      case ExamSection.readAloud:
        return '📖';
      case ExamSection.repeat:
        return '🔁';
      case ExamSection.sentenceBuilds:
        return '🧩';
      case ExamSection.storyRetelling:
        return '📚';
      case ExamSection.shortAnswers:
        return '💬';
      case ExamSection.openQuestions:
        return '🎙️';
    }
  }

  String get instructions {
    switch (this) {
      case ExamSection.readAloud:
        return 'Listen to the sentence spoken aloud, then repeat it clearly and naturally. Your voice will be recorded.';
      case ExamSection.repeat:
        return 'Listen carefully to each sentence spoken by the app, then repeat it exactly as you heard it. Your voice will be recorded.';
      case ExamSection.sentenceBuilds:
        return 'Three word groups will appear on screen. Listen to the correct sentence, then say it aloud in your own words. Your voice will be recorded.';
      case ExamSection.storyRetelling:
        return 'Listen to a short story. When the timer starts, retell the story in your own words as completely as you can. Your voice will be recorded.';
      case ExamSection.shortAnswers:
        return 'Listen to a question and give a brief spoken answer of one or two sentences. Your voice will be recorded.';
      case ExamSection.openQuestions:
        return 'A topic will appear on screen. Speak freely about it for the full time given. Your voice will be recorded.';
      case ExamSection.wordRecall:
        return 'Listen to a clue or definition read aloud. Then say the word or short phrase it describes — answer in 1 to 3 words. Speak clearly into the microphone.';
    }
  }

  int get questionCount {
    switch (this) {
      case ExamSection.readAloud:
        return 5;
      case ExamSection.repeat:
        return 5;
      case ExamSection.sentenceBuilds:
        return 4;
      case ExamSection.storyRetelling:
        return 2;
      case ExamSection.shortAnswers:
        return 5;
      case ExamSection.openQuestions:
        return 2;
      case ExamSection.wordRecall:
        return 5;
    }
  }

  int get secondsPerQuestion {
    switch (this) {
      case ExamSection.readAloud:
        return 20;
      case ExamSection.repeat:
        return 15;
      case ExamSection.sentenceBuilds:
        return 30;
      case ExamSection.storyRetelling:
        return 60;
      case ExamSection.shortAnswers:
        return 15;
      case ExamSection.openQuestions:
        return 40;
      case ExamSection.wordRecall:
        return 10;
    }
  }

  bool get ttsQuestion => true;

  String ttsText(String rawQuestion) {
    if (this == ExamSection.sentenceBuilds) {
      return rawQuestion.split('|').map((s) => s.trim()).join(' ');
    }
    return rawQuestion;
  }

  List<String> get scoringCriteria {
    switch (this) {
      case ExamSection.readAloud:
        return [
          'Did I pronounce every word clearly?',
          'Did I read at a natural, steady pace?',
          'Did I avoid skipping or mispronouncing words?',
        ];
      case ExamSection.repeat:
        return [
          'Did I repeat the sentence exactly?',
          'Did I keep the same word order?',
          'Did I sound natural and not robotic?',
        ];
      case ExamSection.sentenceBuilds:
        return [
          'Did I form a grammatically correct sentence?',
          'Did I use all three word groups?',
          'Did the sentence sound natural?',
        ];
      case ExamSection.storyRetelling:
        return [
          'Did I cover the main events of the story?',
          'Did I speak fluently without long pauses?',
          'Did I use my own words naturally?',
        ];
      case ExamSection.shortAnswers:
        return [
          'Did I answer the question directly?',
          'Was my answer 1–2 clear sentences?',
          'Did I use correct grammar?',
        ];
      case ExamSection.openQuestions:
        return [
          'Did I speak for most of the time given?',
          'Did I stay on topic?',
          'Did I express ideas clearly and fluently?',
        ];
      case ExamSection.wordRecall:
        return [
          'Did I say the correct word or phrase?',
          'Did I answer within the time limit?',
          'Was my pronunciation clear?',
        ];
    }
  }
}

/// Holds one recorded question
class RecordedQuestion {
  final ExamSection section;
  final String question;
  final String audioPath;
  int? selfScore;

  RecordedQuestion({
    required this.section,
    required this.question,
    required this.audioPath,
    this.selfScore,
  });
}

// ─── PERSISTENCE ─────────────────────────────────────────────────────────────

class _VersantStorage {
  static Future<void> saveResult(
    List<RecordedQuestion> recordings,
    double gseScore,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = {
        'gseScore': gseScore,
        'date': DateTime.now().toIso8601String(),
        'questions': recordings
            .map(
              (r) => {
                'section': r.section.index,
                'question': r.question,
                'selfScore': r.selfScore ?? 0,
              },
            )
            .toList(),
      };
      await prefs.setString(_Keys.lastResult, jsonEncode(data));

      final prev = prefs.getDouble(_Keys.bestGse) ?? 0;
      if (gseScore > prev) await prefs.setDouble(_Keys.bestGse, gseScore);

      final count = (prefs.getInt(_Keys.attemptCount) ?? 0) + 1;
      await prefs.setInt(_Keys.attemptCount, count);
    } catch (e) {
      debugPrint('VersantStorage.saveResult error: $e');
    }
  }

  static Future<double?> loadBestGse() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getDouble(_Keys.bestGse);
    } catch (_) {
      return null;
    }
  }

  static Future<int> loadAttemptCount() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt(_Keys.attemptCount) ?? 0;
    } catch (_) {
      return 0;
    }
  }
}

// ─── APP ─────────────────────────────────────────────────────────────────────

class VersantApp extends StatelessWidget {
  const VersantApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Versant Exam',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: AppTokens.bgDeep,
        colorScheme: ColorScheme.dark(
          primary: AppTokens.teal,
          secondary: AppTokens.accent,
          surface: AppTokens.bgCard,
          background: AppTokens.bgDeep,
        ),
        textTheme: TextTheme(
          displayLarge: TextStyle(
            color: AppTokens.textPrimary,
            fontWeight: FontWeight.w700,
            letterSpacing: -1,
          ),
          headlineMedium: TextStyle(
            color: AppTokens.textPrimary,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.5,
          ),
          titleLarge: TextStyle(
            color: AppTokens.textPrimary,
            fontWeight: FontWeight.w600,
          ),
          bodyLarge: TextStyle(color: AppTokens.textSecondary, height: 1.6),
          bodyMedium: TextStyle(color: AppTokens.textSecondary, height: 1.5),
        ),
        appBarTheme: AppBarTheme(
          elevation: 0,
          backgroundColor: AppTokens.bgDeep,
          foregroundColor: AppTokens.textPrimary,
          centerTitle: true,
        ),
      ),
      home: const HomeScreen(),
    );
  }
}

// ─── HOME SCREEN ─────────────────────────────────────────────────────────────

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  bool _checking = false;
  late AnimationController _pulseCtrl;
  late Animation<double> _pulse;
  double? _bestGse;
  int _attemptCount = 0;

  @override
  void initState() {
    super.initState();
    AppConfig.loadLearningLang();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    _pulse = Tween<double>(
      begin: 0.95,
      end: 1.05,
    ).animate(CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));
    _loadStats();
  }

  Future<void> _loadStats() async {
    final best = await _VersantStorage.loadBestGse();
    final count = await _VersantStorage.loadAttemptCount();
    if (mounted)
      setState(() {
        _bestGse = best;
        _attemptCount = count;
      });
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  Future<void> _startExam() async {
    setState(() => _checking = true);
    final mic = await Permission.microphone.request();
    setState(() => _checking = false);
    if (!mounted) return;
    if (mic.isGranted) {
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const ExamScreen()))
          .then((_) => _loadStats());
    } else {
      _showPermissionDialog();
    }
  }

  void _showPermissionDialog() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppTokens.bgCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        ),
        title: Text(
          'Microphone Required',
          style: TextStyle(color: AppTokens.textPrimary),
        ),
        content: Text(
          'This exam records your voice for self-review. Please grant microphone permission in Settings.',
          style: TextStyle(color: AppTokens.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              'Cancel',
              style: TextStyle(color: AppTokens.textSecondary),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              openAppSettings();
            },
            child: Text(
              'Open Settings',
              style: TextStyle(color: AppTokens.teal),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [AppTokens.bgElevated, AppTokens.bgDeep],
          ),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(28, 40, 28, 40),
            child: Column(
              children: [
                const SizedBox(height: 20),
                ScaleTransition(
                  scale: _pulse,
                  child: Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [AppTokens.teal, AppTokens.accent],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: AppTokens.teal.withOpacity(0.4),
                          blurRadius: 32,
                          spreadRadius: 4,
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.record_voice_over_rounded,
                      color: Colors.white,
                      size: 44,
                    ),
                  ),
                ),
                const SizedBox(height: 28),
                Text(
                  'VERSANT',
                  style: TextStyle(
                    color: AppTokens.textPrimary,
                    fontSize: 34,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 6,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'English Proficiency Exam',
                  style: TextStyle(
                    color: AppTokens.textSecondary,
                    fontSize: 14,
                    letterSpacing: 1.5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  AppConfig.learningLang == 'en' ? 'English' : 'Deutsch',
                  style: TextStyle(
                    color: AppTokens.teal,
                    fontSize: 12,
                    letterSpacing: 1,
                    fontWeight: FontWeight.w600,
                  ),
                ),

                if (_attemptCount > 0) ...[
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: _statChip(
                          label: 'Attempts',
                          value: '$_attemptCount',
                          color: AppTokens.teal,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _statChip(
                          label: 'Best GSE',
                          value: _bestGse != null
                              ? _bestGse!.toStringAsFixed(0)
                              : '—',
                          color: AppTokens.gold,
                        ),
                      ),
                    ],
                  ),
                ],

                const SizedBox(height: 36),
                _infoCard(),
                const SizedBox(height: 24),
                _sectionsPreview(),
                const SizedBox(height: 40),

                SizedBox(
                  width: double.infinity,
                  height: 58,
                  child: ElevatedButton(
                    onPressed: _checking ? null : _startExam,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTokens.teal,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
                      ),
                    ),
                    child: _checking
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2.5,
                            ),
                          )
                        : Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.play_arrow_rounded, size: 22),
                              const SizedBox(width: 8),
                              Text(
                                _attemptCount > 0
                                    ? 'Retake Exam'
                                    : 'Begin Exam',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Make sure you are in a quiet environment.\nYour answers will be recorded for self-review.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppTokens.textMuted,
                    fontSize: 12,
                    height: 1.6,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _statChip({
    required String label,
    required String value,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: color.withOpacity(0.25)),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 22,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(color: AppTokens.textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _infoCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: AppTokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline_rounded, color: AppTokens.teal, size: 18),
              const SizedBox(width: 8),
              Text(
                'How It Works',
                style: TextStyle(
                  color: AppTokens.textPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _bullet('6 sections covering all key speaking skills'),
          _bullet('Questions are freshly generated by AI every exam'),
          _bullet('Your voice is recorded for each answer'),
          _bullet('After the exam, listen back and score yourself'),
          _bullet('Results mapped to the GSE scale (20–80)'),
          _bullet('Estimated exam time: 15–20 minutes'),
          _bullet('Your best score is saved automatically'),
        ],
      ),
    );
  }

  Widget _bullet(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 7),
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: AppTokens.teal,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: AppTokens.textSecondary, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionsPreview() {
    return Column(
      children: ExamSection.values.map((s) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: AppTokens.bgCard,
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              border: Border.all(color: AppTokens.border),
            ),
            child: Row(
              children: [
                Text(s.icon, style: const TextStyle(fontSize: 18)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.name,
                        style: TextStyle(
                          color: AppTokens.textPrimary,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        '${s.questionCount} questions · ${s.secondsPerQuestion}s each',
                        style: TextStyle(
                          color: AppTokens.textMuted,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                _chip(_sectionLabel(s), _sectionColor(s)),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  String _sectionLabel(ExamSection s) {
    switch (s) {
      case ExamSection.readAloud:
        return 'Reading';
      case ExamSection.repeat:
        return 'Listening';
      case ExamSection.sentenceBuilds:
        return 'Grammar';
      case ExamSection.storyRetelling:
        return 'Fluency';
      case ExamSection.shortAnswers:
        return 'Speaking';
      case ExamSection.openQuestions:
        return 'Extended';
      case ExamSection.wordRecall:
        return 'Vocabulary';
    }
  }

  Color _sectionColor(ExamSection s) {
    final colors = [
      AppTokens.teal,
      AppTokens.accent,
      AppTokens.gold,
      AppTokens.danger,
      AppTokens.teal,
      AppTokens.accent,
    ];
    return colors[s.index % colors.length];
  }

  Widget _chip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

// ─── EXAM SCREEN ─────────────────────────────────────────────────────────────

enum _Phase { sectionIntro, generating, tts, countdown, done }

class ExamScreen extends StatefulWidget {
  const ExamScreen({super.key});
  @override
  State<ExamScreen> createState() => _ExamScreenState();
}

class _ExamScreenState extends State<ExamScreen> with TickerProviderStateMixin {
  final _tts = FlutterTts();
  final _recorder = FlutterSoundRecorder();
  bool _recorderReady = false;

  final List<RecordedQuestion> _recordings = [];

  List<String> _currentSectionQuestions = [];

  int _sectionIndex = 0;
  int _questionIndex = 0;
  _Phase _phase = _Phase.sectionIntro;
  String _currentQuestion = '';
  String _statusMessage = '';

  late AnimationController _timerCtrl;
  Timer? _countdownTimer;
  int _secondsLeft = 0;
  int _totalSeconds = 0;

  String? _currentRecordingPath;
Future<List<String>>? _nextSectionPrefetch;
  ExamSection get _currentSection => ExamSection.values[_sectionIndex];

  @override
  void initState() {
    super.initState();
    _timerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    );
    _initRecorder();
    _initTts();
    _startSection();
  }

@override
void dispose() {
  _nextSectionPrefetch = null;
  _tts.stop();
  _recorder.closeRecorder();
  _countdownTimer?.cancel();
  _timerCtrl.dispose();
  super.dispose();
}

  Future<void> _initRecorder() async {
    await _recorder.openRecorder();
    setState(() => _recorderReady = true);
  }

  Future<void> _initTts() async {
    final lang = AppConfig.learningLang == 'en' ? 'en-US' : 'de-DE';
    await _tts.setLanguage(lang);
    await _tts.setSpeechRate(0.45);
    await _tts.setPitch(1.0);
    await _tts.setVolume(1.0);
  }

  // ── Section flow ────────────────────────────────────────────────────────

  void _startSection() => setState(() => _phase = _Phase.sectionIntro);
Future<void> _proceedFromIntro() async {
  setState(() {
    _phase = _Phase.generating;
    _statusMessage = 'Generating questions with AI…';
  });

  if (_nextSectionPrefetch != null) {
    _currentSectionQuestions = await _nextSectionPrefetch!;
    _nextSectionPrefetch = null;
  } else {
    _currentSectionQuestions = await _VersantAi.generateQuestions(
      _currentSection,
      _currentSection.questionCount,
    );
  }

  final nextIndex = _sectionIndex + 1;
  if (nextIndex < ExamSection.values.length) {
    final nextSection = ExamSection.values[nextIndex];
    _nextSectionPrefetch = _VersantAi.generateQuestions(
      nextSection,
      nextSection.questionCount,
    );
  }

  _questionIndex = 0;
  _showQuestion();
}

  void _showQuestion() {
    if (_questionIndex >= _currentSectionQuestions.length) {
      _finishSection();
      return;
    }

    _currentQuestion = _currentSectionQuestions[_questionIndex];
    setState(() => _phase = _Phase.tts);
    _speakThenRecord();
  }

  Future<void> _speakThenRecord() async {
    if (_currentSection.ttsQuestion) {
      _tts.setCompletionHandler(() {
        if (mounted) _startRecordingAndCountdown();
      });
      await _tts.speak(_currentSection.ttsText(_currentQuestion));
    } else {
      await _startRecordingAndCountdown();
    }
  }

  Future<void> _startRecordingAndCountdown() async {
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/versant_s${_sectionIndex}_q${_questionIndex}.aac';
    _currentRecordingPath = path;

    if (_recorderReady) {
      await _recorder.startRecorder(toFile: path, codec: Codec.aacADTS);
    }

    final seconds = _currentSection.secondsPerQuestion;
    setState(() {
      _phase = _Phase.countdown;
      _secondsLeft = seconds;
      _totalSeconds = seconds;
    });

    _timerCtrl.duration = Duration(seconds: seconds);
    _timerCtrl.forward(from: 0);

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _secondsLeft--);
      if (_secondsLeft <= 0) {
        t.cancel();
        _onTimerEnd();
      }
    });
  }

  Future<void> _stopRecording() async {
    if (_recorderReady && _recorder.isRecording) {
      await _recorder.stopRecorder();
    }
  }

  Future<void> _onTimerEnd() async {
    _countdownTimer?.cancel();
    _timerCtrl.stop();
    await _stopRecording();

    if (_currentRecordingPath != null) {
      _recordings.add(
        RecordedQuestion(
          section: _currentSection,
          question: _currentQuestion,
          audioPath: _currentRecordingPath!,
        ),
      );
    }

    setState(() => _phase = _Phase.done);
    await Future.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;

    _questionIndex++;
    _showQuestion();
  }

  Future<void> _onDoneTapped() async {
    if (_phase != _Phase.countdown) return;
    _countdownTimer?.cancel();
    _timerCtrl.stop();
    await _stopRecording();

    if (_currentRecordingPath != null) {
      _recordings.add(
        RecordedQuestion(
          section: _currentSection,
          question: _currentQuestion,
          audioPath: _currentRecordingPath!,
        ),
      );
    }

    setState(() => _phase = _Phase.done);
    await Future.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;

    _questionIndex++;
    _showQuestion();
  }

  void _finishSection() {
    if (_sectionIndex < ExamSection.values.length - 1) {
      setState(() {
        _sectionIndex++;
        _questionIndex = 0;
        _currentSectionQuestions = [];
        _phase = _Phase.sectionIntro;
      });
    } else {
      _goToReview();
    }
  }

  void _goToReview() async {
    await _VersantAi.markExamCompleted();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => SaveScreen(recordings: List.from(_recordings)),
      ),
    );
  }

  // ── UI ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: _showExitDialog,
        ),
        title: Text(
          _phase == _Phase.sectionIntro
              ? _currentSection.name
              : '${_currentSection.name} · ${_questionIndex + 1}/${_currentSection.questionCount}',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        actions: [_progressBadge(), const SizedBox(width: 12)],
      ),
      body: _buildPhaseBody(),
    );
  }

  Widget _progressBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: AppTokens.teal.withOpacity(0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTokens.teal.withOpacity(0.35)),
      ),
      child: Text(
        '${_sectionIndex + 1}/${ExamSection.values.length}',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: AppTokens.teal,
        ),
      ),
    );
  }

  Widget _buildPhaseBody() {
    switch (_phase) {
      case _Phase.sectionIntro:
        return _buildIntroBody();
      case _Phase.generating:
        return _buildLoadingBody();
      case _Phase.tts:
        return _buildTtsBody();
      case _Phase.countdown:
        return _buildCountdownBody();
      case _Phase.done:
        return _buildDoneBody();
    }
  }

  Widget _buildIntroBody() {
    final s = _currentSection;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 40),
      child: Column(
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppTokens.teal.withOpacity(0.12),
              border: Border.all(color: AppTokens.teal.withOpacity(0.35)),
            ),
            child: Center(
              child: Text(s.icon, style: const TextStyle(fontSize: 36)),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            s.name,
            style: TextStyle(
              color: AppTokens.textPrimary,
              fontSize: 26,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${s.questionCount} questions · ${s.secondsPerQuestion} seconds each',
            style: TextStyle(color: AppTokens.textMuted, fontSize: 13),
          ),
          const SizedBox(height: 32),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AppTokens.bgCard,
              borderRadius: BorderRadius.circular(AppTokens.radiusLg),
              border: Border.all(color: AppTokens.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.lightbulb_outline_rounded,
                      color: AppTokens.gold,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Instructions',
                      style: TextStyle(
                        color: AppTokens.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  s.instructions,
                  style: TextStyle(color: AppTokens.textSecondary, height: 1.6),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTokens.teal.withOpacity(0.06),
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              border: Border.all(color: AppTokens.teal.withOpacity(0.25)),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.auto_awesome_rounded,
                  color: AppTokens.teal,
                  size: 14,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Questions will be freshly generated by AI — unique every time.',
                    style: TextStyle(color: AppTokens.teal, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTokens.danger.withOpacity(0.08),
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              border: Border.all(color: AppTokens.danger.withOpacity(0.3)),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.fiber_manual_record,
                  color: AppTokens.danger,
                  size: 14,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Recording will start automatically after the question is read.',
                    style: TextStyle(color: AppTokens.danger, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 32),
          SizedBox(
            width: double.infinity,
            height: 54,
            child: ElevatedButton(
              onPressed: _proceedFromIntro,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTokens.teal,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTokens.radiusLg),
                ),
              ),
              child: const Text(
                'Start Section',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingBody() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppTokens.teal.withOpacity(0.1),
              border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: AppTokens.teal,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            _statusMessage,
            style: TextStyle(color: AppTokens.textSecondary, fontSize: 14),
          ),
          const SizedBox(height: 8),
          Text(
            'This may take a few seconds…',
            style: TextStyle(color: AppTokens.textMuted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildTtsBody() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppTokens.accent.withOpacity(0.1),
              border: Border.all(color: AppTokens.accent.withOpacity(0.4)),
            ),
            child: Icon(
              Icons.volume_up_rounded,
              color: AppTokens.accent,
              size: 32,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Listen carefully…',
            style: TextStyle(color: AppTokens.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Text(
            'Recording starts when audio finishes',
            style: TextStyle(color: AppTokens.textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _buildCountdownBody() {
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
            child: Column(
              children: [
                const SizedBox(height: 16),
                _CircularCountdown(
                  secondsLeft: _secondsLeft,
                  totalSeconds: _totalSeconds,
                ),
                const SizedBox(height: 28),
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppTokens.danger.withOpacity(0.15),
                    border: Border.all(
                      color: AppTokens.danger.withOpacity(0.5),
                    ),
                  ),
                  child: Icon(
                    Icons.mic_rounded,
                    color: AppTokens.danger,
                    size: 24,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Recording your answer…',
                  style: TextStyle(color: AppTokens.danger, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
        Container(
          color: AppTokens.bgDeep,
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          child: SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton.icon(
              onPressed: _onDoneTapped,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTokens.bgElevated,
                foregroundColor: AppTokens.textPrimary,
                side: BorderSide(color: AppTokens.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTokens.radiusLg),
                ),
              ),
              icon: Icon(
                Icons.check_circle_outline_rounded,
                size: 18,
                color: AppTokens.teal,
              ),
              label: const Text(
                'Done Speaking',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDoneBody() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppTokens.teal.withOpacity(0.12),
              border: Border.all(color: AppTokens.teal.withOpacity(0.4)),
            ),
            child: Icon(Icons.check_rounded, color: AppTokens.teal, size: 32),
          ),
          const SizedBox(height: 16),
          Text(
            'Saved!',
            style: TextStyle(
              color: AppTokens.teal,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _questionCard() {
    final isSentenceBuild = _currentSection == ExamSection.sentenceBuilds;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
        boxShadow: [
          BoxShadow(color: AppTokens.teal.withOpacity(0.06), blurRadius: 16),
        ],
      ),
      child: isSentenceBuild
          ? _SentenceBuildCard(prompt: _currentQuestion)
          : Text(
              _currentQuestion,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppTokens.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w500,
                height: 1.6,
              ),
            ),
    );
  }

  void _showExitDialog() {
    _tts.stop();
    _countdownTimer?.cancel();

    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppTokens.bgCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        ),
        title: Text(
          'Exit Exam?',
          style: TextStyle(color: AppTokens.textPrimary),
        ),
        content: Text(
          'Your recordings will be lost if you exit now.',
          style: TextStyle(color: AppTokens.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              if (_phase == _Phase.countdown) {
                _countdownTimer = Timer.periodic(const Duration(seconds: 1), (
                  t,
                ) {
                  if (!mounted) {
                    t.cancel();
                    return;
                  }
                  setState(() => _secondsLeft--);
                  if (_secondsLeft <= 0) {
                    t.cancel();
                    _onTimerEnd();
                  }
                });
              }
            },
            child: Text('Continue', style: TextStyle(color: AppTokens.teal)),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              await _stopRecording();
              if (!mounted) return;

              await Navigator.pushReplacement(
                context,
                MaterialPageRoute(builder: (_) => HomeScreen()),
              );
            },
            child: Text('Exit', style: TextStyle(color: AppTokens.danger)),
          ),
        ],
      ),
    );
  }
}

// ─── REVIEW SCREEN ───────────────────────────────────────────────────────────

class ReviewScreen extends StatefulWidget {
  final List<RecordedQuestion> recordings;
  const ReviewScreen({super.key, required this.recordings});
  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  int _current = 0;
  bool _allScored = false;

  RecordedQuestion get _rec => widget.recordings[_current];

  void _setScore(int score) {
    setState(() {
      _rec.selfScore = score;
      _allScored = widget.recordings.every((r) => r.selfScore != null);
    });
  }

  void _next() {
    if (_current < widget.recordings.length - 1) setState(() => _current++);
  }

  void _prev() {
    if (_current > 0) setState(() => _current--);
  }

  void _submitResults() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => ResultScreen(recordings: widget.recordings),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.recordings.length;
    final scored = widget.recordings.where((r) => r.selfScore != null).length;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text(
          'Self Review',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(
                '$scored/$total scored',
                style: TextStyle(color: AppTokens.textMuted, fontSize: 12),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          LinearProgressIndicator(
            value: scored / total,
            backgroundColor: AppTokens.border,
            valueColor: AlwaysStoppedAnimation<Color>(AppTokens.teal),
            minHeight: 3,
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
              child: Column(
                children: [
                  Row(
                    children: [
                      IconButton(
                        onPressed: _current > 0 ? _prev : null,
                        icon: Icon(
                          Icons.arrow_back_ios_rounded,
                          color: _current > 0
                              ? AppTokens.teal
                              : AppTokens.border,
                        ),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            Text(
                              _rec.section.icon,
                              style: const TextStyle(fontSize: 22),
                            ),
                            Text(
                              _rec.section.name,
                              style: TextStyle(
                                color: AppTokens.textPrimary,
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                            Text(
                              'Question ${_current + 1} of $total',
                              style: TextStyle(
                                color: AppTokens.textMuted,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: _current < total - 1 ? _next : null,
                        icon: Icon(
                          Icons.arrow_forward_ios_rounded,
                          color: _current < total - 1
                              ? AppTokens.teal
                              : AppTokens.border,
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 20),

                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: AppTokens.bgCard,
                      borderRadius: BorderRadius.circular(AppTokens.radiusLg),
                      border: Border.all(color: AppTokens.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Question',
                          style: TextStyle(
                            color: AppTokens.textMuted,
                            fontSize: 11,
                            letterSpacing: 1,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _rec.question,
                          style: TextStyle(
                            color: AppTokens.textPrimary,
                            fontSize: 15,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),
                  _AudioPlayerCard(
                    key: ValueKey(_current),
                    audioPath: _rec.audioPath,
                  ),
                  const SizedBox(height: 16),

                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: AppTokens.bgCard,
                      borderRadius: BorderRadius.circular(AppTokens.radiusLg),
                      border: Border.all(color: AppTokens.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.checklist_rounded,
                              color: AppTokens.gold,
                              size: 16,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Scoring Criteria',
                              style: TextStyle(
                                color: AppTokens.textPrimary,
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        ..._rec.section.scoringCriteria.map(
                          (c) => Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  margin: const EdgeInsets.only(top: 7),
                                  width: 4,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: AppTokens.gold,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    c,
                                    style: TextStyle(
                                      color: AppTokens.textSecondary,
                                      fontSize: 12,
                                      height: 1.5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),
                  _ScorePicker(
                    currentScore: _rec.selfScore,
                    onScore: _setScore,
                  ),
                  const SizedBox(height: 28),

                  Row(
                    children: [
                      if (_current > 0)
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _prev,
                            style: OutlinedButton.styleFrom(
                              side: BorderSide(color: AppTokens.border),
                              foregroundColor: AppTokens.textSecondary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  AppTokens.radiusMd,
                                ),
                              ),
                            ),
                            child: const Text('Previous'),
                          ),
                        ),
                      if (_current > 0) const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: _current < total - 1
                            ? ElevatedButton(
                                onPressed: _next,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTokens.teal,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      AppTokens.radiusMd,
                                    ),
                                  ),
                                ),
                                child: const Text(
                                  'Next',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                              )
                            : ElevatedButton(
                                onPressed: _allScored ? _submitResults : null,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: _allScored
                                      ? AppTokens.teal
                                      : AppTokens.border,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      AppTokens.radiusMd,
                                    ),
                                  ),
                                ),
                                child: Text(
                                  _allScored
                                      ? 'See Results →'
                                      : 'Score all first',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── AUDIO PLAYER CARD ───────────────────────────────────────────────────────

class _AudioPlayerCard extends StatefulWidget {
  final String audioPath;
  const _AudioPlayerCard({super.key, required this.audioPath});
  @override
  State<_AudioPlayerCard> createState() => _AudioPlayerCardState();
}

class _AudioPlayerCardState extends State<_AudioPlayerCard> {
  late AudioPlayer _player;
  bool _playing = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  @override
  void initState() {
    super.initState();
    _player = AudioPlayer();
    _setupPlayer();
  }

  Future<void> _setupPlayer() async {
    try {
      await _player.setFilePath(widget.audioPath);
      _player.durationStream.listen((d) {
        if (mounted && d != null) setState(() => _duration = d);
      });
      _player.positionStream.listen((p) {
        if (mounted) setState(() => _position = p);
      });
      _player.playerStateStream.listen((state) {
        if (mounted) setState(() => _playing = state.playing);
        if (state.processingState == ProcessingState.completed) {
          _player.seek(Duration.zero);
          if (mounted)
            setState(() {
              _playing = false;
              _position = Duration.zero;
            });
        }
      });
    } catch (e) {
      debugPrint('AudioPlayer setup error: $e');
    }
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final progress = _duration.inMilliseconds > 0
        ? _position.inMilliseconds / _duration.inMilliseconds
        : 0.0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: AppTokens.danger.withOpacity(0.35)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                Icons.fiber_manual_record,
                color: AppTokens.danger,
                size: 12,
              ),
              const SizedBox(width: 6),
              Text(
                'Your Recording',
                style: TextStyle(
                  color: AppTokens.textPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
              const Spacer(),
              Text(
                _fmt(_duration),
                style: TextStyle(color: AppTokens.textMuted, fontSize: 11),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress.clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: AppTokens.border,
              valueColor: AlwaysStoppedAnimation<Color>(AppTokens.danger),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                _fmt(_position),
                style: TextStyle(color: AppTokens.textMuted, fontSize: 10),
              ),
              const Spacer(),
              Text(
                _fmt(_duration),
                style: TextStyle(color: AppTokens.textMuted, fontSize: 10),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: () => _player.seek(
                  Duration(seconds: math.max(0, _position.inSeconds - 5)),
                ),
                icon: Icon(
                  Icons.replay_5_rounded,
                  color: AppTokens.textSecondary,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              GestureDetector(
                onTap: () => _playing ? _player.pause() : _player.play(),
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppTokens.danger,
                    boxShadow: [
                      BoxShadow(
                        color: AppTokens.danger.withOpacity(0.35),
                        blurRadius: 12,
                      ),
                    ],
                  ),
                  child: Icon(
                    _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 28,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              IconButton(
                onPressed: () => _player.seek(
                  Duration(
                    seconds: math.min(
                      _duration.inSeconds,
                      _position.inSeconds + 5,
                    ),
                  ),
                ),
                icon: Icon(
                  Icons.forward_5_rounded,
                  color: AppTokens.textSecondary,
                  size: 22,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─── SCORE PICKER ────────────────────────────────────────────────────────────

class _ScorePicker extends StatelessWidget {
  final int? currentScore;
  final ValueChanged<int> onScore;
  const _ScorePicker({required this.currentScore, required this.onScore});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: AppTokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.star_rounded, color: AppTokens.gold, size: 16),
              const SizedBox(width: 6),
              Text(
                'Rate Your Answer',
                style: TextStyle(
                  color: AppTokens.textPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
              const Spacer(),
              if (currentScore != null)
                Text(
                  '${currentScore}/10',
                  style: TextStyle(
                    color: AppTokens.gold,
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Listen to your recording, then tap a score',
            style: TextStyle(color: AppTokens.textMuted, fontSize: 11),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: List.generate(11, (i) {
              final selected = currentScore == i;
              final color = i >= 8
                  ? AppTokens.teal
                  : i >= 5
                  ? AppTokens.gold
                  : AppTokens.danger;
              return GestureDetector(
                onTap: () => onScore(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: selected ? color : color.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                    border: Border.all(
                      color: selected ? color : color.withOpacity(0.3),
                      width: selected ? 2 : 1,
                    ),
                    boxShadow: selected
                        ? [
                            BoxShadow(
                              color: color.withOpacity(0.3),
                              blurRadius: 8,
                            ),
                          ]
                        : [],
                  ),
                  child: Center(
                    child: Text(
                      '$i',
                      style: TextStyle(
                        color: selected ? Colors.white : color,
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Poor',
                style: TextStyle(color: AppTokens.danger, fontSize: 10),
              ),
              Text(
                'Fair',
                style: TextStyle(color: AppTokens.gold, fontSize: 10),
              ),
              Text(
                'Excellent',
                style: TextStyle(color: AppTokens.teal, fontSize: 10),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─── RESULT SCREEN ────────────────────────────────────────────────────────────

class ResultScreen extends StatefulWidget {
  final List<RecordedQuestion> recordings;
  const ResultScreen({super.key, required this.recordings});
  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen>
    with SingleTickerProviderStateMixin {
  late double _gseScore;
  late AnimationController _enterCtrl;
  late Animation<double> _fadeIn;

  @override
  void initState() {
    super.initState();
    _enterCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _fadeIn = CurvedAnimation(parent: _enterCtrl, curve: Curves.easeOut);
    _gseScore = _computeGse();
    _VersantStorage.saveResult(widget.recordings, _gseScore);
    _enterCtrl.forward();
  }

  @override
  void dispose() {
    _enterCtrl.dispose();
    super.dispose();
  }

  double _computeGse() {
    if (widget.recordings.isEmpty) return 20;
    final total = widget.recordings.fold<int>(
      0,
      (sum, r) => sum + (r.selfScore ?? 0),
    );
    return 20 + (total / widget.recordings.length / 10) * 60;
  }

  Map<ExamSection, List<RecordedQuestion>> get _bySectionMap {
    final map = <ExamSection, List<RecordedQuestion>>{};
    for (final r in widget.recordings) {
      map.putIfAbsent(r.section, () => []).add(r);
    }
    return map;
  }

  String get _proficiencyLabel {
    if (_gseScore >= 66) return 'Advanced (B2–C1)';
    if (_gseScore >= 51) return 'Upper-Intermediate (B1–B2)';
    if (_gseScore >= 36) return 'Intermediate (A2–B1)';
    return 'Elementary (A1–A2)';
  }

  Color get _proficiencyColor {
    if (_gseScore >= 66) return AppTokens.teal;
    if (_gseScore >= 51) return AppTokens.accent;
    if (_gseScore >= 36) return AppTokens.gold;
    return AppTokens.danger;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text(
          'Your Results',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
      body: FadeTransition(
        opacity: _fadeIn,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 48),
          child: Column(
            children: [
              _scoreHero(),
              const SizedBox(height: 24),
              _sectionBreakdown(),
              const SizedBox(height: 24),
              _questionSheet(),
              const SizedBox(height: 32),
              _retakeButton(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scoreHero() {
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_proficiencyColor.withOpacity(0.15), AppTokens.bgCard],
        ),
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: _proficiencyColor.withOpacity(0.35)),
        boxShadow: [
          BoxShadow(color: _proficiencyColor.withOpacity(0.1), blurRadius: 32),
        ],
      ),
      child: Column(
        children: [
          Text(
            _gseScore.toStringAsFixed(0),
            style: TextStyle(
              color: _proficiencyColor,
              fontSize: 72,
              fontWeight: FontWeight.w900,
              height: 1,
            ),
          ),
          Text(
            '/ 80  GSE Score',
            style: TextStyle(color: AppTokens.textMuted, fontSize: 13),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            decoration: BoxDecoration(
              color: _proficiencyColor.withOpacity(0.12),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _proficiencyColor.withOpacity(0.35)),
            ),
            child: Text(
              _proficiencyLabel,
              style: TextStyle(
                color: _proficiencyColor,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(height: 20),
          _GseBar(score: _gseScore, color: _proficiencyColor),
        ],
      ),
    );
  }

  Widget _sectionBreakdown() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: AppTokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Section Scores',
            style: TextStyle(
              color: AppTokens.textPrimary,
              fontWeight: FontWeight.w700,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 16),
          ..._bySectionMap.entries.map((entry) {
            final avg =
                entry.value.fold<int>(0, (s, r) => s + (r.selfScore ?? 0)) /
                entry.value.length;
            final color = avg >= 7
                ? AppTokens.teal
                : avg >= 4
                ? AppTokens.gold
                : AppTokens.danger;
            return Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(entry.key.icon),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          entry.key.name,
                          style: TextStyle(
                            color: AppTokens.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      Text(
                        avg.toStringAsFixed(1),
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        ' / 10',
                        style: TextStyle(
                          color: AppTokens.textMuted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: avg / 10,
                      minHeight: 6,
                      backgroundColor: AppTokens.border,
                      valueColor: AlwaysStoppedAnimation<Color>(color),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _questionSheet() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: AppTokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.description_outlined,
                color: AppTokens.accent,
                size: 16,
              ),
              const SizedBox(width: 8),
              Text(
                'Answer Sheet',
                style: TextStyle(
                  color: AppTokens.textPrimary,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Full question-by-question breakdown',
            style: TextStyle(color: AppTokens.textMuted, fontSize: 11),
          ),
          const SizedBox(height: 16),
          ...widget.recordings.asMap().entries.map((entry) {
            final i = entry.key;
            final rec = entry.value;
            final score = rec.selfScore ?? 0;
            final color = score >= 7
                ? AppTokens.teal
                : score >= 4
                ? AppTokens.gold
                : AppTokens.danger;

            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTokens.bgElevated,
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                border: Border.all(color: color.withOpacity(0.2)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color.withOpacity(0.12),
                      border: Border.all(color: color.withOpacity(0.4)),
                    ),
                    child: Center(
                      child: Text(
                        '$score',
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              rec.section.icon,
                              style: const TextStyle(fontSize: 12),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${rec.section.name} · Q${i + 1}',
                              style: TextStyle(
                                color: AppTokens.textMuted,
                                fontSize: 10,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          rec.question,
                          style: TextStyle(
                            color: AppTokens.textSecondary,
                            fontSize: 12,
                            height: 1.4,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _retakeButton() {
    return SizedBox(
      width: double.infinity,
      height: 54,
      child: ElevatedButton.icon(
        onPressed: () => Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const HomeScreen()),
          (_) => false,
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTokens.teal,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTokens.radiusLg),
          ),
        ),
        icon: const Icon(Icons.refresh_rounded, size: 18),
        label: const Text(
          'Retake Exam',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

// ─── SHARED SUB-WIDGETS ───────────────────────────────────────────────────────

class _CircularCountdown extends StatelessWidget {
  final int secondsLeft;
  final int totalSeconds;
  const _CircularCountdown({
    required this.secondsLeft,
    required this.totalSeconds,
  });

  @override
  Widget build(BuildContext context) {
    final progress = totalSeconds > 0 ? secondsLeft / totalSeconds : 0.0;
    final color = progress > 0.5
        ? AppTokens.teal
        : progress > 0.25
        ? AppTokens.gold
        : AppTokens.danger;
    return SizedBox(
      width: 110,
      height: 110,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox.expand(
            child: CustomPaint(
              painter: _ArcPainter(progress: progress, color: color),
            ),
          ),
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '$secondsLeft',
                style: TextStyle(
                  color: color,
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                'sec',
                style: TextStyle(color: AppTokens.textMuted, fontSize: 11),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ArcPainter extends CustomPainter {
  final double progress;
  final Color color;
  _ArcPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 6;
    const stroke = 6.0;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = AppTokens.border,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_ArcPainter old) =>
      old.progress != progress || old.color != color;
}

class _SentenceBuildCard extends StatelessWidget {
  final String prompt;
  const _SentenceBuildCard({required this.prompt});

  @override
  Widget build(BuildContext context) {
    final parts = prompt.split('|').map((s) => s.trim()).toList();
    return Column(
      children: [
        Text(
          'Arrange and speak as one sentence:',
          style: TextStyle(color: AppTokens.textMuted, fontSize: 12),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: parts.asMap().entries.map((e) {
            final colors = [AppTokens.teal, AppTokens.accent, AppTokens.gold];
            final color = colors[e.key % colors.length];
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: color.withOpacity(0.12),
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                border: Border.all(color: color.withOpacity(0.4)),
              ),
              child: Text(
                e.value,
                style: TextStyle(
                  color: color,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }
}

class _GseBar extends StatelessWidget {
  final double score;
  final Color color;
  const _GseBar({required this.score, required this.color});

  @override
  Widget build(BuildContext context) {
    final pct = ((score - 20) / 60).clamp(0.0, 1.0);
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '20',
              style: TextStyle(color: AppTokens.textMuted, fontSize: 10),
            ),
            Text(
              '40',
              style: TextStyle(color: AppTokens.textMuted, fontSize: 10),
            ),
            Text(
              '60',
              style: TextStyle(color: AppTokens.textMuted, fontSize: 10),
            ),
            Text(
              '80',
              style: TextStyle(color: AppTokens.textMuted, fontSize: 10),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: pct,
            minHeight: 12,
            backgroundColor: AppTokens.border,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}
