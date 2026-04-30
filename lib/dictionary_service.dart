import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'main.dart';
import 'word_coach_screen.dart';
import 'translator_screen.dart';

// ── Dictionary Entry Model ────────────────────────────────────────────────
class DictionaryEntry {
  final String word;
  final String arabicTranslation;
  final String? article; // der / die / das / null
  final String exampleSentence;
  final String exampleSentenceArabic;
  final DateTime savedAt;

  DictionaryEntry({
    required this.word,
    required this.arabicTranslation,
    this.article,
    required this.exampleSentence,
    required this.exampleSentenceArabic,
    required this.savedAt,
  });

  Map<String, dynamic> toJson() => {
        'word': word,
        'arabicTranslation': arabicTranslation,
        'article': article,
        'exampleSentence': exampleSentence,
        'exampleSentenceArabic': exampleSentenceArabic,
        'savedAt': savedAt.toIso8601String(),
      };

  factory DictionaryEntry.fromJson(Map<String, dynamic> json) =>
      DictionaryEntry(
        word: json['word'] as String,
        arabicTranslation: json['arabicTranslation'] as String,
        article: json['article'] as String?,
        exampleSentence: json['exampleSentence'] as String,
        exampleSentenceArabic: json['exampleSentenceArabic'] as String,
        savedAt: DateTime.parse(json['savedAt'] as String),
      );
}

// ── Translation Result ────────────────────────────────────────────────────
class TranslationResult {
  final String word;
  final String arabicTranslation;
  final String? article;
  final String exampleSentence;
  final String exampleSentenceArabic;

  TranslationResult({
    required this.word,
    required this.arabicTranslation,
    this.article,
    required this.exampleSentence,
    required this.exampleSentenceArabic,
  });
}

// ── Dictionary Service ────────────────────────────────────────────────────
class DictionaryService {
static String get _storageKey =>
    'phrase_trainer_dictionary_${AppConfig.learningLang}';

  /// Returns a human-readable language name for use in prompts.
  static String get _langName {
    switch (AppConfig.learningLang) {
      case 'en':
        return 'English';
      case 'de':
      default:
        return 'German';
    }
  }

  /// Returns true only for supported learning languages.
  static bool get _isSupportedLang =>
      AppConfig.learningLang == 'de' || AppConfig.learningLang == 'en';

  static Future<String> quickTranslateToArabic(String text) async {
    try {
      final url = Uri.parse(
        'https://translate.googleapis.com/translate_a/single'
        '?client=gtx&sl=auto&tl=ar&dt=t&q=${Uri.encodeComponent(text)}',
      );
      final response = await http
          .get(url, headers: {'User-Agent': 'Mozilla/5.0'})
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return '';
      final data = jsonDecode(response.body) as List;
      final parts = data[0] as List;
      final arabic = parts
          .whereType<List>()
          .map((chunk) => chunk[0]?.toString() ?? '')
          .join();
      return arabic.trim();
    } catch (_) {
      return '';
    }
  }

  static Future<TranslationResult> translate(String word) async {
    // Guard: only handle supported languages
    if (!_isSupportedLang) {
      return TranslationResult(
        word: word,
        arabicTranslation: '(لغة غير مدعومة)',
        article: null,
        exampleSentence: 'Unsupported learning language.',
        exampleSentenceArabic: 'اللغة غير مدعومة.',
      );
    }

    final isGerman = AppConfig.learningLang == 'de';
    final prompt = isGerman ? _buildGermanPrompt(word) : _buildEnglishPrompt(word);

    try {
      final raw = await AiService.ask(prompt);
      if (raw.isEmpty) throw Exception('Empty response');
      return _parseTranslation(word, raw);
    } catch (_) {
      return TranslationResult(
        word: word,
        arabicTranslation: '(ترجمة غير متاحة)',
        article: null,
        exampleSentence: 'Server offline.',
        exampleSentenceArabic: 'الخادم غير متصل.',
      );
    }
  }

  static String _buildGermanPrompt(String word) =>
      'You are a German-Arabic dictionary assistant.\n\n'
      'Translate the following German word to Arabic and provide grammar info.\n\n'
      'Word: "$word"\n\n'
      'Instructions:\n'
      '- Determine if this word is a German noun. If yes, find its article (der/die/das).\n'
      '- Translate the word to Arabic.\n'
      '- Write one short, natural example sentence in German using this word.\n'
      '- Translate that example sentence to Arabic.\n'
      '- If the word is not German or not a real word, still do your best.\n\n'
      'Respond ONLY in this exact JSON format (no extra text, no markdown):\n'
      '{\n'
      '  "article": "der" or "die" or "das" or null,\n'
      '  "arabic": "Arabic translation here",\n'
      '  "example_de": "Example sentence in German",\n'
      '  "example_ar": "Arabic translation of the example"\n'
      '}';

  static String _buildEnglishPrompt(String word) =>
      'You are an English-Arabic dictionary assistant.\n\n'
      'Translate the following English word to Arabic.\n\n'
      'Word: "$word"\n\n'
      'Instructions:\n'
      '- Translate the word to Arabic.\n'
      '- Write one short, natural example sentence in English using this word.\n'
      '- Translate that example sentence to Arabic.\n'
      '- If the word is not a real English word, still do your best.\n\n'
      'Respond ONLY in this exact JSON format (no extra text, no markdown):\n'
      '{\n'
      '  "article": null,\n'
      '  "arabic": "Arabic translation here",\n'
      '  "example_de": "Example sentence in English",\n'
      '  "example_ar": "Arabic translation of the example"\n'
      '}';

  static TranslationResult _parseTranslation(String word, String raw) {
    try {
      var text = raw.trim();
      text = text
          .replaceAll(RegExp(r'```json\s*'), '')
          .replaceAll(RegExp(r'```\s*'), '')
          .trim();
      final json = jsonDecode(text) as Map<String, dynamic>;
      return TranslationResult(
        word: word,
        arabicTranslation: json['arabic'] as String? ?? '—',
        article: json['article'] as String?,
        exampleSentence: json['example_de'] as String? ?? '—',
        exampleSentenceArabic: json['example_ar'] as String? ?? '—',
      );
    } catch (_) {
      return TranslationResult(
        word: word,
        arabicTranslation: '(خطأ في التحليل)',
        article: null,
        exampleSentence: raw.length > 100 ? raw.substring(0, 100) : raw,
        exampleSentenceArabic: '—',
      );
    }
  }

  static Future<List<DictionaryEntry>> loadDictionary() async {
    try {
    await AppConfig.loadLearningLang(); // ensure lang is loaded
    
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null) return [];
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => DictionaryEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveEntry(TranslationResult result) async {
    final existing = await loadDictionary();
    existing
        .removeWhere((e) => e.word.toLowerCase() == result.word.toLowerCase());
    final entry = DictionaryEntry(
      word: result.word,
      arabicTranslation: result.arabicTranslation,
      article: result.article,
      exampleSentence: result.exampleSentence,
      exampleSentenceArabic: result.exampleSentenceArabic,
      savedAt: DateTime.now(),
    );
    existing.insert(0, entry);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _storageKey, jsonEncode(existing.map((e) => e.toJson()).toList()));
  }

  static Future<void> deleteEntry(String word) async {
    final existing = await loadDictionary();
    existing.removeWhere((e) => e.word.toLowerCase() == word.toLowerCase());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _storageKey, jsonEncode(existing.map((e) => e.toJson()).toList()));
  }

  static Future<void> deleteEntries(List<String> words) async {
    final existing = await loadDictionary();
    final lowerWords = words.map((w) => w.toLowerCase()).toSet();
    existing.removeWhere((e) => lowerWords.contains(e.word.toLowerCase()));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _storageKey, jsonEncode(existing.map((e) => e.toJson()).toList()));
  }

  static Future<bool> isInDictionary(String word) async {
    final existing = await loadDictionary();
    return existing.any((e) => e.word.toLowerCase() == word.toLowerCase());
  }

  static String formatEntriesForClipboard(List<DictionaryEntry> entries) {
    final buffer = StringBuffer();
    for (int i = 0; i < entries.length; i++) {
      final e = entries[i];
      final articlePrefix = e.article != null ? '${e.article} ' : '';
      buffer.writeln(
          '${i + 1}. $articlePrefix${e.word} — ${e.arabicTranslation}');
      buffer.writeln('   📝 ${e.exampleSentence}');
      buffer.writeln('   ${e.exampleSentenceArabic}');
      if (i < entries.length - 1) buffer.writeln();
    }
    return buffer.toString().trimRight();
  }
}

// ── Translation History Service ───────────────────────────────────────────
class TranslationHistoryService {
  static String get _storageKey =>
      'phrase_trainer_history_${AppConfig.learningLang}';

  static Future<List<DictionaryEntry>> loadHistory() async {
    await AppConfig.loadLearningLang(); // ensure lang is loaded
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null) return [];
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => DictionaryEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
  /// Auto-saves every translation. Repeated lookups move to top.
  static Future<void> recordLookup(TranslationResult result) async {
    final existing = await loadHistory();
    existing.removeWhere(
        (e) => e.word.toLowerCase() == result.word.toLowerCase());
    existing.insert(
      0,
      DictionaryEntry(
        word: result.word,
        arabicTranslation: result.arabicTranslation,
        article: result.article,
        exampleSentence: result.exampleSentence,
        exampleSentenceArabic: result.exampleSentenceArabic,
        savedAt: DateTime.now(),
      ),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _storageKey, jsonEncode(existing.map((e) => e.toJson()).toList()));
  }

  static Future<void> deleteEntry(String word) async {
    final existing = await loadHistory();
    existing.removeWhere((e) => e.word.toLowerCase() == word.toLowerCase());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _storageKey, jsonEncode(existing.map((e) => e.toJson()).toList()));
  }

  static Future<void> clearHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_storageKey);
  }
}

// ── Tappable Word Text ────────────────────────────────────────────────────
class TappableWordText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final WrapAlignment alignment;
  final TextDirection textDirection;

  const TappableWordText({
    super.key,
    required this.text,
    this.style,
    this.alignment = WrapAlignment.start,
    this.textDirection = TextDirection.ltr,
  });

  @override
  Widget build(BuildContext context) {
    final words = text.split(RegExp(r'\s+'));
    return Wrap(
      spacing: 4,
      runSpacing: 0,
      alignment: alignment,
      textDirection: textDirection,
      children: words.map((word) {
        final clean = word.replaceAll(RegExp(r'[.,!?;:"()]'), '').trim();
        if (clean.isEmpty) return Text(word, style: style);
        return _TappableWord(
          word: word,
          clean: clean,
          style: style,
          onLongPress: () => _showTranslationDialog(context, clean),
        );
      }).toList(),
    );
  }

  void _showTranslationDialog(BuildContext context, String word) {
    showDialog(
      context: context,
      builder: (ctx) => WordTranslationDialog(word: word),
    );
  }
}

class _TappableWord extends StatefulWidget {
  final String word;
  final String clean;
  final TextStyle? style;
  final VoidCallback onLongPress;

  const _TappableWord({
    required this.word,
    required this.clean,
    required this.style,
    required this.onLongPress,
  });

  @override
  State<_TappableWord> createState() => _TappableWordState();
}

class _TappableWordState extends State<_TappableWord> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPressStart: (_) => setState(() => _pressed = true),
      onLongPressEnd: (_) {
        setState(() => _pressed = false);
        widget.onLongPress();
      },
      onLongPressCancel: () => setState(() => _pressed = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        padding: const EdgeInsets.symmetric(horizontal: 1.5, vertical: 2),
        decoration: BoxDecoration(
          color: _pressed ? cs.primary.withOpacity(0.2) : Colors.transparent,
          borderRadius: BorderRadius.circular(2),
        ),
        child: Text(
          widget.word,
          style: widget.style?.copyWith(
                color: _pressed ? cs.primary : widget.style?.color,
              ) ??
              TextStyle(color: _pressed ? cs.primary : null),
        ),
      ),
    );
  }
}

// ── Word Translation Dialog ───────────────────────────────────────────────
class WordTranslationDialog extends StatefulWidget {
  final String word;
  const WordTranslationDialog({super.key, required this.word});

  @override
  State<WordTranslationDialog> createState() => _WordTranslationDialogState();
}

class _WordTranslationDialogState extends State<WordTranslationDialog> {
  TranslationResult? _result;
  bool _loading = true;
  bool _saved = false;
  bool _lookedUpBefore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _translate();
  }

  Future<void> _translate() async {
    // Guard: unsupported language — show immediately without hitting the API
    if (!DictionaryService._isSupportedLang) {
      if (mounted) {
        setState(() {
          _error =
              'Language "${AppConfig.learningLang}" is not supported. Please switch to German or English.';
          _loading = false;
        });
      }
      return;
    }

    try {
      final existingHistory = await TranslationHistoryService.loadHistory();
      final wasLookedUpBefore = existingHistory
          .any((e) => e.word.toLowerCase() == widget.word.toLowerCase());

      final result = await DictionaryService.translate(widget.word);
      await TranslationHistoryService.recordLookup(result);
      final alreadySaved = await DictionaryService.isInDictionary(widget.word);

      if (mounted) {
        setState(() {
          _result = result;
          _loading = false;
          _saved = alreadySaved;
          _lookedUpBefore = wasLookedUpBefore;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _toggleSave() async {
    if (_result == null) return;
    if (_saved) {
      await DictionaryService.deleteEntry(widget.word);
      if (mounted) setState(() => _saved = false);
    } else {
      await DictionaryService.saveEntry(_result!);
      if (mounted) setState(() => _saved = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Dialog(
      backgroundColor: cs.surfaceContainerHighest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Header ──────────────────────────────────────────────────
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_result?.article != null)
                        Text(
                          _result!.article!,
                          style: TextStyle(
                            fontSize: 13,
                            color: _articleColor(_result!.article!, cs),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      Text(
                        widget.word,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!_loading && _lookedUpBefore)
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: cs.tertiaryContainer.withOpacity(0.7),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.history_rounded,
                            size: 13, color: cs.onTertiaryContainer),
                        const SizedBox(width: 4),
                        Text(
                          'Seen before',
                          style: TextStyle(
                              fontSize: 11, color: cs.onTertiaryContainer),
                        ),
                      ],
                    ),
                  ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close, color: cs.onSurfaceVariant),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // ── Loading / Error / Result ─────────────────────────────────
            if (_loading)
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 12),
                      Text('Translating...',
                          style: TextStyle(color: cs.onSurfaceVariant)),
                    ],
                  ),
                ),
              )
            else if (_error != null)
              Text('Error: $_error',
                  style: const TextStyle(color: Colors.red))
            else if (_result != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                    horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withOpacity(0.4),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: Text(
                    _result!.arabicTranslation,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: cs.primary,
                    ),
                    textAlign: TextAlign.right,
                  ),
                ),
              ),
              const SizedBox(height: 14),

              Text(
                'Example:',
                style: TextStyle(
                  fontSize: 11,
                  color: cs.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surface.withOpacity(0.6),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cs.outline.withOpacity(0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _result!.exampleSentence,
                      style: TextStyle(
                        fontSize: 14,
                        color: cs.onSurface,
                        height: 1.5,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Directionality(
                      textDirection: TextDirection.rtl,
                      child: Text(
                        _result!.exampleSentenceArabic,
                        style: TextStyle(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                          height: 1.4,
                        ),
                        textAlign: TextAlign.right,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _toggleSave,
                  icon: Icon(
                    _saved ? Icons.bookmark : Icons.bookmark_border,
                    size: 18,
                  ),
                  label:
                      Text(_saved ? 'Saved to Dictionary' : 'Save to Dictionary'),
                  style: FilledButton.styleFrom(
                    backgroundColor: _saved ? Colors.green : cs.primary,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),

              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.history_rounded,
                      size: 13,
                      color: cs.onSurfaceVariant.withOpacity(0.55)),
                  const SizedBox(width: 4),
                  Text(
                    'Auto-saved to History',
                    style: TextStyle(
                      fontSize: 11,
                      color: cs.onSurfaceVariant.withOpacity(0.55),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Color _articleColor(String article, ColorScheme cs) {
    switch (article.toLowerCase()) {
      case 'der':
        return Colors.blue;
      case 'die':
        return Colors.pink;
      case 'das':
        return Colors.green;
      default:
        return cs.primary;
    }
  }
}

// ── Dictionary Screen (tabbed: Saved + History) ───────────────────────────
class DictionaryScreen extends StatefulWidget {
  const DictionaryScreen({super.key});

  @override
  State<DictionaryScreen> createState() => _DictionaryScreenState();
}

class _DictionaryScreenState extends State<DictionaryScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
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
        title: Row(children: [
          Icon(Icons.menu_book_rounded, color: cs.primary, size: 22),
          const SizedBox(width: 8),
          const Text('My Dictionary',
              style: TextStyle(fontWeight: FontWeight.bold)),
        ]),
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: cs.primary,
          labelColor: cs.primary,
          unselectedLabelColor: cs.onSurfaceVariant,
          tabs: const [
            Tab(icon: Icon(Icons.bookmark_rounded), text: 'Saved'),
            Tab(icon: Icon(Icons.history_rounded), text: 'History'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: const [
          _SavedTab(),
          _HistoryTab(),
        ],
      ),
    );
  }
}

// ── Saved Tab ─────────────────────────────────────────────────────────────
class _SavedTab extends StatefulWidget {
  const _SavedTab();

  @override
  State<_SavedTab> createState() => _SavedTabState();
}

class _SavedTabState extends State<_SavedTab> {
  List<DictionaryEntry> _entries = [];
  bool _loading = true;
  String _search = '';
  bool _selectionMode = false;
  final Set<String> _selectedWords = {};
  bool _fabExpanded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entries = await DictionaryService.loadDictionary();
    if (mounted) {
      setState(() {
        _entries = entries;
        _loading = false;
      });
    }
  }

  Future<void> _deleteSelected() async {
    await DictionaryService.deleteEntries(_selectedWords.toList());
    setState(() {
      _selectionMode = false;
      _selectedWords.clear();
    });
    await _load();
  }

  void _enterSelectionMode(String word) =>
      setState(() {
        _selectionMode = true;
        _selectedWords.add(word);
      });

  void _exitSelectionMode() =>
      setState(() {
        _selectionMode = false;
        _selectedWords.clear();
      });

  void _toggleSelection(String word) {
    setState(() {
      if (_selectedWords.contains(word)) {
        _selectedWords.remove(word);
        if (_selectedWords.isEmpty) _selectionMode = false;
      } else {
        _selectedWords.add(word);
      }
    });
  }

  void _selectAll() =>
      setState(() => _selectedWords.addAll(_filtered.map((e) => e.word)));

  void _copyWordsOnly() {
    final selected =
        _filtered.where((e) => _selectedWords.contains(e.word)).toList();
    final text = selected.map((e) => e.word).join(',');
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(children: [
          const Icon(Icons.check_circle, color: Colors.white, size: 18),
          const SizedBox(width: 8),
          Text(
              '${selected.length} word${selected.length == 1 ? '' : 's'} copied!'),
        ]),
        backgroundColor: Colors.teal.shade700,
        behavior: SnackBarBehavior.floating,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        duration: const Duration(seconds: 2),
      ),
    );
    _exitSelectionMode();
  }

  void _copySelected() {
    final selected =
        _filtered.where((e) => _selectedWords.contains(e.word)).toList();
    final text = DictionaryService.formatEntriesForClipboard(selected);
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(children: [
          const Icon(Icons.check_circle, color: Colors.white, size: 18),
          const SizedBox(width: 8),
          Text(
              '${selected.length} word${selected.length == 1 ? '' : 's'} copied!'),
        ]),
        backgroundColor: Colors.green.shade700,
        behavior: SnackBarBehavior.floating,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        duration: const Duration(seconds: 2),
      ),
    );
    _exitSelectionMode();
  }

  List<DictionaryEntry> get _filtered {
    if (_search.isEmpty) return _entries;
    final q = _search.toLowerCase();
    return _entries
        .where((e) =>
            e.word.toLowerCase().contains(q) ||
            e.arabicTranslation.contains(q))
        .toList();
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

  void _openCoach() {
    setState(() => _fabExpanded = false);
    Navigator.push(
            context, MaterialPageRoute(builder: (_) => const WordCoachScreen()))
        .then((_) => _load());
  }

  void _openTranslator() {
    setState(() => _fabExpanded = false);
    Navigator.push(context,
            MaterialPageRoute(builder: (_) => const TranslatorScreen()))
        .then((_) => _load());
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final allSelected = _filtered.isNotEmpty &&
        _filtered.every((e) => _selectedWords.contains(e.word));

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: _selectionMode
          ? AppBar(
              backgroundColor: Colors.transparent,
              elevation: 0,
              leading: IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: _exitSelectionMode),
              title: Text('${_selectedWords.length} selected',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              actions: [
                TextButton(
                  onPressed: allSelected
                      ? () => setState(() => _selectedWords.clear())
                      : _selectAll,
                  child: Text(allSelected ? 'Deselect All' : 'Select All',
                      style: TextStyle(color: cs.primary, fontSize: 13)),
                ),
                IconButton(
                    icon:
                        const Icon(Icons.delete_outline, color: Colors.red),
                    tooltip: 'Delete selected',
                    onPressed:
                        _selectedWords.isEmpty ? null : _deleteSelected),
                IconButton(
                    icon: Icon(Icons.format_list_bulleted_rounded,
                        color: cs.primary),
                    tooltip: 'Copy words only',
                    onPressed:
                        _selectedWords.isEmpty ? null : _copyWordsOnly),
                IconButton(
                    icon: Icon(Icons.copy_rounded, color: cs.primary),
                    tooltip: 'Copy selected',
                    onPressed:
                        _selectedWords.isEmpty ? null : _copySelected),
                const SizedBox(width: 4),
              ],
            )
          : AppBar(
              backgroundColor: Colors.transparent,
              elevation: 0,
              automaticallyImplyLeading: false,
              title: const SizedBox.shrink(),
              actions: [
                IconButton(
                    icon: Icon(Icons.translate_rounded, color: cs.primary),
                    tooltip: 'Translator',
                    onPressed: _openTranslator),
                IconButton(
                    icon: Icon(Icons.school_rounded, color: cs.primary),
                    tooltip: 'Word Coach',
                    onPressed: _openCoach),
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Center(
                    child: Text('${_entries.length} words',
                        style: TextStyle(
                            fontSize: 12, color: cs.onSurfaceVariant)),
                  ),
                ),
              ],
            ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: TextField(
              onChanged: (v) => setState(() => _search = v),
              style: TextStyle(color: cs.onSurface),
              decoration: InputDecoration(
                hintText: 'Search words...',
                hintStyle: TextStyle(color: cs.onSurfaceVariant),
                prefixIcon: Icon(Icons.search,
                    color: cs.onSurfaceVariant, size: 20),
                filled: true,
                fillColor: cs.surfaceContainerHighest,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none),
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
          // Article legend — only relevant for German
          if (AppConfig.learningLang == 'de')
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                _ArticlePill('der', Colors.blue),
                const SizedBox(width: 8),
                _ArticlePill('die', Colors.pink),
                const SizedBox(width: 8),
                _ArticlePill('das', Colors.green),
              ]),
            ),
          const SizedBox(height: 8),

          if (_selectionMode)
            Container(
              margin:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withOpacity(0.5),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(children: [
                Icon(Icons.info_outline, size: 15, color: cs.primary),
                const SizedBox(width: 8),
                Text('Tap cards to select · Copy or delete from toolbar',
                    style: TextStyle(
                        fontSize: 12, color: cs.onPrimaryContainer)),
              ]),
            ),

          if (!_loading && _entries.isEmpty)
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(children: [
                Expanded(
                    child: _QuickLaunchCard(
                        icon: Icons.translate_rounded,
                        label: 'Translator',
                        color: Colors.teal,
                        onTap: _openTranslator)),
                const SizedBox(width: 10),
                Expanded(
                    child: _QuickLaunchCard(
                        icon: Icons.school_rounded,
                        label: 'Word Coach',
                        color: Colors.deepPurple,
                        onTap: _openCoach)),
              ]),
            ),

          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _filtered.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.menu_book_outlined,
                                size: 64,
                                color:
                                    cs.onSurfaceVariant.withOpacity(0.4)),
                            const SizedBox(height: 16),
                            Text(
                              _search.isNotEmpty
                                  ? 'No results for "$_search"'
                                  : 'No words saved yet.\nLong-press any word to translate & save!',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: cs.onSurfaceVariant,
                                  fontSize: 14,
                                  height: 1.6),
                            ),
                          ],
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 8),
                        itemCount: _filtered.length,
                        separatorBuilder: (_, __) =>
                            const SizedBox(height: 8),
                        itemBuilder: (context, i) {
                          final entry = _filtered[i];
                          final isSelected =
                              _selectedWords.contains(entry.word);
                          return GestureDetector(
                            onLongPress: () {
                              if (!_selectionMode)
                                _enterSelectionMode(entry.word);
                            },
                            onTap: () {
                              if (_selectionMode) {
                                _toggleSelection(entry.word);
                              } else {
                                showDialog(
                                  context: context,
                                  builder: (_) =>
                                      _DictionaryEntryDialog(entry: entry),
                                );
                              }
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? cs.primaryContainer.withOpacity(0.6)
                                    : cs.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(14),
                                border: isSelected
                                    ? Border.all(
                                        color: cs.primary.withOpacity(0.7),
                                        width: 1.5)
                                    : null,
                              ),
                              child: Row(
                                children: [
                                  if (_selectionMode)
                                    Padding(
                                      padding:
                                          const EdgeInsets.only(right: 10),
                                      child: AnimatedSwitcher(
                                        duration: const Duration(
                                            milliseconds: 150),
                                        child: Icon(
                                          isSelected
                                              ? Icons.check_circle
                                              : Icons.radio_button_unchecked,
                                          key: ValueKey(isSelected),
                                          color: isSelected
                                              ? cs.primary
                                              : cs.onSurfaceVariant
                                                  .withOpacity(0.5),
                                          size: 22,
                                        ),
                                      ),
                                    ),
                                  if (entry.article != null)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: _articleColor(entry.article)
                                            .withOpacity(0.15),
                                        borderRadius:
                                            BorderRadius.circular(6),
                                        border: Border.all(
                                            color:
                                                _articleColor(entry.article)
                                                    .withOpacity(0.5)),
                                      ),
                                      child: Text(entry.article!,
                                          style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                              color: _articleColor(
                                                  entry.article))),
                                    ),
                                  if (entry.article != null)
                                    const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(entry.word,
                                            style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.bold,
                                                color: cs.onSurface)),
                                        const SizedBox(height: 2),
                                        Text(entry.exampleSentence,
                                            style: TextStyle(
                                                fontSize: 11,
                                                color: cs.onSurfaceVariant,
                                                fontStyle: FontStyle.italic),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Directionality(
                                    textDirection: TextDirection.rtl,
                                    child: Text(entry.arabicTranslation,
                                        style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w600,
                                            color: cs.primary)),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),

      floatingActionButton: _selectionMode
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                AnimatedOpacity(
                  opacity: _fabExpanded ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 200),
                  child: IgnorePointer(
                    ignoring: !_fabExpanded,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        _MiniFab(
                            icon: Icons.translate_rounded,
                            label: 'Translator',
                            color: Colors.teal,
                            onTap: _openTranslator),
                        const SizedBox(height: 10),
                        _MiniFab(
                            icon: Icons.school_rounded,
                            label: 'Word Coach',
                            color: Colors.deepPurple,
                            onTap: _openCoach),
                        const SizedBox(height: 10),
                      ],
                    ),
                  ),
                ),
                FloatingActionButton(
                  onPressed: () =>
                      setState(() => _fabExpanded = !_fabExpanded),
                  backgroundColor: cs.primary,
                  foregroundColor: cs.onPrimary,
                  child: AnimatedRotation(
                    turns: _fabExpanded ? 0.125 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(Icons.add),
                  ),
                ),
              ],
            ),
    );
  }
}

// ── History Tab ───────────────────────────────────────────────────────────
class _HistoryTab extends StatefulWidget {
  const _HistoryTab();

  @override
  State<_HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends State<_HistoryTab> {
  List<DictionaryEntry> _history = [];
  bool _loading = true;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final h = await TranslationHistoryService.loadHistory();
    if (mounted) setState(() { _history = h; _loading = false; });
  }

  List<DictionaryEntry> get _filtered {
    if (_search.isEmpty) return _history;
    final q = _search.toLowerCase();
    return _history
        .where((e) =>
            e.word.toLowerCase().contains(q) ||
            e.arabicTranslation.contains(q))
        .toList();
  }

  Color _articleColor(String? a) {
    switch (a?.toLowerCase()) {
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

  Future<void> _deleteEntry(String word) async {
    await TranslationHistoryService.deleteEntry(word);
    _load();
  }

  Future<void> _clearAll() async {
    final cs = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cs.surfaceContainerHighest,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Clear History',
            style: TextStyle(fontWeight: FontWeight.bold)),
        content: const Text(
            'Delete all translation history? This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Clear All',
                  style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok == true) {
      await TranslationHistoryService.clearHistory();
      _load();
    }
  }

  String _formatDate(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays == 1) return 'Yesterday';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${dt.day}/${dt.month}/${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => _search = v),
                  style: TextStyle(color: cs.onSurface),
                  decoration: InputDecoration(
                    hintText: 'Search history...',
                    hintStyle: TextStyle(color: cs.onSurfaceVariant),
                    prefixIcon: Icon(Icons.search,
                        color: cs.onSurfaceVariant, size: 20),
                    filled: true,
                    fillColor: cs.surfaceContainerHighest,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none),
                    contentPadding:
                        const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
              if (_history.isNotEmpty) ...[
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(Icons.delete_sweep_rounded,
                      color: Colors.red),
                  tooltip: 'Clear all history',
                  onPressed: _clearAll,
                ),
              ],
            ],
          ),
        ),

        if (_history.isNotEmpty)
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
            child: Row(children: [
              Icon(Icons.history_rounded,
                  size: 14, color: cs.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(
                '${_history.length} word${_history.length == 1 ? '' : 's'} looked up',
                style:
                    TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ]),
          ),
        const SizedBox(height: 6),

        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _filtered.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.history_rounded,
                              size: 64,
                              color:
                                  cs.onSurfaceVariant.withOpacity(0.3)),
                          const SizedBox(height: 16),
                          Text(
                            _search.isNotEmpty
                                ? 'No results for "$_search"'
                                : 'No translations yet.\nLong-press any word to translate!',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                color: cs.onSurfaceVariant,
                                fontSize: 14,
                                height: 1.6),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 4),
                      itemCount: _filtered.length,
                      separatorBuilder: (_, __) =>
                          const SizedBox(height: 8),
                      itemBuilder: (context, i) {
                        final entry = _filtered[i];
                        return Dismissible(
                          key: ValueKey(entry.word),
                          direction: DismissDirection.endToStart,
                          background: Container(
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.only(right: 20),
                            decoration: BoxDecoration(
                              color: Colors.red.withOpacity(0.15),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(Icons.delete_outline,
                                color: Colors.red),
                          ),
                          onDismissed: (_) => _deleteEntry(entry.word),
                          child: GestureDetector(
                            onTap: () => showDialog(
                              context: context,
                              builder: (_) => WordTranslationDialog(
                                  word: entry.word),
                            ).then((_) => _load()),
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Row(
                                children: [
                                  if (entry.article != null)
                                    Container(
                                      margin:
                                          const EdgeInsets.only(right: 10),
                                      padding:
                                          const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: _articleColor(entry.article)
                                            .withOpacity(0.15),
                                        borderRadius:
                                            BorderRadius.circular(6),
                                        border: Border.all(
                                            color:
                                                _articleColor(entry.article)
                                                    .withOpacity(0.5)),
                                      ),
                                      child: Text(entry.article!,
                                          style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                              color: _articleColor(
                                                  entry.article))),
                                    ),

                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(entry.word,
                                            style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.bold,
                                                color: cs.onSurface)),
                                        const SizedBox(height: 2),
                                        Text(entry.exampleSentence,
                                            style: TextStyle(
                                                fontSize: 11,
                                                color: cs.onSurfaceVariant,
                                                fontStyle: FontStyle.italic),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),

                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.end,
                                    children: [
                                      Directionality(
                                        textDirection: TextDirection.rtl,
                                        child: Text(
                                          entry.arabicTranslation,
                                          style: TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w600,
                                              color: cs.primary),
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        _formatDate(entry.savedAt),
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: cs.onSurfaceVariant
                                              .withOpacity(0.6),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}

// ── Mini FAB row ──────────────────────────────────────────────────────────
class _MiniFab extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _MiniFab({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: color.withOpacity(0.15),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: color.withOpacity(0.3)),
            ),
            child: Text(label,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: color)),
          ),
          const SizedBox(width: 8),
          FloatingActionButton.small(
            heroTag: label,
            onPressed: onTap,
            backgroundColor: color,
            foregroundColor: Colors.white,
            child: Icon(icon, size: 20),
          ),
        ],
      ),
    );
  }
}

// ── Quick launch card (empty state) ──────────────────────────────────────
class _QuickLaunchCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _QuickLaunchCard({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withOpacity(0.3)),
        ),
        child: Column(
          children: [
            Icon(icon, color: color, size: 28),
            const SizedBox(height: 6),
            Text(label,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: color)),
          ],
        ),
      ),
    );
  }
}

// ── Article Pill ──────────────────────────────────────────────────────────
class _ArticlePill extends StatelessWidget {
  final String article;
  final Color color;
  const _ArticlePill(this.article, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.4)),
      ),
      child: Text(article,
          style: TextStyle(
              fontSize: 11, fontWeight: FontWeight.bold, color: color)),
    );
  }
}

// ── Dictionary Entry Detail Dialog ────────────────────────────────────────
class _DictionaryEntryDialog extends StatelessWidget {
  final DictionaryEntry entry;
  const _DictionaryEntryDialog({required this.entry});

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
    final cs = Theme.of(context).colorScheme;
    return Dialog(
      backgroundColor: cs.surfaceContainerHighest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (entry.article != null)
                        Text(entry.article!,
                            style: TextStyle(
                                fontSize: 13,
                                color: _articleColor(entry.article),
                                fontWeight: FontWeight.w600)),
                      Text(entry.word,
                          style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: cs.onSurface)),
                    ],
                  ),
                ),
                IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close, color: cs.onSurfaceVariant)),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withOpacity(0.4),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: Text(entry.arabicTranslation,
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: cs.primary),
                    textAlign: TextAlign.right),
              ),
            ),
            const SizedBox(height: 14),
            Text('Example:',
                style: TextStyle(
                    fontSize: 11,
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.surface.withOpacity(0.6),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: cs.outline.withOpacity(0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(entry.exampleSentence,
                      style: TextStyle(
                          fontSize: 14,
                          color: cs.onSurface,
                          height: 1.5,
                          fontStyle: FontStyle.italic)),
                  const SizedBox(height: 6),
                  Directionality(
                    textDirection: TextDirection.rtl,
                    child: Text(entry.exampleSentenceArabic,
                        style: TextStyle(
                            fontSize: 13,
                            color: cs.onSurfaceVariant,
                            height: 1.4),
                        textAlign: TextAlign.right),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text('Saved: ${_formatDate(entry.savedAt)}',
                style:
                    TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }

  String _formatDate(DateTime dt) => '${dt.day}/${dt.month}/${dt.year}';
}