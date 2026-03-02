import 'package:flutter/material.dart';
import 'dart:math';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'conversation_screen.dart';
import 'dictionary_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  runApp(const PhraseTrainerApp());
}

// ── Configuration ─────────────────────────────────────────────────────────
class AppConfig {
  static String baseUrl = 'http://192.168.1.10:8080';
}

const String kModelName = 'gemini-pro';
String get kBaseUrl => AppConfig.baseUrl;

// ── Enums ─────────────────────────────────────────────────────────────────
enum ExerciseType { read, fillBlank, scramble, firstLetters, recall }

extension ExerciseTypeLabel on ExerciseType {
  String get label {
    switch (this) {
      case ExerciseType.read:
        return 'Read It';
      case ExerciseType.fillBlank:
        return 'Fill the Blank';
      case ExerciseType.scramble:
        return 'Scramble';
      case ExerciseType.firstLetters:
        return 'First Letters';
      case ExerciseType.recall:
        return 'Recall';
    }
  }

  IconData get icon {
    switch (this) {
      case ExerciseType.read:
        return Icons.menu_book_rounded;
      case ExerciseType.fillBlank:
        return Icons.edit_note;
      case ExerciseType.scramble:
        return Icons.shuffle;
      case ExerciseType.firstLetters:
        return Icons.sort_by_alpha;
      case ExerciseType.recall:
        return Icons.psychology;
    }
  }
}

// ── AI Service ────────────────────────────────────────────────────────────
class AiService {
  static bool _serverAvailable = true;

  static Future<(bool, String)> mark({
    required String exerciseType,
    required String correct,
    required String userAnswer,
    String context = '',
  }) async {
    if (_serverAvailable) {
      try {
        final result = await _markViaServer(
          exerciseType,
          correct,
          userAnswer,
          context,
        );
        return result;
      } catch (e) {
        debugPrint('AI server unreachable: $e');
        _serverAvailable = false;
      }
    }
    return _markLocally(correct, userAnswer);
  }

  static Future<(int, String)> scorePhrase({
    required String originalPhrase,
    required String userAttempt,
  }) async {
    if (_serverAvailable) {
      try {
        return await _scorePhraseViaServer(originalPhrase, userAttempt);
      } catch (e) {
        debugPrint('AI server unreachable during scoring: $e');
        _serverAvailable = false;
      }
    }
    return _scorePhraseLocally(originalPhrase, userAttempt);
  }

  static Future<(int, String)> _scorePhraseViaServer(
    String originalPhrase,
    String userAttempt,
  ) async {
    // Preprocess both in Dart before sending
    String normalize(String s) => s.toLowerCase().replaceAll(
      RegExp(r'[^\p{L}\p{N}\s]', unicode: true),
      '',
    );

    final normalizedPhrase = normalize(originalPhrase);
    final normalizedAttempt = normalize(userAttempt);

    final prompt =
        'You are a language trainer grading a student\'s recall of a full phrase.\n\n'
        'Original phrase (already cleaned — lowercased, no punctuation):\n$normalizedPhrase\n\n'
        'Student\'s attempt (already cleaned — lowercased, no punctuation):\n$normalizedAttempt\n\n'
        'Both have already been normalized. Do NOT penalize capitalization or punctuation under any circumstances.\n\n'
        'Grade the student\'s attempt on a scale of 0–10 based on:\n'
        '- Completeness: did they include all the content?\n'
        '- Accuracy: are words and sentence structure correct?\n'
        '- Order: is the information in the right sequence?\n\n'
        'Respond ONLY in this exact format (no extra text):\n'
        'SCORE: [number 0-10]\n'
        'FEEDBACK: [2-3 sentences in English explaining what was good and what was missing or wrong]';

    final url = Uri.parse(
      '${AppConfig.baseUrl}/v1beta/models/$kModelName:generateContent',
    );
    final body = jsonEncode({
      'contents': [
        {
          'parts': [
            {'text': prompt},
          ],
        },
      ],
    });
    final response = await http
        .post(
          url,
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 90));
    if (response.statusCode != 200)
      throw Exception('HTTP ${response.statusCode}');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final text = _extractText(data);
    if (text.isEmpty) throw Exception('Empty response from server');
    _serverAvailable = true;
    return _parseScore(text);
  }

  static (int, String) _scorePhraseLocally(
    String originalPhrase,
    String userAttempt,
  ) {
    String norm(String s) => s
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'[.,!?;:]'), '')
        .replaceAll(RegExp(r' +'), ' ');
    final origWords = norm(originalPhrase).split(' ');
    final userWords = norm(userAttempt).split(' ');
    int matches = 0;
    for (final w in userWords) {
      if (origWords.contains(w)) matches++;
    }
    final ratio = origWords.isEmpty ? 0.0 : matches / origWords.length;
    final score = (ratio * 10).round().clamp(0, 10);
    return (
      score,
      'Score calculated locally (server offline). You matched approximately ${(ratio * 100).round()}% of the words.',
    );
  }

  static (int, String) _parseScore(String response) {
    int score = 0;
    String feedback = 'No feedback available.';
    final scoreMatch = RegExp(r'SCORE:\s*(\d+)').firstMatch(response);
    if (scoreMatch != null) {
      score = int.tryParse(scoreMatch.group(1) ?? '0') ?? 0;
      score = score.clamp(0, 10);
    }
    final lower = response.toLowerCase();
    if (lower.contains('feedback:')) {
      final idx = lower.indexOf('feedback:') + 'feedback:'.length;
      feedback = response.substring(idx).trim().replaceAll('\n', ' ').trim();
    }
    return (score, feedback);
  }

  static Future<(bool, String)> _markViaServer(
    String exerciseType,
    String correct,
    String userAnswer, [
    String context = '',
  ]) async {
    final contextLine = context.isNotEmpty ? '\nContext: $context\n' : '';
    // Preprocess both answers in Dart before sending to AI
    String normalize(String s) => s.toLowerCase().replaceAll(
      RegExp(r'[^\p{L}\p{N}\s]', unicode: true),
      '',
    );

    final normalizedCorrect = normalize(correct);
    final normalizedUserAnswer = normalize(userAnswer);

    final prompt =
        'You are a strict but fair language trainer marking an exercise.\n\n'
        'Exercise type: $exerciseType\n'
        'Correct answer (already cleaned): $normalizedCorrect\n'
        'Student answer (already cleaned): $normalizedUserAnswer$contextLine\n\n'
        'Both answers have already been lowercased and had all punctuation removed. '
        'Compare them as-is — do NOT penalize capitalization or punctuation under any circumstances.\n\n'
        'Rules for marking:\n'
        '- For fill_blank: check ONLY the missing words — spelling must be correct, order must match\n'
        '- For scramble: all words must be present and in the correct order — spelling must be correct\n'
        '- For recall: all key words must be present and correctly spelled\n'
        '- For first_letters: full sentence must be reconstructed correctly with correct spelling\n'
        '- Do NOT accept spelling mistakes on content words\n\n'
        'Respond with ONLY this format (no extra text):\n'
        'RESULT: CORRECT\n'
        'FEEDBACK: [one short encouraging line in english]\n\n'
        'or\n\n'
        'RESULT: WRONG\n'
        'FEEDBACK: [one short line naming exactly what was wrong — wrong word, spelling error, or missing word in english]';

    final url = Uri.parse(
      '${AppConfig.baseUrl}/v1beta/models/$kModelName:generateContent',
    );
    final body = jsonEncode({
      'contents': [
        {
          'parts': [
            {'text': prompt},
          ],
        },
      ],
    });
    final response = await http
        .post(
          url,
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 90));
    if (response.statusCode != 200)
      throw Exception('HTTP ${response.statusCode}');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final text = _extractText(data);
    if (text.isEmpty) throw Exception('Empty response from server');
    _serverAvailable = true;
    return _parseResult(text);
  }

  static (bool, String) _markLocally(String correct, String userAnswer) {
    String norm(String s) => s
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'[.,!?;:]'), '')
        .replaceAll(RegExp(r' +'), ' ');
    final isCorrect = norm(userAnswer) == norm(correct);
    return (
      isCorrect,
      isCorrect
          ? '✓ Correct! (checked locally)'
          : 'Not quite — server offline, checked locally.',
    );
  }

  static String _extractText(Map<String, dynamic> data) {
    try {
      final candidates = data['candidates'] as List?;
      if (candidates != null && candidates.isNotEmpty) {
        final parts = candidates[0]['content']['parts'] as List?;
        if (parts != null) {
          return parts
              .whereType<Map>()
              .map((p) => p['text']?.toString() ?? '')
              .join()
              .trim();
        }
      }
    } catch (_) {}
    return '';
  }

  static (bool, String) _parseResult(String response) {
    final upper = response.toUpperCase();
    final isCorrect = upper.contains('RESULT: CORRECT');
    String feedback = '';
    final lower = response.toLowerCase();
    if (lower.contains('feedback:')) {
      final idx = lower.indexOf('feedback:') + 'feedback:'.length;
      feedback = response.substring(idx).trim().replaceAll('\n', ' ').trim();
    }
    return (
      isCorrect,
      feedback.isEmpty
          ? (isCorrect ? 'Great job!' : 'Not quite right.')
          : feedback,
    );
  }

  static Future<bool> checkServer() async {
    final url = Uri.parse('${AppConfig.baseUrl}/health');
    try {
      final resp = await http.get(url).timeout(const Duration(seconds: 5));
      _serverAvailable = resp.statusCode == 200;
    } catch (e) {
      _serverAvailable = false;
    }
    return _serverAvailable;
  }
}

// ── Sentence Utilities ────────────────────────────────────────────────────
List<String> splitIntoSentences(String phrase) {
  return phrase
      .trim()
      .split(RegExp(r'(?<=[.!?])\s+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
}

// ── App ───────────────────────────────────────────────────────────────────
class PhraseTrainerApp extends StatelessWidget {
  const PhraseTrainerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Phrase Trainer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF6C63FF),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
        fontFamily: 'Roboto',
      ),
      home: const HomeScreen(),
    );
  }
}

// ── Home Screen ───────────────────────────────────────────────────────────
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _phraseController = TextEditingController();
  static const _kPhraseKey = 'saved_phrase';
  bool _editing = false;
  bool? _serverOnline;

  @override
  void initState() {
    super.initState();
    _loadPhrase(); // ← added
    _checkServer();
  }

  // Add these two methods:
  Future<void> _loadPhrase() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_kPhraseKey);
    _phraseController.text = (saved != null && saved.isNotEmpty)
        ? saved
        : kDefaultPhrase;
    if (mounted) setState(() {});
  }

  Future<void> _savePhrase(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kPhraseKey, value);
  }

  Future<void> _checkServer() async {
    setState(() => _serverOnline = null);
    final ok = await AiService.checkServer();
    if (mounted) setState(() => _serverOnline = ok);
  }

  void _showEditUrlDialog() {
    final ctrl = TextEditingController(text: AppConfig.baseUrl);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Server URL'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'http://192.168.x.x:8080',
                filled: true,
                fillColor: Theme.of(
                  context,
                ).colorScheme.surfaceContainerHighest,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
              keyboardType: TextInputType.url,
            ),
            const SizedBox(height: 8),
            Text(
              'Common values:\n'
              '• Same WiFi: http://192.168.x.x:8080\n'
              '• Android emulator: http://10.0.2.2:8080\n'
              '• iOS simulator: http://localhost:8080',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final url = ctrl.text.trim();
              if (url.isNotEmpty) {
                AppConfig.baseUrl = url;
                Navigator.pop(ctx);
                _checkServer();
              }
            },
            child: const Text('Save & Test'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _phraseController.dispose();
    super.dispose();
  }

  void _startTraining() {
    final phrase = _phraseController.text.trim();
    if (phrase.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => TrainingScreen(phrase: phrase)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sentences = splitIntoSentences(_phraseController.text);

    return Scaffold(
      backgroundColor: cs.surface,
      body: Column(
        children: [
          Expanded(
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Icon(
                            Icons.psychology,
                            color: cs.primary,
                            size: 32,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Phrase Trainer',
                                style: TextStyle(
                                  fontSize: 26,
                                  fontWeight: FontWeight.bold,
                                  color: cs.onSurface,
                                ),
                              ),
                              Text(
                                'Memorize & master phrases',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        // ── Dictionary icon in header ──
                        IconButton(
                          icon: Icon(
                            Icons.menu_book_rounded,
                            color: cs.primary,
                            size: 26,
                          ),
                          tooltip: 'My Dictionary',
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const DictionaryScreen(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),

                    // Server status banner
                    Container(
                      decoration: BoxDecoration(
                        color: _serverOnline == null
                            ? Colors.grey.withOpacity(0.15)
                            : _serverOnline!
                            ? Colors.green.withOpacity(0.12)
                            : Colors.red.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _serverOnline == null
                              ? Colors.grey.withOpacity(0.3)
                              : _serverOnline!
                              ? Colors.green.withOpacity(0.4)
                              : Colors.red.withOpacity(0.4),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: _checkServer,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                child: Row(
                                  children: [
                                    if (_serverOnline == null)
                                      const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    else
                                      Icon(
                                        _serverOnline!
                                            ? Icons.wifi
                                            : Icons.wifi_off,
                                        size: 16,
                                        color: _serverOnline!
                                            ? Colors.green
                                            : Colors.red,
                                      ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _serverOnline == null
                                            ? 'Checking ${AppConfig.baseUrl} ...'
                                            : _serverOnline!
                                            ? '✓ Online — ${AppConfig.baseUrl}'
                                            : '✗ Unreachable — ${AppConfig.baseUrl}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: _serverOnline == null
                                              ? Colors.grey[400]
                                              : _serverOnline!
                                              ? Colors.green[300]
                                              : Colors.red[300],
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.edit, size: 16),
                            color: cs.onSurfaceVariant,
                            tooltip: 'Edit server URL',
                            onPressed: _showEditUrlDialog,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Phrase input
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Your phrase',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface,
                          ),
                        ),
                        IconButton(
                          icon: Icon(
                            _editing ? Icons.check : Icons.edit,
                            color: cs.primary,
                          ),
                          onPressed: () => setState(() => _editing = !_editing),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: _editing ? cs.primary : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      child: TextField(
                        controller: _phraseController,
                        enabled: _editing,
                        maxLines: 5,
                        style: TextStyle(color: cs.onSurface, fontSize: 15),
                        decoration: const InputDecoration(
                          contentPadding: EdgeInsets.all(16),
                          border: InputBorder.none,
                        ),
                        onChanged: (value) {
                          setState(() {});
                          _savePhrase(value);
                        },
                      ),
                    ),
                    const SizedBox(height: 16),

                    if (sentences.isNotEmpty) ...[
                      Text(
                        '${sentences.length} sentence(s) · 5 steps each (Read → Fill → Scramble → Letters → Recall)',
                        style: TextStyle(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: sentences
                            .asMap()
                            .entries
                            .map(
                              (e) => Chip(
                                label: Text(
                                  '${e.key + 1}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onPrimaryContainer,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                backgroundColor: cs.primaryContainer,
                                side: BorderSide.none,
                              ),
                            )
                            .toList(),
                      ),
                    ],
                    const SizedBox(height: 24),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: ExerciseType.values
                          .map((t) => _ExerciseChip(type: t))
                          .toList(),
                    ),
                    const SizedBox(height: 24),

                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: sentences.isEmpty ? null : _startTraining,
                        icon: const Icon(Icons.play_arrow_rounded, size: 24),
                        label: const Text(
                          'Start Training',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: sentences.isEmpty
                            ? null
                            : () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => FinalExamScreen(
                                      phrase: _phraseController.text.trim(),
                                    ),
                                  ),
                                );
                              },
                        icon: const Icon(Icons.emoji_events_rounded, size: 22),
                        label: const Text(
                          'Final Exam',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          side: BorderSide(color: cs.primary, width: 2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ConversationSetupScreen(
                                initialPhrase: _phraseController.text.trim(),
                              ),
                            ),
                          );
                        },
                        icon: const Icon(Icons.forum_rounded, size: 22),
                        label: const Text(
                          'Conversation Practice',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          side: BorderSide(color: cs.tertiary, width: 2),
                          foregroundColor: cs.tertiary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // ── Dictionary button ──
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const DictionaryScreen(),
                          ),
                        ),
                        icon: const Icon(Icons.menu_book_rounded, size: 22),
                        label: const Text(
                          'My Dictionary',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          side: BorderSide(
                            color: Colors.amber.shade600,
                            width: 2,
                          ),
                          foregroundColor: Colors.amber.shade600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExerciseChip extends StatelessWidget {
  final ExerciseType type;
  const _ExerciseChip({required this.type});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: cs.secondaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(type.icon, size: 20, color: cs.secondary),
        ),
        const SizedBox(height: 4),
        Text(
          type.label.split(' ').first,
          style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
        ),
      ],
    );
  }
}

// ── Final Exam Screen ─────────────────────────────────────────────────────
class FinalExamScreen extends StatefulWidget {
  final String phrase;
  const FinalExamScreen({super.key, required this.phrase});
  @override
  State<FinalExamScreen> createState() => _FinalExamScreenState();
}

class _FinalExamScreenState extends State<FinalExamScreen> {
  final _controller = TextEditingController();
  bool _loading = false;
  int? _score;
  String _feedback = '';
  bool _submitted = false;
  bool _showOriginal = false;

  Future<void> _submit() async {
    final attempt = _controller.text.trim();
    if (attempt.isEmpty) return;
    setState(() {
      _loading = true;
      _submitted = true;
    });
    final (score, feedback) = await AiService.scorePhrase(
      originalPhrase: widget.phrase,
      userAttempt: attempt,
    );
    setState(() {
      _loading = false;
      _score = score;
      _feedback = feedback;
    });
  }

  void _retry() {
    setState(() {
      _controller.clear();
      _score = null;
      _feedback = '';
      _submitted = false;
      _showOriginal = false;
    });
  }

  Color _scoreColor(int s) {
    if (s >= 8) return Colors.green;
    if (s >= 5) return Colors.orange;
    return Colors.red;
  }

  String _scoreEmoji(int s) {
    if (s == 10) return '🏆';
    if (s >= 8) return '🌟';
    if (s >= 6) return '👍';
    if (s >= 4) return '📈';
    return '💪';
  }

  String _scoreLabel(int s) {
    if (s == 10) return 'Perfect recall!';
    if (s >= 8) return 'Excellent!';
    if (s >= 6) return 'Good effort!';
    if (s >= 4) return 'Keep practising!';
    return 'More practice needed';
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Row(
          children: [
            Icon(Icons.emoji_events_rounded, color: cs.primary, size: 22),
            const SizedBox(width: 8),
            const Text(
              'Final Exam',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.menu_book_rounded, color: cs.primary),
            tooltip: 'My Dictionary',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const DictionaryScreen()),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: cs.tertiaryContainer.withOpacity(0.4),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: cs.tertiary.withOpacity(0.4),
                        width: 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.info_outline,
                              color: cs.tertiary,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'How it works',
                              style: TextStyle(
                                color: cs.tertiary,
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Type out the entire phrase from memory as accurately as you can. '
                          'AI will grade your attempt out of 10 based on completeness, accuracy, and word order.',
                          style: TextStyle(
                            color: cs.onSurface.withOpacity(0.8),
                            fontSize: 13,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  Row(
                    children: [
                      Icon(
                        Icons.edit_note,
                        color: cs.onSurfaceVariant,
                        size: 16,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${widget.phrase.split(' ').length} words total',
                        style: TextStyle(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      if (!_submitted)
                        GestureDetector(
                          onTap: () =>
                              setState(() => _showOriginal = !_showOriginal),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _showOriginal
                                      ? Icons.visibility_off
                                      : Icons.visibility,
                                  size: 14,
                                  color: cs.primary,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  _showOriginal ? 'Hide phrase' : 'Peek',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.primary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),

                  if (_showOriginal) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: cs.primary.withOpacity(0.4),
                          width: 1,
                        ),
                      ),
                      // ── Tappable words in peek view ──
                      child: TappableWordText(
                        text: widget.phrase,
                        style: TextStyle(
                          color: cs.onSurface,
                          fontSize: 14,
                          height: 1.6,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),

                  if (!_submitted) ...[
                    TextField(
                      controller: _controller,
                      autofocus: true,
                      maxLines: 8,
                      style: TextStyle(color: cs.onSurface, fontSize: 15),
                      decoration: InputDecoration(
                        hintText: 'Type the entire phrase from memory...',
                        hintStyle: TextStyle(color: cs.onSurfaceVariant),
                        filled: true,
                        fillColor: cs.surfaceContainerHighest,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: cs.primary, width: 2),
                        ),
                        contentPadding: const EdgeInsets.all(16),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _submit,
                        icon: const Icon(Icons.send_rounded, size: 20),
                        label: const Text(
                          'Submit for Grading',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],

                  if (_submitted) ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Your attempt:',
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _controller.text.trim(),
                            style: TextStyle(
                              color: cs.onSurface,
                              fontSize: 14,
                              height: 1.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    if (_loading)
                      Center(
                        child: Column(
                          children: [
                            const CircularProgressIndicator(),
                            const SizedBox(height: 12),
                            Text(
                              'Grading your answer...',
                              style: TextStyle(
                                color: cs.onSurfaceVariant,
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ),
                      )
                    else if (_score != null) ...[
                      Container(
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          color: _scoreColor(_score!).withOpacity(0.12),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: _scoreColor(_score!).withOpacity(0.5),
                            width: 2,
                          ),
                        ),
                        child: Column(
                          children: [
                            Text(
                              _scoreEmoji(_score!),
                              style: const TextStyle(fontSize: 52),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              _scoreLabel(_score!),
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: _scoreColor(_score!),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Text(
                                  '$_score',
                                  style: TextStyle(
                                    fontSize: 64,
                                    fontWeight: FontWeight.w900,
                                    color: _scoreColor(_score!),
                                    height: 1,
                                  ),
                                ),
                                Text(
                                  ' / 10',
                                  style: TextStyle(
                                    fontSize: 26,
                                    color: cs.onSurfaceVariant,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: LinearProgressIndicator(
                                value: _score! / 10,
                                minHeight: 10,
                                backgroundColor: cs.surfaceContainerHighest,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  _scoreColor(_score!),
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: cs.surface.withOpacity(0.5),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                _feedback,
                                style: TextStyle(
                                  color: cs.onSurface,
                                  fontSize: 14,
                                  height: 1.5,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // ── Original phrase with tappable words ──
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  'Original phrase:',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Icon(
                                  Icons.touch_app,
                                  size: 11,
                                  color: cs.onSurfaceVariant.withOpacity(0.5),
                                ),
                                Text(
                                  ' long-press to translate',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: cs.onSurfaceVariant.withOpacity(0.5),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            TappableWordText(
                              text: widget.phrase,
                              style: TextStyle(
                                color: cs.onSurface,
                                fontSize: 14,
                                height: 1.6,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),

                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _retry,
                              icon: const Icon(Icons.replay_rounded, size: 18),
                              label: const Text('Try Again'),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.home_rounded, size: 18),
                              label: const Text('Home'),
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      _ConversationPracticeCard(phrase: widget.phrase),
                    ],
                  ],
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Training Screen ───────────────────────────────────────────────────────
class TrainingScreen extends StatefulWidget {
  final String phrase;
  const TrainingScreen({super.key, required this.phrase});
  @override
  State<TrainingScreen> createState() => _TrainingScreenState();
}

class _TrainingScreenState extends State<TrainingScreen> {
  late List<String> _sentences;
  late List<(ExerciseType, String)> _queue;
  int _currentIndex = 0;
  int _score = 0;
  int _total = 0;
  bool _sessionComplete = false;

  @override
  void initState() {
    super.initState();
    _sentences = splitIntoSentences(widget.phrase);
    _buildQueue();
  }

  static const _orderedTypes = [
    ExerciseType.read,
    ExerciseType.fillBlank,
    ExerciseType.scramble,
    ExerciseType.firstLetters,
    ExerciseType.recall,
  ];

  void _buildQueue() {
    _queue = [];
    for (final sentence in _sentences) {
      for (final t in _orderedTypes) {
        _queue.add((t, sentence));
      }
    }
  }

  void _onResult(bool correct, bool skipped) {
    setState(() {
      if (!skipped) {
        _score += correct ? 1 : 0;
        _total++;
        if (!correct) {
          final missed = _queue[_currentIndex];
          _queue.add(missed);
        }
      }
      if (_currentIndex < _queue.length - 1) {
        _currentIndex++;
      } else {
        _sessionComplete = true;
      }
    });
  }

  void _restart() {
    setState(() {
      _score = 0;
      _total = 0;
      _currentIndex = 0;
      _sessionComplete = false;
      _buildQueue();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_sessionComplete) {
      return _ResultScreen(
        score: _score,
        total: _total,
        phrase: widget.phrase,
        onRestart: _restart,
        onHome: () => Navigator.pop(context),
      );
    }

    final (type, sentence) = _queue[_currentIndex];
    final sentenceIndex = _sentences.indexOf(sentence);
    final progress = (_currentIndex + 1) / _queue.length;

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          'Sentence ${sentenceIndex + 1}/${_sentences.length}',
          style: const TextStyle(fontSize: 14),
        ),
        actions: [
          IconButton(
            icon: Icon(
              Icons.menu_book_rounded,
              color: Theme.of(context).colorScheme.primary,
            ),
            tooltip: 'My Dictionary',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const DictionaryScreen()),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(
                '$_score/$_total',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 8,
                backgroundColor: Theme.of(
                  context,
                ).colorScheme.surfaceContainerHighest,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${_currentIndex + 1} / ${_queue.length}',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  '${(progress * 100).round()}%',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ExerciseCard(
                key: ValueKey('$_currentIndex-$sentence-$type'),
                sentence: sentence,
                type: type,
                onResult: _onResult,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Exercise Card ─────────────────────────────────────────────────────────
class ExerciseCard extends StatefulWidget {
  final String sentence;
  final ExerciseType type;
  final void Function(bool correct, bool skipped) onResult;

  const ExerciseCard({
    super.key,
    required this.sentence,
    required this.type,
    required this.onResult,
  });
  @override
  State<ExerciseCard> createState() => _ExerciseCardState();
}

class _ExerciseCardState extends State<ExerciseCard> {
  final _controller = TextEditingController();
  bool _loading = false;
  bool? _correct;
  String _feedback = '';
  String _correctAnswer = '';
  String _submittedAnswer = '';
  bool _revealed = false;
  int _hintsRevealed = 0;

  List<String> _scrambleBank = [];
  List<String> _scrambleBuilt = [];

  late List<int> _blankIndices;
  late List<String> _words;
  late List<String> _scrambled;

  @override
  void initState() {
    super.initState();
    _words = widget.sentence.split(' ');
    _initExercise();
  }

  static const _functionWords = {
    'ich',
    'du',
    'er',
    'sie',
    'es',
    'wir',
    'ihr',
    'die',
    'der',
    'das',
    '.',
    ',',
    'den',
    'dem',
    'ein',
    'eine',
    'einen',
    'einem',
    'einer',
    'und',
    'oder',
    'aber',
    'mit',
    'in',
    'an',
    'auf',
    'bei',
    'von',
    'zu',
    'im',
    'am',
    'für',
    'ist',
    'bin',
    'sind',
    'war',
    'auch',
    'als',
    'wie',
    'so',
    'dass',
    'the',
    'a',
    'and',
    'or',
    'but',
    'on',
    'at',
    'to',
    'for',
    'of',
    'with',
    'is',
    'are',
    'was',
    'i',
    'you',
    'he',
    'she',
    'it',
    'we',
    'they',
    'that',
    'this',
    'be',
  };

  List<int> _contentWordIndices() {
    final indices = <int>[];
    for (int i = 0; i < _words.length; i++) {
      final w = _words[i].toLowerCase().replaceAll(RegExp(r'[.,!?;:]'), '');
      if (w.length > 3 && !_functionWords.contains(w)) indices.add(i);
    }
    if (indices.length < 2) return List.generate(_words.length, (i) => i);
    return indices;
  }

  void _initExercise() {
    final rng = Random();
    switch (widget.type) {
      case ExerciseType.fillBlank:
        final contentIdx = _contentWordIndices()..shuffle(rng);
        final numBlanks = _words.length < 5
            ? 1
            : _words.length < 10
            ? 2
            : 3;
        _blankIndices = contentIdx.take(numBlanks).toList()..sort();
        _correctAnswer = _blankIndices.map((i) => _words[i]).join(', ');
        break;
      case ExerciseType.scramble:
        _scrambled = List.from(_words)..shuffle(rng);
        int attempts = 0;
        while (_scrambled.join() == _words.join() && attempts < 10) {
          _scrambled.shuffle(rng);
          attempts++;
        }
        _scrambleBank = List.from(_scrambled);
        _scrambleBuilt = [];
        _correctAnswer = widget.sentence;
        break;
      case ExerciseType.firstLetters:
      case ExerciseType.recall:
      case ExerciseType.read:
        _correctAnswer = widget.sentence;
        break;
    }
  }

  String _hintWord(String word) {
    final clean = word.replaceAll(RegExp(r'[.,!?;:]$'), '');
    final suffix = word.substring(clean.length);
    final lower = clean.toLowerCase();
    if (clean.length <= 2 || _ExerciseCardState._functionWords.contains(lower))
      return word;
    return '${clean[0]}${'_' * (clean.length - 1)}$suffix';
  }

  Future<void> _submit() async {
    final answer = _controller.text.trim();
    if (answer.isEmpty) return;
    setState(() {
      _loading = true;
      _submittedAnswer = answer;
    });

    final context = widget.type == ExerciseType.fillBlank
        ? 'Full sentence: "${widget.sentence}" | Blanked words (expected answers): "$_correctAnswer"'
        : '';

    final (isCorrect, feedback) = await AiService.mark(
      exerciseType: widget.type.name,
      correct: _correctAnswer,
      userAnswer: answer,
      context: context,
    );

    setState(() {
      _loading = false;
      _correct = isCorrect;
      _feedback = feedback;
      _revealed = true;
    });
  }

  void _next() => widget.onResult(_correct ?? false, false);
  void _skip() => widget.onResult(false, true);

  void _retry() {
    setState(() {
      _controller.clear();
      _correct = null;
      _feedback = '';
      _revealed = false;
      _loading = false;
      _hintsRevealed = 0;
      if (widget.type == ExerciseType.scramble) {
        _scrambleBank = List.from(_scrambled);
        _scrambleBuilt = [];
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(widget.type.icon, color: cs.primary, size: 20),
                const SizedBox(width: 10),
                Text(
                  widget.type.label,
                  style: TextStyle(
                    color: cs.primary,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _prompt,
                  style: TextStyle(
                    fontSize: 13,
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 12),
                // ── Tappable words only on Read exercise (full sentence visible) ──
                widget.type == ExerciseType.read
                    ? TappableWordText(
                        text: widget.sentence,
                        style: TextStyle(
                          fontSize: 18,
                          color: cs.onSurface,
                          height: 1.6,
                        ),
                      )
                    : Text(
                        _displayText,
                        style: TextStyle(
                          fontSize: 18,
                          color: cs.onSurface,
                          height: 1.6,
                          fontFamily: 'monospace',
                        ),
                      ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          if (!_revealed) ...[
            if (widget.type == ExerciseType.read) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => widget.onResult(true, false),
                  icon: const Icon(Icons.check_rounded, size: 20),
                  label: const Text(
                    'Got it, next!',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ] else if (widget.type == ExerciseType.scramble) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: cs.primary.withOpacity(0.4),
                    width: 1.5,
                  ),
                ),
                child: _scrambleBuilt.isEmpty
                    ? Text(
                        'Tap words below to build the sentence...',
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 14,
                        ),
                      )
                    : Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: _scrambleBuilt
                            .asMap()
                            .entries
                            .map(
                              (e) => GestureDetector(
                                onTap: () => setState(() {
                                  _scrambleBank.add(
                                    _scrambleBuilt.removeAt(e.key),
                                  );
                                }),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cs.primary.withOpacity(0.2),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: cs.primary,
                                      width: 1,
                                    ),
                                  ),
                                  child: Text(
                                    e.value,
                                    style: TextStyle(
                                      color: cs.primary,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _scrambleBank
                    .asMap()
                    .entries
                    .map(
                      (e) => GestureDetector(
                        onTap: () => setState(() {
                          _scrambleBuilt.add(_scrambleBank.removeAt(e.key));
                        }),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: cs.secondaryContainer,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            e.value,
                            style: TextStyle(
                              color: cs.onSecondaryContainer,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: (_loading || _scrambleBuilt.isEmpty)
                          ? null
                          : () {
                              _controller.text = _scrambleBuilt.join(' ');
                              _submit();
                            },
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: _loading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text('Check', style: TextStyle(fontSize: 16)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    onPressed: _skip,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        vertical: 14,
                        horizontal: 16,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text('Skip'),
                  ),
                ],
              ),
            ] else if (widget.type == ExerciseType.recall) ...[
              TextField(
                controller: _controller,
                autofocus: true,
                maxLines: 3,
                style: TextStyle(color: cs.onSurface),
                decoration: InputDecoration(
                  hintText: 'Write the sentence from memory...',
                  hintStyle: TextStyle(color: cs.onSurfaceVariant),
                  filled: true,
                  fillColor: cs.surfaceContainerHighest,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: cs.primary, width: 2),
                  ),
                ),
                onSubmitted: (_) => _submit(),
              ),
              if (_hintsRevealed > 0) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: cs.tertiaryContainer.withOpacity(0.4),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _words.take(_hintsRevealed).join(' ') +
                        (_hintsRevealed < _words.length ? ' ...' : ''),
                    style: TextStyle(
                      color: cs.tertiary,
                      fontSize: 14,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: _loading ? null : _submit,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: _loading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text(
                              'Submit',
                              style: TextStyle(fontSize: 16),
                            ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (_hintsRevealed < _words.length)
                    OutlinedButton.icon(
                      onPressed: () => setState(() => _hintsRevealed += 2),
                      icon: const Icon(Icons.lightbulb_outline, size: 16),
                      label: const Text('Hint'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          vertical: 14,
                          horizontal: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        foregroundColor: cs.tertiary,
                        side: BorderSide(color: cs.tertiary.withOpacity(0.6)),
                      ),
                    ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _skip,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        vertical: 14,
                        horizontal: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text('Skip'),
                  ),
                ],
              ),
            ] else ...[
              TextField(
                controller: _controller,
                autofocus: true,
                maxLines: 1,
                style: TextStyle(color: cs.onSurface),
                decoration: InputDecoration(
                  hintText: _inputHint,
                  hintStyle: TextStyle(color: cs.onSurfaceVariant),
                  filled: true,
                  fillColor: cs.surfaceContainerHighest,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: cs.primary, width: 2),
                  ),
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: _loading ? null : _submit,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: _loading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text(
                              'Submit',
                              style: TextStyle(fontSize: 16),
                            ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    onPressed: _skip,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        vertical: 14,
                        horizontal: 16,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text('Skip'),
                  ),
                ],
              ),
            ],
          ],

          if (_revealed) ...[
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _correct == true
                    ? Colors.green.withOpacity(0.15)
                    : Colors.red.withOpacity(0.15),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _correct == true ? Colors.green : Colors.red,
                  width: 1.5,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        _correct == true ? Icons.check_circle : Icons.cancel,
                        color: _correct == true ? Colors.green : Colors.red,
                        size: 22,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _feedback,
                          style: TextStyle(
                            color: _correct == true
                                ? Colors.green[300]
                                : Colors.red[300],
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '📝 Your answer:',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _submittedAnswer,
                    style: TextStyle(
                      color: _correct == true
                          ? Colors.green[200]
                          : Colors.red[200],
                      fontSize: 14,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                  if (_correct == false) ...[
                    const SizedBox(height: 10),
                    Text(
                      '✏️ Correct answer:',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    // ── Tappable words in correct answer reveal ──
                    TappableWordText(
                      text: _correctAnswer,
                      style: TextStyle(
                        color: cs.onSurface,
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (_correct == false)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _retry,
                      icon: const Icon(Icons.replay, size: 18),
                      label: const Text('Retry'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                if (_correct == false) const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _next,
                    icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                    label: const Text('Next'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  String get _prompt {
    switch (widget.type) {
      case ExerciseType.read:
        return 'Study this sentence carefully — long-press any word to translate:';
      case ExerciseType.fillBlank:
        return 'Fill in the ${_blankIndices.length} missing word(s), separated by comma:';
      case ExerciseType.scramble:
        return 'Unscramble the words into the correct sentence:';
      case ExerciseType.firstLetters:
        return 'Reconstruct the sentence from first letters:';
      case ExerciseType.recall:
        return 'Write this sentence from memory (no hints!):';
    }
  }

  String get _displayText {
    switch (widget.type) {
      case ExerciseType.read:
        return widget.sentence;
      case ExerciseType.fillBlank:
        final display = List<String>.from(_words);
        for (final i in _blankIndices) {
          final clean = _words[i].replaceAll(RegExp(r'[.,!?;:]$'), '');
          final suffix = _words[i].substring(clean.length);
          display[i] = '_' * clean.length.clamp(3, 8) + suffix;
        }
        return display.join(' ');
      case ExerciseType.scramble:
        return _scrambled.join(' ');
      case ExerciseType.firstLetters:
        return widget.sentence.split(' ').map(_hintWord).join(' ');
      case ExerciseType.recall:
        return '🤔 Think carefully...';
    }
  }

  String get _inputHint {
    switch (widget.type) {
      case ExerciseType.read:
        return '';
      case ExerciseType.fillBlank:
        return 'word1, word2, ...';
      case ExerciseType.scramble:
      case ExerciseType.firstLetters:
      case ExerciseType.recall:
        return 'Type your answer...';
    }
  }
}

// ── Result Screen ─────────────────────────────────────────────────────────
class _ResultScreen extends StatelessWidget {
  final int score, total;
  final String phrase;
  final VoidCallback onRestart, onHome;

  const _ResultScreen({
    required this.score,
    required this.total,
    required this.phrase,
    required this.onRestart,
    required this.onHome,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pct = total > 0 ? (score / total * 100).round() : 0;
    final emoji = pct == 100
        ? '🌟'
        : pct >= 70
        ? '👍'
        : pct >= 40
        ? '📈'
        : '💪';
    final label = pct == 100
        ? 'Perfect!'
        : pct >= 70
        ? 'Good job!'
        : pct >= 40
        ? 'Getting there!'
        : 'Keep going!';

    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(emoji, style: const TextStyle(fontSize: 72)),
              const SizedBox(height: 16),
              Text(
                'Session Complete!',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              Text(label, style: TextStyle(fontSize: 18, color: cs.primary)),
              const SizedBox(height: 32),
              Container(
                width: 160,
                height: 160,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: cs.primaryContainer,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$pct%',
                        style: TextStyle(
                          fontSize: 42,
                          fontWeight: FontWeight.bold,
                          color: cs.primary,
                        ),
                      ),
                      Text(
                        '$score / $total',
                        style: TextStyle(
                          fontSize: 16,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: onRestart,
                  icon: const Icon(Icons.replay_rounded),
                  label: const Text(
                    'Train Again',
                    style: TextStyle(fontSize: 16),
                  ),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(
                      builder: (_) => FinalExamScreen(phrase: phrase),
                    ),
                  ),
                  icon: const Icon(Icons.emoji_events_rounded),
                  label: const Text(
                    'Take Final Exam',
                    style: TextStyle(fontSize: 16),
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    side: BorderSide(color: cs.primary, width: 2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: onHome,
                  icon: const Icon(Icons.home_rounded),
                  label: const Text('Home', style: TextStyle(fontSize: 16)),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Conversation Practice Card ────────────────────────────────────────────
class _ConversationPracticeCard extends StatefulWidget {
  final String phrase;
  const _ConversationPracticeCard({required this.phrase});
  @override
  State<_ConversationPracticeCard> createState() =>
      _ConversationPracticeCardState();
}

class _ConversationPracticeCardState extends State<_ConversationPracticeCard> {
  bool _loading = false;
  String? _error;

  Future<void> _generateAndStart() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final script = await ConversationAiService.generateScriptFromText(
        widget.phrase,
      );
      if (!mounted) return;
      final lines = parseScript(script);
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              ConversationChatScreen(script: script, scriptLines: lines),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not generate: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.tertiaryContainer.withOpacity(0.3),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.tertiary.withOpacity(0.4), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.forum_rounded, color: cs.tertiary, size: 20),
              const SizedBox(width: 8),
              Text(
                'Want to keep practicing?',
                style: TextStyle(
                  color: cs.tertiary,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Turn this text into a live conversation — the AI will generate a dialogue from your phrase and practice it with you.',
            style: TextStyle(
              color: cs.onSurface.withOpacity(0.75),
              fontSize: 13,
              height: 1.5,
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: const TextStyle(color: Colors.red, fontSize: 12),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _loading ? null : _generateAndStart,
              style: FilledButton.styleFrom(
                backgroundColor: cs.tertiary,
                foregroundColor: cs.onTertiary,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: _loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.auto_awesome_rounded, size: 18),
              label: Text(
                _loading
                    ? 'Generating conversation...'
                    : 'Practice as Conversation',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
