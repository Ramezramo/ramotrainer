import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'conversation_screen.dart';
import 'dictionary_service.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Entry point
// ─────────────────────────────────────────────────────────────────────────────

void main() => runApp(const PhraseTrainerApp());

// ─────────────────────────────────────────────────────────────────────────────
// Configuration
// ─────────────────────────────────────────────────────────────────────────────

class AppConfig {
  AppConfig._();
  static String baseUrl = 'http://192.168.1.10:8080';
  static const String modelName = 'gemini-pro';
}

// ─────────────────────────────────────────────────────────────────────────────
// Domain — ExerciseType
// ─────────────────────────────────────────────────────────────────────────────

enum ExerciseType { read, fillBlank, scramble, firstLetters, recall }

extension ExerciseTypeMeta on ExerciseType {
  String get label => const {
    ExerciseType.read: 'Read It',
    ExerciseType.fillBlank: 'Fill the Blank',
    ExerciseType.scramble: 'Scramble',
    ExerciseType.firstLetters: 'First Letters',
    ExerciseType.recall: 'Recall',
  }[this]!;

  IconData get icon => const {
    ExerciseType.read: Icons.menu_book_rounded,
    ExerciseType.fillBlank: Icons.edit_note,
    ExerciseType.scramble: Icons.shuffle,
    ExerciseType.firstLetters: Icons.sort_by_alpha,
    ExerciseType.recall: Icons.psychology,
  }[this]!;
}

// ─────────────────────────────────────────────────────────────────────────────
// Domain — TextEntry  (shared by both history and saved)
// ─────────────────────────────────────────────────────────────────────────────

class TextEntry {
  const TextEntry({
    required this.id,
    required this.text,
    required this.createdAt,
    this.label = '',
  });

  final String id;
  final String text;
  final DateTime createdAt;
  final String label; // optional user-defined label for saved texts

  TextEntry copyWith({String? text, String? label}) => TextEntry(
        id: id,
        text: text ?? this.text,
        createdAt: createdAt,
        label: label ?? this.label,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'createdAt': createdAt.toIso8601String(),
        'label': label,
      };

  factory TextEntry.fromJson(Map<String, dynamic> j) => TextEntry(
        id: j['id'] as String,
        text: j['text'] as String,
        createdAt: DateTime.parse(j['createdAt'] as String),
        label: (j['label'] as String?) ?? '',
      );

  factory TextEntry.create(String text, {String label = ''}) => TextEntry(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        text: text,
        createdAt: DateTime.now(),
        label: label,
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Service — Text History  (auto-saved every time user trains)
// ─────────────────────────────────────────────────────────────────────────────

/// Automatically records every phrase the user trains with.
/// Keeps the 50 most recent entries; duplicates (same text) are deduplicated
/// and moved to the top instead of being added again.
class TextHistoryService {
  TextHistoryService._();

  static const _kKey = 'text_history';
  static const _kMaxEntries = 50;

  static Future<List<TextEntry>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => TextEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Records [text]. If the same text already exists it is moved to the top.
  static Future<void> record(String text) async {
    if (text.trim().isEmpty) return;
    final entries = await load();
    // Remove duplicate
    entries.removeWhere((e) => e.text.trim() == text.trim());
    // Prepend
    entries.insert(0, TextEntry.create(text));
    // Trim to limit
    final trimmed = entries.take(_kMaxEntries).toList();
    await _persist(trimmed);
  }

  static Future<void> delete(String id) async {
    final entries = await load();
    entries.removeWhere((e) => e.id == id);
    await _persist(entries);
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kKey);
  }

  static Future<void> _persist(List<TextEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKey, jsonEncode(entries.map((e) => e.toJson()).toList()));
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Service — Saved Texts  (user-curated important texts)
// ─────────────────────────────────────────────────────────────────────────────

/// Stores texts the user explicitly saves as important.
/// Each entry can have an optional label.
class SavedTextsService {
  SavedTextsService._();

  static const _kKey = 'saved_texts';

  static Future<List<TextEntry>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => TextEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Returns true if [text] is already saved.
  static Future<bool> isSaved(String text) async {
    final entries = await load();
    return entries.any((e) => e.text.trim() == text.trim());
  }

  static Future<void> save(String text, {String label = ''}) async {
    if (text.trim().isEmpty) return;
    final entries = await load();
    if (entries.any((e) => e.text.trim() == text.trim())) return;
    entries.insert(0, TextEntry.create(text, label: label));
    await _persist(entries);
  }

  static Future<void> updateLabel(String id, String label) async {
    final entries = await load();
    final idx = entries.indexWhere((e) => e.id == id);
    if (idx == -1) return;
    entries[idx] = entries[idx].copyWith(label: label);
    await _persist(entries);
  }

  static Future<void> delete(String id) async {
    final entries = await load();
    entries.removeWhere((e) => e.id == id);
    await _persist(entries);
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kKey);
  }

  static Future<void> _persist(List<TextEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKey, jsonEncode(entries.map((e) => e.toJson()).toList()));
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Service layer — AI
// ─────────────────────────────────────────────────────────────────────────────

class AiService {
  AiService._();

  static bool _serverAvailable = true;

  static Uri get _generateUri => Uri.parse(
    '${AppConfig.baseUrl}/v1beta/models/${AppConfig.modelName}:generateContent',
  );

  static Future<bool> checkServer() async {
    try {
      final res = await http
          .get(Uri.parse('${AppConfig.baseUrl}/health'))
          .timeout(const Duration(seconds: 5));
      _serverAvailable = res.statusCode == 200;
    } catch (_) {
      _serverAvailable = false;
    }
    return _serverAvailable;
  }

  static Future<(bool correct, String feedback)> markAnswer({
    required String exerciseType,
    required String correctAnswer,
    required String userAnswer,
    String context = '',
  }) async {
    if (_serverAvailable) {
      try {
        return await _markViaServer(exerciseType, correctAnswer, userAnswer, context);
      } catch (e) {
        debugPrint('AI mark failed: $e');
        _serverAvailable = false;
      }
    }
    return _markLocally(correctAnswer, userAnswer);
  }

  static Future<(int score, String feedback)> scorePhrase({
    required String original,
    required String attempt,
  }) async {
    if (_serverAvailable) {
      try {
        return await _scorePhraseViaServer(original, attempt);
      } catch (e) {
        debugPrint('AI score failed: $e');
        _serverAvailable = false;
      }
    }
    return _scorePhraseLocally(original, attempt);
  }

  static Future<String> explainInArabic(String sentence) async {
    final prompt =
        'You are a language teacher. Explain the following sentence clearly '
        'to an Arabic-speaking student.\n\n'
        'Sentence: "$sentence"\n\n'
        'Please explain:\n'
        '1. The overall meaning of the sentence in Arabic\n'
        '2. Any difficult or important vocabulary words with their meanings\n'
        '3. Any useful grammar notes if relevant\n\n'
        'Reply entirely in Arabic, using simple and clear language.';

    final text = await _generate(prompt);
    return text.isEmpty ? 'لم يتمكن الذكاء الاصطناعي من توليد شرح.' : text;
  }

  // ── Private helpers ─────────────────────────────────────────────────────

  static String _normalize(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), '');

  static Future<String> _generate(String prompt) async {
    final body = jsonEncode({
      'contents': [
        {
          'parts': [
            {'text': prompt},
          ],
        },
      ],
    });

    final res = await http
        .post(
          _generateUri,
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 90));

    if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');

    final text = _extractText(jsonDecode(res.body) as Map<String, dynamic>);
    if (text.isEmpty) throw Exception('Empty AI response');

    _serverAvailable = true;
    return text;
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

  static Future<(bool, String)> _markViaServer(
    String exerciseType,
    String correct,
    String userAnswer,
    String context,
  ) async {
    final contextLine = context.isNotEmpty ? '\nContext: $context\n' : '';
    final prompt =
        'You are a strict but fair language trainer marking an exercise.\n\n'
        'Exercise type: $exerciseType\n'
        'Correct answer (already cleaned): ${_normalize(correct)}\n'
        'Student answer (already cleaned): ${_normalize(userAnswer)}$contextLine\n\n'
        'Both answers have been lowercased and stripped of punctuation. '
        'Do NOT penalize capitalization or punctuation.\n\n'
        'Rules:\n'
        '- fill_blank: check ONLY the missing words; spelling and order must match\n'
        '- scramble: all words present and in correct order\n'
        '- recall: all key words present and correctly spelled\n'
        '- first_letters: full sentence reconstructed with correct spelling\n\n'
        'Respond ONLY in this exact format:\n'
        'RESULT: CORRECT\nFEEDBACK: [one short encouraging line]\n\n'
        'or\n\n'
        'RESULT: WRONG\nFEEDBACK: [one short line naming exactly what was wrong]';

    final text = await _generate(prompt);
    return _parseMarkResult(text);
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
          ? 'Correct! (checked locally)'
          : 'Not quite — server offline, checked locally.',
    );
  }

  static (bool, String) _parseMarkResult(String response) {
    final isCorrect = response.toUpperCase().contains('RESULT: CORRECT');
    final feedback = _parseLabelledField(response, 'feedback');
    return (
      isCorrect,
      feedback.isEmpty ? (isCorrect ? 'Great job!' : 'Not quite right.') : feedback,
    );
  }

  static Future<(int, String)> _scorePhraseViaServer(
    String original,
    String attempt,
  ) async {
    final prompt =
        'You are a language trainer grading a student\'s recall of a full phrase.\n\n'
        'Original phrase (cleaned):\n${_normalize(original)}\n\n'
        'Student\'s attempt (cleaned):\n${_normalize(attempt)}\n\n'
        'Do NOT penalize capitalization or punctuation.\n\n'
        'Grade 0-10 based on: completeness, accuracy, and word order.\n\n'
        'Respond ONLY in this exact format:\n'
        'SCORE: [0-10]\nFEEDBACK: [2-3 sentences explaining what was good and what was missing]';

    final text = await _generate(prompt);
    return _parseScoreResult(text);
  }

  static (int, String) _scorePhraseLocally(String original, String attempt) {
    String norm(String s) => s
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'[.,!?;:]'), '')
        .replaceAll(RegExp(r' +'), ' ');

    final origWords = norm(original).split(' ');
    final userWords = norm(attempt).split(' ');
    final matches = userWords.where(origWords.contains).length;
    final ratio = origWords.isEmpty ? 0.0 : matches / origWords.length;
    final score = (ratio * 10).round().clamp(0, 10);

    return (
      score,
      'Score calculated locally (server offline). '
          'You matched approximately ${(ratio * 100).round()}% of the words.',
    );
  }

  static (int, String) _parseScoreResult(String response) {
    final scoreMatch = RegExp(r'SCORE:\s*(\d+)').firstMatch(response);
    final score = int.tryParse(scoreMatch?.group(1) ?? '0') ?? 0;
    final feedback = _parseLabelledField(response, 'feedback');
    return (
      score.clamp(0, 10),
      feedback.isEmpty ? 'No feedback available.' : feedback,
    );
  }

  static String _parseLabelledField(String response, String label) {
    final lower = response.toLowerCase();
    final key = '$label:';
    if (!lower.contains(key)) return '';
    final idx = lower.indexOf(key) + key.length;
    return response.substring(idx).trim().replaceAll('\n', ' ').trim();
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Utilities
// ─────────────────────────────────────────────────────────────────────────────

List<String> splitIntoSentences(String text) => text
    .trim()
    .split(RegExp(r'(?<=[.!?])\s+'))
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty)
    .toList();

String _formatDate(DateTime dt) {
  final now = DateTime.now();
  final diff = now.difference(dt);
  if (diff.inSeconds < 60) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays == 1) return 'Yesterday';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${dt.day}/${dt.month}/${dt.year}';
}

// ─────────────────────────────────────────────────────────────────────────────
// App root
// ─────────────────────────────────────────────────────────────────────────────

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
      ),
      home: const HomeScreen(),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Home Screen
// ─────────────────────────────────────────────────────────────────────────────

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _kPhraseKey = 'saved_phrase';

  final _phraseController = TextEditingController();
  bool _editing = false;
  bool? _serverOnline;
  bool _isSaved = false; // whether current phrase is in saved texts

  // ── Lifecycle ────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _loadPhrase();
    _checkServer();
  }

  @override
  void dispose() {
    _phraseController.dispose();
    super.dispose();
  }

  // ── Data ─────────────────────────────────────────────────────────────────

  Future<void> _loadPhrase() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_kPhraseKey);
    if (mounted) {
      setState(() {
        _phraseController.text =
            (saved != null && saved.isNotEmpty) ? saved : kDefaultPhrase;
      });
    }
    await _refreshSavedState();
  }

  Future<void> _savePhrase(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kPhraseKey, value);
    await _refreshSavedState();
  }

  Future<void> _refreshSavedState() async {
    final saved = await SavedTextsService.isSaved(_phraseController.text);
    if (mounted) setState(() => _isSaved = saved);
  }

  Future<void> _checkServer() async {
    setState(() => _serverOnline = null);
    final ok = await AiService.checkServer();
    if (mounted) setState(() => _serverOnline = ok);
  }

  // ── Save / unsave current phrase ─────────────────────────────────────────

  Future<void> _toggleSaved() async {
    final text = _phraseController.text.trim();
    if (text.isEmpty) return;

    if (_isSaved) {
      // Unsave: find and delete by text match
      final entries = await SavedTextsService.load();
      for (final e in entries) {
        if (e.text.trim() == text) {
          await SavedTextsService.delete(e.id);
          break;
        }
      }
      if (mounted) {
        setState(() => _isSaved = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Removed from saved texts'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } else {
      // Show label dialog then save
      final label = await _askLabel();
      await SavedTextsService.save(text, label: label ?? '');
      if (mounted) {
        setState(() => _isSaved = true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Saved to important texts ⭐'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<String?> _askLabel() async {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add a label (optional)'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: 'e.g. "Business German", "Chapter 3"',
            filled: true,
            fillColor: Theme.of(ctx).colorScheme.surfaceContainerHighest,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
          ),
          onSubmitted: (_) => Navigator.pop(ctx, ctrl.text.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('Skip'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  // ── Navigation ───────────────────────────────────────────────────────────

  void _push(Widget screen) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => screen));

  void _startTraining() {
    final phrase = _phraseController.text.trim();
    if (phrase.isEmpty) return;
    // Record in history whenever training starts
    TextHistoryService.record(phrase);
    _push(TrainingScreen(phrase: phrase));
  }

  void _startFinalExam() {
    final phrase = _phraseController.text.trim();
    if (phrase.isEmpty) return;
    TextHistoryService.record(phrase);
    _push(FinalExamScreen(phrase: phrase));
  }

  void _openConversation() =>
      _push(ConversationSetupScreen(initialPhrase: _phraseController.text.trim()));

  void _openDictionary() => _push(const DictionaryScreen());

  void _openHistory() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TextHistoryScreen(
          onSelect: _loadFromEntry,
        ),
      ),
    );
  }

  void _openSavedTexts() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SavedTextsScreen(
          onSelect: _loadFromEntry,
        ),
      ),
    );
  }

  /// Called when a user picks a text from history or saved list.
  void _loadFromEntry(String text) {
    setState(() {
      _phraseController.text = text;
      _editing = false;
    });
    _savePhrase(text);
  }

  // ── Dialogs ──────────────────────────────────────────────────────────────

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
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                hintText: 'http://192.168.x.x:8080',
                filled: true,
                fillColor: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Common values:\n'
              '  Same WiFi:          http://192.168.x.x:8080\n'
              '  Android emulator: http://10.0.2.2:8080\n'
              '  iOS simulator:       http://localhost:8080',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(ctx).colorScheme.onSurfaceVariant,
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

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sentences = splitIntoSentences(_phraseController.text);
    final hasPhrase = sentences.isNotEmpty;

    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _HomeHeader(onDictionaryTap: _openDictionary),
              const SizedBox(height: 20),
              _ServerStatusBanner(
                serverOnline: _serverOnline,
                onTap: _checkServer,
                onEditUrl: _showEditUrlDialog,
              ),
              const SizedBox(height: 20),
              _PhraseEditor(
                controller: _phraseController,
                editing: _editing,
                isSaved: _isSaved,
                onToggleEdit: () => setState(() => _editing = !_editing),
                onToggleSaved: _toggleSaved,
                onChanged: (v) {
                  setState(() {});
                  _savePhrase(v);
                },
              ),
              const SizedBox(height: 16),
              if (hasPhrase) ...[
                _SentenceInfo(sentences: sentences),
                const SizedBox(height: 8),
                _SentenceChips(count: sentences.length),
              ],
              const SizedBox(height: 24),
              _ExerciseTypesRow(),
              const SizedBox(height: 24),
              _AppButton(
                label: 'Start Training',
                icon: Icons.play_arrow_rounded,
                onPressed: hasPhrase ? _startTraining : null,
                filled: true,
              ),
              const SizedBox(height: 12),
              _AppButton(
                label: 'Final Exam',
                icon: Icons.emoji_events_rounded,
                onPressed: hasPhrase ? _startFinalExam : null,
                borderColor: cs.primary,
              ),
              const SizedBox(height: 12),
              _AppButton(
                label: 'Conversation Practice',
                icon: Icons.forum_rounded,
                onPressed: _openConversation,
                borderColor: cs.tertiary,
                foregroundColor: cs.tertiary,
              ),
              const SizedBox(height: 20),
              // ── Storage section ──────────────────────────────────────────
              _SectionDivider(label: 'My Texts'),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _StorageButton(
                      label: 'History',
                      icon: Icons.history_rounded,
                      color: Colors.blueGrey,
                      onPressed: _openHistory,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _StorageButton(
                      label: 'Saved Texts',
                      icon: Icons.star_rounded,
                      color: Colors.amber.shade600,
                      onPressed: _openSavedTexts,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _AppButton(
                label: 'My Dictionary',
                icon: Icons.menu_book_rounded,
                onPressed: _openDictionary,
                borderColor: Colors.amber.shade600,
                foregroundColor: Colors.amber.shade600,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Text History Screen
// ─────────────────────────────────────────────────────────────────────────────

class TextHistoryScreen extends StatefulWidget {
  const TextHistoryScreen({super.key, required this.onSelect});
  final void Function(String text) onSelect;

  @override
  State<TextHistoryScreen> createState() => _TextHistoryScreenState();
}

class _TextHistoryScreenState extends State<TextHistoryScreen> {
  List<TextEntry> _entries = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entries = await TextHistoryService.load();
    if (mounted) setState(() { _entries = entries; _loading = false; });
  }

  Future<void> _delete(String id) async {
    await TextHistoryService.delete(id);
    setState(() => _entries.removeWhere((e) => e.id == id));
  }

  Future<void> _clearAll() async {
    final confirmed = await _confirmClear(context, 'Clear all history?');
    if (!confirmed) return;
    await TextHistoryService.clear();
    if (mounted) setState(() => _entries = []);
  }

  Future<void> _saveToImportant(TextEntry entry) async {
    final alreadySaved = await SavedTextsService.isSaved(entry.text);
    if (alreadySaved) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Already in saved texts')),
        );
      }
      return;
    }
    await SavedTextsService.save(entry.text);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Saved to important texts ⭐')),
      );
    }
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
            Icon(Icons.history_rounded, color: cs.primary, size: 22),
            const SizedBox(width: 8),
            const Text('History', style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        actions: [
          if (_entries.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_rounded),
              tooltip: 'Clear all',
              onPressed: _clearAll,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _entries.isEmpty
              ? _EmptyState(
                  icon: Icons.history_rounded,
                  title: 'No history yet',
                  subtitle: 'Phrases you train with will appear here automatically.',
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _entries.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    final entry = _entries[i];
                    return _TextEntryCard(
                      entry: entry,
                      accentColor: Colors.blueGrey,
                      onTap: () {
                        widget.onSelect(entry.text);
                        Navigator.pop(context);
                      },
                      onDelete: () => _delete(entry.id),
                      onStar: () => _saveToImportant(entry),
                      showStarAction: true,
                    );
                  },
                ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Saved Texts Screen
// ─────────────────────────────────────────────────────────────────────────────

class SavedTextsScreen extends StatefulWidget {
  const SavedTextsScreen({super.key, required this.onSelect});
  final void Function(String text) onSelect;

  @override
  State<SavedTextsScreen> createState() => _SavedTextsScreenState();
}

class _SavedTextsScreenState extends State<SavedTextsScreen> {
  List<TextEntry> _entries = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entries = await SavedTextsService.load();
    if (mounted) setState(() { _entries = entries; _loading = false; });
  }

  Future<void> _delete(String id) async {
    await SavedTextsService.delete(id);
    setState(() => _entries.removeWhere((e) => e.id == id));
  }

  Future<void> _clearAll() async {
    final confirmed = await _confirmClear(context, 'Remove all saved texts?');
    if (!confirmed) return;
    await SavedTextsService.clear();
    if (mounted) setState(() => _entries = []);
  }

  Future<void> _editLabel(TextEntry entry) async {
    final ctrl = TextEditingController(text: entry.label);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit label'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: 'Label for this text',
            filled: true,
            fillColor: Theme.of(ctx).colorScheme.surfaceContainerHighest,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
          ),
          onSubmitted: (_) => Navigator.pop(ctx, ctrl.text.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (result == null) return;
    await SavedTextsService.updateLabel(entry.id, result);
    final idx = _entries.indexWhere((e) => e.id == entry.id);
    if (idx != -1 && mounted) {
      setState(() => _entries[idx] = _entries[idx].copyWith(label: result));
    }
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
            Icon(Icons.star_rounded, color: Colors.amber.shade600, size: 22),
            const SizedBox(width: 8),
            const Text('Saved Texts', style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        actions: [
          if (_entries.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_rounded),
              tooltip: 'Clear all',
              onPressed: _clearAll,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _entries.isEmpty
              ? _EmptyState(
                  icon: Icons.star_outline_rounded,
                  title: 'No saved texts yet',
                  subtitle:
                      'Tap the ⭐ on the home screen or in history to save important phrases here.',
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _entries.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    final entry = _entries[i];
                    return _TextEntryCard(
                      entry: entry,
                      accentColor: Colors.amber.shade600,
                      onTap: () {
                        widget.onSelect(entry.text);
                        Navigator.pop(context);
                      },
                      onDelete: () => _delete(entry.id),
                      onEditLabel: () => _editLabel(entry),
                      showStarAction: false,
                    );
                  },
                ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared dialog helpers
// ─────────────────────────────────────────────────────────────────────────────

Future<bool> _confirmClear(BuildContext context, String message) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(message),
      content: const Text('This cannot be undone.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(backgroundColor: Colors.red),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  return result ?? false;
}

// ─────────────────────────────────────────────────────────────────────────────
// Home sub-widgets
// ─────────────────────────────────────────────────────────────────────────────

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({required this.onDictionaryTap});
  final VoidCallback onDictionaryTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: cs.primaryContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(Icons.psychology, color: cs.primary, size: 32),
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
                'Memorize and master phrases',
                style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
        IconButton(
          icon: Icon(Icons.menu_book_rounded, color: cs.primary, size: 26),
          tooltip: 'My Dictionary',
          onPressed: onDictionaryTap,
        ),
      ],
    );
  }
}

/// Phrase editor with an integrated star (save) button.
class _PhraseEditor extends StatelessWidget {
  const _PhraseEditor({
    required this.controller,
    required this.editing,
    required this.isSaved,
    required this.onToggleEdit,
    required this.onToggleSaved,
    required this.onChanged,
  });

  final TextEditingController controller;
  final bool editing;
  final bool isSaved;
  final VoidCallback onToggleEdit;
  final VoidCallback onToggleSaved;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        Row(
          children: [
            Text(
              'Your phrase',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
              ),
            ),
            const Spacer(),
            // Star button — save / unsave current phrase
            IconButton(
              icon: Icon(
                isSaved ? Icons.star_rounded : Icons.star_outline_rounded,
                color: isSaved ? Colors.amber.shade600 : cs.onSurfaceVariant,
              ),
              tooltip: isSaved ? 'Remove from saved' : 'Save as important',
              onPressed: onToggleSaved,
            ),
            IconButton(
              icon: Icon(
                editing ? Icons.check : Icons.edit,
                color: cs.primary,
              ),
              onPressed: onToggleEdit,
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
              color: editing ? cs.primary : Colors.transparent,
              width: 2,
            ),
          ),
          child: TextField(
            controller: controller,
            enabled: editing,
            maxLines: 5,
            style: TextStyle(color: cs.onSurface, fontSize: 15),
            decoration: const InputDecoration(
              contentPadding: EdgeInsets.all(16),
              border: InputBorder.none,
            ),
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

class _SentenceInfo extends StatelessWidget {
  const _SentenceInfo({required this.sentences});
  final List<String> sentences;

  @override
  Widget build(BuildContext context) {
    return Text(
      '${sentences.length} sentence(s) · 5 steps each'
      ' (Read → Fill → Scramble → Letters → Recall)',
      style: TextStyle(
        fontSize: 13,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class _SentenceChips extends StatelessWidget {
  const _SentenceChips({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: List.generate(
        count,
        (i) => Chip(
          label: Text(
            '${i + 1}',
            style: TextStyle(
              fontSize: 12,
              color: cs.onPrimaryContainer,
              fontWeight: FontWeight.bold,
            ),
          ),
          backgroundColor: cs.primaryContainer,
          side: BorderSide.none,
        ),
      ),
    );
  }
}

class _ExerciseTypesRow extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: ExerciseType.values.map((t) => _ExerciseTypeChip(type: t)).toList(),
    );
  }
}

class _SectionDivider extends StatelessWidget {
  const _SectionDivider({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(child: Divider(color: cs.outlineVariant)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cs.onSurfaceVariant,
              letterSpacing: 0.8,
            ),
          ),
        ),
        Expanded(child: Divider(color: cs.outlineVariant)),
      ],
    );
  }
}

/// Compact square button used in the "My Texts" row.
class _StorageButton extends StatelessWidget {
  const _StorageButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        side: BorderSide(color: color, width: 1.5),
        foregroundColor: color,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared widgets (used in history & saved screens)
// ─────────────────────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: cs.onSurfaceVariant.withOpacity(0.3)),
            const SizedBox(height: 16),
            Text(
              title,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

/// Card displayed in both the history and saved-texts lists.
class _TextEntryCard extends StatelessWidget {
  const _TextEntryCard({
    required this.entry,
    required this.accentColor,
    required this.onTap,
    required this.onDelete,
    this.onStar,
    this.onEditLabel,
    required this.showStarAction,
  });

  final TextEntry entry;
  final Color accentColor;
  final VoidCallback onTap;
  final VoidCallback onDelete;
  final VoidCallback? onStar;      // only in history
  final VoidCallback? onEditLabel; // only in saved
  final bool showStarAction;

  String get _preview {
    const maxLen = 100;
    final t = entry.text.trim().replaceAll('\n', ' ');
    return t.length > maxLen ? '${t.substring(0, maxLen)}…' : t;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Dismissible(
      key: Key(entry.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        decoration: BoxDecoration(
          color: Colors.red.withOpacity(0.8),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Icon(Icons.delete_outline_rounded, color: Colors.white, size: 24),
      ),
      onDismissed: (_) => onDelete(),
      child: Material(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Label row (if any)
                if (entry.label.isNotEmpty) ...[
                  Row(
                    children: [
                      Icon(Icons.label_outline_rounded,
                          size: 13, color: accentColor),
                      const SizedBox(width: 4),
                      Text(
                        entry.label,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: accentColor,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                ],
                // Preview text
                Text(
                  _preview,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 14,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 8),
                // Footer row
                Row(
                  children: [
                    Icon(Icons.access_time_rounded,
                        size: 12, color: cs.onSurfaceVariant),
                    const SizedBox(width: 4),
                    Text(
                      _formatDate(entry.createdAt),
                      style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${entry.text.split(' ').length} words',
                      style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    // Copy button
                    _IconAction(
                      icon: Icons.copy_rounded,
                      tooltip: 'Copy text',
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: entry.text));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Copied to clipboard'),
                            duration: Duration(seconds: 1),
                          ),
                        );
                      },
                    ),
                    // Star action (history only)
                    if (showStarAction && onStar != null) ...[
                      const SizedBox(width: 6),
                      _IconAction(
                        icon: Icons.star_outline_rounded,
                        tooltip: 'Save as important',
                        color: Colors.amber.shade600,
                        onTap: onStar!,
                      ),
                    ],
                    // Edit label action (saved only)
                    if (!showStarAction && onEditLabel != null) ...[
                      const SizedBox(width: 6),
                      _IconAction(
                        icon: Icons.label_rounded,
                        tooltip: 'Edit label',
                        color: accentColor,
                        onTap: onEditLabel!,
                      ),
                    ],
                    const SizedBox(width: 6),
                    // Delete button
                    _IconAction(
                      icon: Icons.delete_outline_rounded,
                      tooltip: 'Delete',
                      color: Colors.red[300]!,
                      onTap: onDelete,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _IconAction extends StatelessWidget {
  const _IconAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: Tooltip(
        message: tooltip,
        child: Icon(
          icon,
          size: 18,
          color: color ?? cs.onSurfaceVariant,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared widgets
// ─────────────────────────────────────────────────────────────────────────────

class _AppButton extends StatelessWidget {
  const _AppButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.filled = false,
    this.borderColor,
    this.foregroundColor,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool filled;
  final Color? borderColor;
  final Color? foregroundColor;

  static final _shape =
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
  static const _padding = EdgeInsets.symmetric(vertical: 18);

  @override
  Widget build(BuildContext context) {
    final child = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 22),
        const SizedBox(width: 8),
        Text(
          label,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
      ],
    );

    return SizedBox(
      width: double.infinity,
      child: filled
          ? FilledButton(
              onPressed: onPressed,
              style: FilledButton.styleFrom(padding: _padding, shape: _shape),
              child: child,
            )
          : OutlinedButton(
              onPressed: onPressed,
              style: OutlinedButton.styleFrom(
                padding: _padding,
                shape: _shape,
                side: BorderSide(color: borderColor ?? Colors.grey, width: 2),
                foregroundColor: foregroundColor,
              ),
              child: child,
            ),
    );
  }
}

class _ServerStatusBanner extends StatelessWidget {
  const _ServerStatusBanner({
    required this.serverOnline,
    required this.onTap,
    required this.onEditUrl,
  });

  final bool? serverOnline;
  final VoidCallback onTap;
  final VoidCallback onEditUrl;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: _bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _borderColor),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: onTap,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    _buildStatusIcon(),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _statusText,
                        style: TextStyle(fontSize: 11, color: _textColor),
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
            onPressed: onEditUrl,
          ),
        ],
      ),
    );
  }

  Widget _buildStatusIcon() {
    if (serverOnline == null) {
      return const SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    return Icon(
      serverOnline! ? Icons.wifi : Icons.wifi_off,
      size: 16,
      color: serverOnline! ? Colors.green : Colors.red,
    );
  }

  Color get _bgColor => serverOnline == null
      ? Colors.grey.withOpacity(0.15)
      : serverOnline!
          ? Colors.green.withOpacity(0.12)
          : Colors.red.withOpacity(0.12);

  Color get _borderColor => serverOnline == null
      ? Colors.grey.withOpacity(0.3)
      : serverOnline!
          ? Colors.green.withOpacity(0.4)
          : Colors.red.withOpacity(0.4);

  String get _statusText => serverOnline == null
      ? 'Checking ${AppConfig.baseUrl} ...'
      : serverOnline!
          ? 'Online — ${AppConfig.baseUrl}'
          : 'Unreachable — ${AppConfig.baseUrl}';

  Color get _textColor => serverOnline == null
      ? Colors.grey[400]!
      : serverOnline!
          ? Colors.green[300]!
          : Colors.red[300]!;
}

class _ExerciseTypeChip extends StatelessWidget {
  const _ExerciseTypeChip({required this.type});
  final ExerciseType type;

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

// ─────────────────────────────────────────────────────────────────────────────
// Final Exam Screen
// ─────────────────────────────────────────────────────────────────────────────

class FinalExamScreen extends StatefulWidget {
  const FinalExamScreen({super.key, required this.phrase});
  final String phrase;

  @override
  State<FinalExamScreen> createState() => _FinalExamScreenState();
}

class _FinalExamScreenState extends State<FinalExamScreen> {
  final _controller = TextEditingController();

  bool _loading = false;
  bool _submitted = false;
  bool _showOriginal = false;

  int? _score;
  String _feedback = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final attempt = _controller.text.trim();
    if (attempt.isEmpty) return;
    setState(() { _loading = true; _submitted = true; });

    final (score, feedback) = await AiService.scorePhrase(
      original: widget.phrase,
      attempt: attempt,
    );

    if (mounted) {
      setState(() { _loading = false; _score = score; _feedback = feedback; });
    }
  }

  void _retry() => setState(() {
        _controller.clear();
        _score = null;
        _feedback = '';
        _submitted = false;
        _showOriginal = false;
      });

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
            const Text('Final Exam', style: TextStyle(fontWeight: FontWeight.bold)),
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
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildInfoBanner(cs),
            const SizedBox(height: 20),
            _buildMetaRow(cs),
            if (_showOriginal) ...[
              const SizedBox(height: 10),
              _buildPeekCard(cs),
            ],
            const SizedBox(height: 16),
            if (!_submitted) ...[
              _buildInputField(cs),
              const SizedBox(height: 16),
              _buildSubmitButton(),
            ],
            if (_submitted) ...[
              _buildAttemptCard(cs),
              const SizedBox(height: 20),
              if (_loading) _buildGradingIndicator(cs),
              if (!_loading && _score != null) ...[
                _buildScoreCard(cs),
                const SizedBox(height: 16),
                _buildOriginalPhraseCard(cs),
                const SizedBox(height: 20),
                _buildPostExamActions(),
                const SizedBox(height: 16),
                _ConversationPracticeCard(phrase: widget.phrase),
              ],
            ],
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoBanner(ColorScheme cs) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cs.tertiaryContainer.withOpacity(0.4),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: cs.tertiary.withOpacity(0.4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.info_outline, color: cs.tertiary, size: 18),
                const SizedBox(width: 8),
                Text(
                  'How it works',
                  style: TextStyle(
                      color: cs.tertiary,
                      fontWeight: FontWeight.bold,
                      fontSize: 14),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Type out the entire phrase from memory as accurately as you can. '
              'AI will grade your attempt out of 10 based on completeness, '
              'accuracy, and word order.',
              style: TextStyle(
                  color: cs.onSurface.withOpacity(0.8),
                  fontSize: 13,
                  height: 1.5),
            ),
          ],
        ),
      );

  Widget _buildMetaRow(ColorScheme cs) => Row(
        children: [
          Icon(Icons.edit_note, color: cs.onSurfaceVariant, size: 16),
          const SizedBox(width: 6),
          Text(
            '${widget.phrase.split(' ').length} words total',
            style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
          ),
          const Spacer(),
          if (!_submitted)
            GestureDetector(
              onTap: () => setState(() => _showOriginal = !_showOriginal),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _showOriginal ? Icons.visibility_off : Icons.visibility,
                      size: 14,
                      color: cs.primary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _showOriginal ? 'Hide phrase' : 'Peek',
                      style: TextStyle(fontSize: 12, color: cs.primary),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );

  Widget _buildPeekCard(ColorScheme cs) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.primary.withOpacity(0.4)),
        ),
        child: TappableWordText(
          text: widget.phrase,
          style: TextStyle(color: cs.onSurface, fontSize: 14, height: 1.6),
        ),
      );

  Widget _buildInputField(ColorScheme cs) => TextField(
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
      );

  Widget _buildSubmitButton() => SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: _submit,
          icon: const Icon(Icons.send_rounded, size: 20),
          label: const Text('Submit for Grading',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      );

  Widget _buildAttemptCard(ColorScheme cs) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Your attempt:',
                style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w500)),
            const SizedBox(height: 6),
            Text(_controller.text.trim(),
                style:
                    TextStyle(color: cs.onSurface, fontSize: 14, height: 1.5)),
          ],
        ),
      );

  Widget _buildGradingIndicator(ColorScheme cs) => Center(
        child: Column(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text('Grading your answer...',
                style:
                    TextStyle(color: cs.onSurfaceVariant, fontSize: 14)),
          ],
        ),
      );

  Widget _buildScoreCard(ColorScheme cs) {
    final s = _score!;
    final color = _scoreColor(s);
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.5), width: 2),
      ),
      child: Column(
        children: [
          Text(_scoreEmoji(s), style: const TextStyle(fontSize: 52)),
          const SizedBox(height: 8),
          Text(_scoreLabel(s),
              style: TextStyle(
                  fontSize: 20, fontWeight: FontWeight.bold, color: color)),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('$s',
                  style: TextStyle(
                      fontSize: 64,
                      fontWeight: FontWeight.w900,
                      color: color,
                      height: 1)),
              Text(' / 10',
                  style: TextStyle(
                      fontSize: 26,
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w500)),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: s / 10,
              minHeight: 10,
              backgroundColor: cs.surfaceContainerHighest,
              valueColor: AlwaysStoppedAnimation<Color>(color),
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
            child: Text(_feedback,
                style:
                    TextStyle(color: cs.onSurface, fontSize: 14, height: 1.5),
                textAlign: TextAlign.center),
          ),
        ],
      ),
    );
  }

  Widget _buildOriginalPhraseCard(ColorScheme cs) => Container(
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
                Text('Original phrase:',
                    style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w500)),
                const SizedBox(width: 6),
                Icon(Icons.touch_app,
                    size: 11,
                    color: cs.onSurfaceVariant.withOpacity(0.5)),
                Text(' long-press to translate',
                    style: TextStyle(
                        fontSize: 10,
                        color: cs.onSurfaceVariant.withOpacity(0.5))),
              ],
            ),
            const SizedBox(height: 6),
            TappableWordText(
              text: widget.phrase,
              style:
                  TextStyle(color: cs.onSurface, fontSize: 14, height: 1.6),
            ),
          ],
        ),
      );

  Widget _buildPostExamActions() => Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _retry,
              icon: const Icon(Icons.replay_rounded, size: 18),
              label: const Text('Try Again'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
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
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Training Screen
// ─────────────────────────────────────────────────────────────────────────────

class TrainingScreen extends StatefulWidget {
  const TrainingScreen({super.key, required this.phrase});
  final String phrase;

  @override
  State<TrainingScreen> createState() => _TrainingScreenState();
}

class _TrainingScreenState extends State<TrainingScreen> {
  static const _orderedTypes = [
    ExerciseType.read,
    ExerciseType.fillBlank,
    ExerciseType.scramble,
    ExerciseType.firstLetters,
    ExerciseType.recall,
  ];

  late final List<String> _sentences;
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

  void _buildQueue() {
    _queue = [
      for (final sentence in _sentences)
        for (final type in _orderedTypes) (type, sentence),
    ];
  }

  void _onResult(bool correct, bool skipped) {
    setState(() {
      if (!skipped) {
        if (correct) _score++;
        _total++;
        if (!correct) _queue.add(_queue[_currentIndex]);
      }
      if (_currentIndex < _queue.length - 1) {
        _currentIndex++;
      } else {
        _sessionComplete = true;
      }
    });
  }

  void _restart() => setState(() {
        _score = 0;
        _total = 0;
        _currentIndex = 0;
        _sessionComplete = false;
        _buildQueue();
      });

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
    final progress = (_currentIndex + 1) / _queue.length;
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          'Sentence ${_sentences.indexOf(sentence) + 1}/${_sentences.length}',
          style: const TextStyle(fontSize: 14),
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
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(
                '$_score/$_total',
                style: TextStyle(color: cs.primary, fontWeight: FontWeight.bold),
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
                backgroundColor: cs.surfaceContainerHighest,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('${_currentIndex + 1} / ${_queue.length}',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                Text('${(progress * 100).round()}%',
                    style: TextStyle(fontSize: 12, color: cs.primary)),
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

// ─────────────────────────────────────────────────────────────────────────────
// Exercise Card
// ─────────────────────────────────────────────────────────────────────────────

class ExerciseCard extends StatefulWidget {
  const ExerciseCard({
    super.key,
    required this.sentence,
    required this.type,
    required this.onResult,
  });

  final String sentence;
  final ExerciseType type;
  final void Function(bool correct, bool skipped) onResult;

  @override
  State<ExerciseCard> createState() => _ExerciseCardState();
}

class _ExerciseCardState extends State<ExerciseCard> {
  static const _functionWords = {
    'ich', 'du', 'er', 'sie', 'es', 'wir', 'ihr', 'die', 'der', 'das', '.',
    ',', 'den', 'dem', 'ein', 'eine', 'einen', 'einem', 'einer', 'und', 'oder',
    'aber', 'mit', 'in', 'an', 'auf', 'bei', 'von', 'zu', 'im', 'am', 'für',
    'ist', 'bin', 'sind', 'war', 'auch', 'als', 'wie', 'so', 'dass', 'the',
    'a', 'and', 'or', 'but', 'on', 'at', 'to', 'for', 'of', 'with', 'is',
    'are', 'was', 'i', 'you', 'he', 'she', 'it', 'we', 'they', 'that', 'this', 'be',
  };

  final _controller = TextEditingController();

  bool _loading = false;
  bool _revealed = false;
  bool? _correct;
  String _feedback = '';
  String _correctAnswer = '';
  String _submittedAnswer = '';

  int _hintsRevealed = 0;

  late List<String> _scrambled;
  List<String> _scrambleBank = [];
  List<String> _scrambleBuilt = [];

  late List<int> _blankIndices;

  String _arabicExplanation = '';
  bool _loadingArabic = false;

  late final List<String> _words;

  @override
  void initState() {
    super.initState();
    _words = widget.sentence.split(' ');
    _initExercise();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _initExercise() {
    final rng = Random();
    switch (widget.type) {
      case ExerciseType.fillBlank:
        final contentIdx = _contentWordIndices()..shuffle(rng);
        final numBlanks = _words.length < 5 ? 1 : _words.length < 10 ? 2 : 3;
        _blankIndices = contentIdx.take(numBlanks).toList()..sort();
        _correctAnswer = _blankIndices.map((i) => _words[i]).join(', ');

      case ExerciseType.scramble:
        _scrambled = List.from(_words)..shuffle(rng);
        var attempts = 0;
        while (_scrambled.join() == _words.join() && attempts++ < 10) {
          _scrambled.shuffle(rng);
        }
        _scrambleBank = List.from(_scrambled);
        _scrambleBuilt = [];
        _correctAnswer = widget.sentence;

      default:
        _correctAnswer = widget.sentence;
    }
  }

  List<int> _contentWordIndices() {
    final indices = [
      for (int i = 0; i < _words.length; i++)
        if (_isContentWord(_words[i])) i,
    ];
    return indices.length < 2 ? List.generate(_words.length, (i) => i) : indices;
  }

  bool _isContentWord(String word) {
    final clean = word.toLowerCase().replaceAll(RegExp(r'[.,!?;:]'), '');
    return clean.length > 3 && !_functionWords.contains(clean);
  }

  Future<void> _submit() async {
    final answer = _controller.text.trim();
    if (answer.isEmpty) return;
    setState(() { _loading = true; _submittedAnswer = answer; });

    final context = widget.type == ExerciseType.fillBlank
        ? 'Full sentence: "${widget.sentence}" | '
          'Blanked words (expected answers): "$_correctAnswer"'
        : '';

    final (isCorrect, feedback) = await AiService.markAnswer(
      exerciseType: widget.type.name,
      correctAnswer: _correctAnswer,
      userAnswer: answer,
      context: context,
    );

    if (mounted) {
      setState(() {
        _loading = false;
        _correct = isCorrect;
        _feedback = feedback;
        _revealed = true;
      });
    }
  }

  Future<void> _explainInArabic() async {
    setState(() { _loadingArabic = true; _arabicExplanation = ''; });
    try {
      final explanation = await AiService.explainInArabic(widget.sentence);
      if (mounted) setState(() => _arabicExplanation = explanation);
    } catch (_) {
      if (mounted) setState(() => _arabicExplanation = 'Could not reach the server.');
    } finally {
      if (mounted) setState(() => _loadingArabic = false);
    }
  }

  void _next() => widget.onResult(_correct ?? false, false);
  void _skip() => widget.onResult(false, true);

  void _retry() => setState(() {
        _controller.clear();
        _correct = null;
        _feedback = '';
        _revealed = false;
        _loading = false;
        _hintsRevealed = 0;
        _arabicExplanation = '';
        if (widget.type == ExerciseType.scramble) {
          _scrambleBank = List.from(_scrambled);
          _scrambleBuilt = [];
        }
      });

  String get _prompt => switch (widget.type) {
        ExerciseType.read =>
          'Study this sentence carefully — long-press any word to translate:',
        ExerciseType.fillBlank =>
          'Fill in the ${_blankIndices.length} missing word(s), separated by comma:',
        ExerciseType.scramble => 'Unscramble the words into the correct sentence:',
        ExerciseType.firstLetters => 'Reconstruct the sentence from first letters:',
        ExerciseType.recall => 'Write this sentence from memory (no hints!):',
      };

  String get _displayText => switch (widget.type) {
        ExerciseType.read => widget.sentence,
        ExerciseType.fillBlank => _fillBlankDisplay,
        ExerciseType.scramble => _scrambled.join(' '),
        ExerciseType.firstLetters =>
          widget.sentence.split(' ').map(_hintWord).join(' '),
        ExerciseType.recall => '🤔 Think carefully...',
      };

  String get _inputHint => switch (widget.type) {
        ExerciseType.fillBlank => 'word1, word2, ...',
        _ => 'Type your answer...',
      };

  String get _fillBlankDisplay {
    final display = List<String>.from(_words);
    for (final i in _blankIndices) {
      final clean = _words[i].replaceAll(RegExp(r'[.,!?;:]$'), '');
      final suffix = _words[i].substring(clean.length);
      display[i] = '_' * clean.length.clamp(3, 8) + suffix;
    }
    return display.join(' ');
  }

  String _hintWord(String word) {
    final clean = word.replaceAll(RegExp(r'[.,!?;:]$'), '');
    final suffix = word.substring(clean.length);
    if (clean.length <= 2 || _functionWords.contains(clean.toLowerCase())) return word;
    return '${clean[0]}${'_' * (clean.length - 1)}$suffix';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTypeHeader(cs),
          const SizedBox(height: 16),
          _buildSentenceCard(cs),
          const SizedBox(height: 16),
          if (!_revealed) _buildInputArea(cs),
          if (_revealed) ...[
            _buildResultBanner(cs),
            const SizedBox(height: 12),
            _buildRevealedActions(),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildTypeHeader(ColorScheme cs) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: cs.primaryContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(widget.type.icon, color: cs.primary, size: 20),
            const SizedBox(width: 10),
            Text(widget.type.label,
                style: TextStyle(
                    color: cs.primary,
                    fontWeight: FontWeight.bold,
                    fontSize: 16)),
          ],
        ),
      );

  Widget _buildSentenceCard(ColorScheme cs) => Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_prompt,
                style: TextStyle(
                    fontSize: 13,
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w500)),
            const SizedBox(height: 12),
            widget.type == ExerciseType.read
                ? TappableWordText(
                    text: widget.sentence,
                    style: TextStyle(
                        fontSize: 18, color: cs.onSurface, height: 1.6),
                  )
                : Text(
                    _displayText,
                    style: TextStyle(
                        fontSize: 18,
                        color: cs.onSurface,
                        height: 1.6,
                        fontFamily: 'monospace'),
                  ),
          ],
        ),
      );

  Widget _buildInputArea(ColorScheme cs) => switch (widget.type) {
        ExerciseType.read => _buildReadArea(cs),
        ExerciseType.scramble => _buildScrambleArea(cs),
        ExerciseType.recall => _buildRecallArea(cs),
        _ => _buildSimpleTextArea(cs),
      };

  Widget _buildReadArea(ColorScheme cs) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          _ExplainArabicButton(
              loading: _loadingArabic, onPressed: _explainInArabic),
          if (_arabicExplanation.isNotEmpty) ...[
            const SizedBox(height: 12),
            _ArabicExplanationCard(text: _arabicExplanation),
          ],
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: () => widget.onResult(true, false),
            icon: const Icon(Icons.check_rounded, size: 20),
            label: const Text('Got it, next!',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ],
      );

  Widget _buildScrambleArea(ColorScheme cs) => Column(
        children: [
          _ScrambleBuiltArea(
            words: _scrambleBuilt,
            onRemove: (i) => setState(() {
              _scrambleBank.add(_scrambleBuilt.removeAt(i));
            }),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _scrambleBank.asMap().entries.map((e) {
              return GestureDetector(
                onTap: () => setState(() {
                  _scrambleBuilt.add(_scrambleBank.removeAt(e.key));
                }),
                child: _ScrambleChip(word: e.value, selected: false),
              );
            }).toList(),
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
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: _loading
                      ? _LoadingSpinner()
                      : const Text('Check', style: TextStyle(fontSize: 16)),
                ),
              ),
              const SizedBox(width: 10),
              _SkipButton(onPressed: _skip),
            ],
          ),
        ],
      );

  Widget _buildRecallArea(ColorScheme cs) => Column(
        children: [
          _TextField(
            controller: _controller,
            hint: 'Write the sentence from memory...',
            maxLines: 3,
            onSubmitted: _submit,
          ),
          if (_hintsRevealed > 0) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: cs.tertiaryContainer.withOpacity(0.4),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '${_words.take(_hintsRevealed).join(' ')}'
                '${_hintsRevealed < _words.length ? ' ...' : ''}',
                style: TextStyle(
                    color: cs.tertiary, fontSize: 14, fontStyle: FontStyle.italic),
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
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: _loading
                      ? _LoadingSpinner()
                      : const Text('Submit', style: TextStyle(fontSize: 16)),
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
                        vertical: 14, horizontal: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    foregroundColor: cs.tertiary,
                    side: BorderSide(color: cs.tertiary.withOpacity(0.6)),
                  ),
                ),
              const SizedBox(width: 8),
              _SkipButton(onPressed: _skip),
            ],
          ),
        ],
      );

  Widget _buildSimpleTextArea(ColorScheme cs) => Column(
        children: [
          _TextField(
            controller: _controller,
            hint: _inputHint,
            maxLines: 1,
            onSubmitted: _submit,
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
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: _loading
                      ? _LoadingSpinner()
                      : const Text('Submit', style: TextStyle(fontSize: 16)),
                ),
              ),
              const SizedBox(width: 10),
              _SkipButton(onPressed: _skip),
            ],
          ),
        ],
      );

  Widget _buildResultBanner(ColorScheme cs) {
    final isCorrect = _correct == true;
    final color = isCorrect ? Colors.green : Colors.red;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(isCorrect ? Icons.check_circle : Icons.cancel,
                  color: color, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(_feedback,
                    style: TextStyle(
                        color: isCorrect ? Colors.green[300] : Colors.red[300],
                        fontSize: 14)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text('Your answer:',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          const SizedBox(height: 4),
          Text(
            _submittedAnswer,
            style: TextStyle(
                color: isCorrect ? Colors.green[200] : Colors.red[200],
                fontSize: 14,
                fontStyle: FontStyle.italic),
          ),
          if (!isCorrect) ...[
            const SizedBox(height: 10),
            Text('Correct answer:',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            const SizedBox(height: 4),
            TappableWordText(
              text: _correctAnswer,
              style: TextStyle(
                  color: cs.onSurface,
                  fontWeight: FontWeight.bold,
                  fontSize: 15),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRevealedActions() => Row(
        children: [
          if (_correct == false) ...[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _retry,
                icon: const Icon(Icons.replay, size: 18),
                label: const Text('Retry'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: FilledButton.icon(
              onPressed: _next,
              icon: const Icon(Icons.arrow_forward_rounded, size: 18),
              label: const Text('Next'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Exercise micro-widgets
// ─────────────────────────────────────────────────────────────────────────────

class _TextField extends StatelessWidget {
  const _TextField({
    required this.controller,
    required this.hint,
    required this.maxLines,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final int maxLines;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return TextField(
      controller: controller,
      autofocus: true,
      maxLines: maxLines,
      style: TextStyle(color: cs.onSurface),
      decoration: InputDecoration(
        hintText: hint,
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
      onSubmitted: (_) => onSubmitted(),
    );
  }
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: const Text('Skip'),
      );
}

class _LoadingSpinner extends StatelessWidget {
  @override
  Widget build(BuildContext context) => const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
      );
}

class _ScrambleBuiltArea extends StatelessWidget {
  const _ScrambleBuiltArea({required this.words, required this.onRemove});
  final List<String> words;
  final void Function(int index) onRemove;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.primary.withOpacity(0.4), width: 1.5),
      ),
      child: words.isEmpty
          ? Text('Tap words below to build the sentence...',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14))
          : Wrap(
              spacing: 6,
              runSpacing: 6,
              children: words.asMap().entries.map((e) {
                return GestureDetector(
                  onTap: () => onRemove(e.key),
                  child: _ScrambleChip(word: e.value, selected: true),
                );
              }).toList(),
            ),
    );
  }
}

class _ScrambleChip extends StatelessWidget {
  const _ScrambleChip({required this.word, required this.selected});
  final String word;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: selected ? 10 : 12,
        vertical: selected ? 6 : 8,
      ),
      decoration: BoxDecoration(
        color: selected ? cs.primary.withOpacity(0.2) : cs.secondaryContainer,
        borderRadius: BorderRadius.circular(selected ? 8 : 10),
        border: selected ? Border.all(color: cs.primary) : null,
      ),
      child: Text(word,
          style: TextStyle(
            color: selected ? cs.primary : cs.onSecondaryContainer,
            fontSize: 15,
            fontWeight: selected ? FontWeight.w500 : FontWeight.normal,
          )),
    );
  }
}

class _ExplainArabicButton extends StatelessWidget {
  const _ExplainArabicButton({required this.loading, required this.onPressed});
  final bool loading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return OutlinedButton.icon(
      onPressed: loading ? null : onPressed,
      icon: loading
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.translate_rounded, size: 20),
      label: Text(
        loading ? 'Generating explanation...' : 'Explain in Arabic 🇸🇦',
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        side: BorderSide(color: cs.secondary, width: 1.5),
        foregroundColor: cs.secondary,
      ),
    );
  }
}

class _ArabicExplanationCard extends StatelessWidget {
  const _ArabicExplanationCard({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.secondaryContainer.withOpacity(0.35),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.secondary.withOpacity(0.4), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text('Arabic Explanation',
                  style: TextStyle(
                      color: cs.secondary,
                      fontWeight: FontWeight.bold,
                      fontSize: 13)),
              const SizedBox(width: 6),
              Icon(Icons.auto_awesome, color: cs.secondary, size: 16),
            ],
          ),
          const SizedBox(height: 10),
          Directionality(
            textDirection: TextDirection.rtl,
            child: Text(text,
                style: TextStyle(
                    color: cs.onSurface, fontSize: 14.5, height: 1.75),
                textAlign: TextAlign.right),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Result Screen
// ─────────────────────────────────────────────────────────────────────────────

class _ResultScreen extends StatelessWidget {
  const _ResultScreen({
    required this.score,
    required this.total,
    required this.phrase,
    required this.onRestart,
    required this.onHome,
  });

  final int score;
  final int total;
  final String phrase;
  final VoidCallback onRestart;
  final VoidCallback onHome;

  int get _pct => total > 0 ? (score / total * 100).round() : 0;

  String get _emoji {
    if (_pct == 100) return '🌟';
    if (_pct >= 70) return '👍';
    if (_pct >= 40) return '📈';
    return '💪';
  }

  String get _label {
    if (_pct == 100) return 'Perfect!';
    if (_pct >= 70) return 'Good job!';
    if (_pct >= 40) return 'Getting there!';
    return 'Keep going!';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(_emoji, style: const TextStyle(fontSize: 72)),
              const SizedBox(height: 16),
              Text('Session Complete!',
                  style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface)),
              const SizedBox(height: 8),
              Text(_label, style: TextStyle(fontSize: 18, color: cs.primary)),
              const SizedBox(height: 32),
              _ScoreCircle(pct: _pct, score: score, total: total),
              const SizedBox(height: 32),
              _AppButton(
                label: 'Train Again',
                icon: Icons.replay_rounded,
                onPressed: onRestart,
                filled: true,
              ),
              const SizedBox(height: 12),
              _AppButton(
                label: 'Take Final Exam',
                icon: Icons.emoji_events_rounded,
                onPressed: () => Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(
                      builder: (_) => FinalExamScreen(phrase: phrase)),
                ),
                borderColor: cs.primary,
              ),
              const SizedBox(height: 12),
              _AppButton(
                label: 'Home',
                icon: Icons.home_rounded,
                onPressed: onHome,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScoreCircle extends StatelessWidget {
  const _ScoreCircle(
      {required this.pct, required this.score, required this.total});
  final int pct;
  final int score;
  final int total;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: 160,
      height: 160,
      decoration:
          BoxDecoration(shape: BoxShape.circle, color: cs.primaryContainer),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$pct%',
                style: TextStyle(
                    fontSize: 42,
                    fontWeight: FontWeight.bold,
                    color: cs.primary)),
            Text('$score / $total',
                style:
                    TextStyle(fontSize: 16, color: cs.onPrimaryContainer)),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Conversation Practice Card
// ─────────────────────────────────────────────────────────────────────────────

class _ConversationPracticeCard extends StatefulWidget {
  const _ConversationPracticeCard({required this.phrase});
  final String phrase;

  @override
  State<_ConversationPracticeCard> createState() =>
      _ConversationPracticeCardState();
}

class _ConversationPracticeCardState extends State<_ConversationPracticeCard> {
  bool _loading = false;
  String? _error;

  Future<void> _generateAndStart() async {
    setState(() { _loading = true; _error = null; });
    try {
      final script =
          await ConversationAiService.generateScriptFromText(widget.phrase);
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ConversationChatScreen(
            script: script,
            scriptLines: parseScript(script),
          ),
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
              Text('Want to keep practicing?',
                  style: TextStyle(
                      color: cs.tertiary,
                      fontWeight: FontWeight.bold,
                      fontSize: 14)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Turn this text into a live conversation — the AI will generate '
            'a dialogue from your phrase and practice it with you.',
            style: TextStyle(
                color: cs.onSurface.withOpacity(0.75),
                fontSize: 13,
                height: 1.5),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!,
                style: const TextStyle(color: Colors.red, fontSize: 12)),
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
                    borderRadius: BorderRadius.circular(12)),
              ),
              icon: _loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.auto_awesome_rounded, size: 18),
              label: Text(
                _loading
                    ? 'Generating conversation...'
                    : 'Practice as Conversation',
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}