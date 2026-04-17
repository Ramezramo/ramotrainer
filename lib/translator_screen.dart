import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:ramotrainer/youtube_trainer_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ramotrainer/consts.dart';
import 'dictionary_service.dart' hide TranslationHistoryService;

// ─────────────────────────────────────────────────────────────────────────────
// TRANSLATION HISTORY MODEL
// ─────────────────────────────────────────────────────────────────────────────

class TranslationHistoryEntry {
  final String sourceText;
  final String translatedText;
  final String? detectedContext;
  final List<_AltTranslation> alternatives;
  final DateTime createdAt;
  final bool reversed;

  TranslationHistoryEntry({
    required this.sourceText,
    required this.translatedText,
    this.detectedContext,
    this.alternatives = const [],
    required this.createdAt,
    this.reversed = false,
  });

  Map<String, dynamic> toJson() => {
    'sourceText': sourceText,
    'translatedText': translatedText,
    'detectedContext': detectedContext,
    'alternatives': alternatives.map((a) => a.toJson()).toList(),
    'createdAt': createdAt.toIso8601String(),
    'reversed': reversed,
  };

  factory TranslationHistoryEntry.fromJson(Map<String, dynamic> j) =>
      TranslationHistoryEntry(
        sourceText: j['sourceText'] as String,
        translatedText: j['translatedText'] as String,
        detectedContext: j['detectedContext'] as String?,
        alternatives: (j['alternatives'] as List? ?? [])
            .map((a) => _AltTranslation.fromJson(a as Map<String, dynamic>))
            .toList(),
        createdAt: DateTime.parse(j['createdAt'] as String),
        reversed: j['reversed'] as bool? ?? false,
      );
}

class _AltTranslation {
  final String text;
  final String note;
  _AltTranslation({required this.text, required this.note});
  Map<String, dynamic> toJson() => {'text': text, 'note': note};
  factory _AltTranslation.fromJson(Map<String, dynamic> j) =>
      _AltTranslation(text: j['text'] as String, note: j['note'] as String);
}

// ─────────────────────────────────────────────────────────────────────────────
// BULK WORD ITEM MODEL
// ─────────────────────────────────────────────────────────────────────────────

enum BulkItemState { pending, loading, done, error }

class BulkWordItem {
  final String word;
  BulkItemState state;
  bool selected;

  String article;
  String arabicTranslation;
  String exampleDe;
  String exampleAr;
  String? errorMessage;

  BulkWordItem({
    required this.word,
    this.state = BulkItemState.pending,
    this.selected = true,
    this.article = '',
    this.arabicTranslation = '',
    this.exampleDe = '',
    this.exampleAr = '',
    this.errorMessage,
  });
}

// ─────────────────────────────────────────────────────────────────────────────
// AI TRANSLATOR SERVICE
// ─────────────────────────────────────────────────────────────────────────────

class TranslatorService {
  static const _historyKey = 'translator_history_v1';

  static Future<TranslationHistoryEntry> translate(
    String text, {
    bool reversed = false,
  }) async {
    final isSingleWord = !text.contains(' ');
    final lang = AppConfig.learningLang;
    final targetLangLabel = lang == 'en' ? 'English' : 'German';

    final String prompt;

    if (reversed) {
      prompt = isSingleWord
          ? '''You are an Arabic-$targetLangLabel dictionary assistant.
Translate this Arabic word to $targetLangLabel.

Word: "$text"

Respond ONLY in valid JSON (no markdown, no extra text):
{
  "translation": "The $targetLangLabel translation here",
  "context": "noun / verb / adjective / phrase",
  "alternatives": [
    {"text": "Alternative 1", "note": "in formal context"},
    {"text": "Alternative 2", "note": "in informal context"}
  ]
}'''
          : '''You are an Arabic-$targetLangLabel translation assistant.
Translate the following Arabic text to $targetLangLabel naturally and accurately.

Text: "$text"

Respond ONLY in valid JSON (no markdown, no extra text):
{
  "translation": "The $targetLangLabel translation here",
  "context": "formal sentence / informal / question / etc.",
  "alternatives": [
    {"text": "Alternative translation", "note": "different style"}
  ]
}''';
    } else {
      prompt = isSingleWord
          ? '''You are a $targetLangLabel-Arabic dictionary assistant.
Translate this $targetLangLabel word to Arabic.

Word: "$text"

Respond ONLY in valid JSON (no markdown, no extra text):
{
  "translation": "الترجمة بالعربية",
  "context": "noun / verb / adjective / phrase",
  "alternatives": [
    {"text": "ترجمة بديلة 1", "note": "في سياق رسمي"},
    {"text": "ترجمة بديلة 2", "note": "في سياق عامي"}
  ]
}'''
          : '''You are a $targetLangLabel-Arabic translation assistant.
Translate the following $targetLangLabel text to Arabic naturally and accurately.

Text: "$text"

Respond ONLY in valid JSON (no markdown, no extra text):
{
  "translation": "الترجمة العربية هنا",
  "context": "formal sentence / informal / question / etc.",
  "alternatives": [
    {"text": "ترجمة بديلة", "note": "أسلوب مختلف"}
  ]
}''';
    }

    try {
      final raw = await AiService.ask(prompt);
      if (raw.isEmpty) throw Exception('Empty response');
      return _parse(text, raw, reversed: reversed);
    } catch (_) {
      return TranslationHistoryEntry(
        sourceText: text,
        translatedText: reversed
            ? '(Server not connected)'
            : '(الخادم غير متصل)',
        detectedContext: null,
        alternatives: [],
        createdAt: DateTime.now(),
        reversed: reversed,
      );
    }
  }

  static Future<Map<String, String>> generatePhrase(String word) async {
    final lang = AppConfig.learningLang;
    final isGerman = lang == 'de';
    final prompt =
        '''You are a ${isGerman ? 'German' : 'English'} language teacher. Do the following for the word "$word":
1. ${isGerman ? 'If it is a noun, detect its article (der / die / das). Otherwise leave article empty.' : 'Leave article empty always.'}
2. Create a short, natural example sentence in ${isGerman ? 'German' : 'English'} using the word.
3. Translate that sentence to Arabic.

Respond ONLY in valid JSON (no markdown, no extra text):
{
  "article": "${isGerman ? 'der' : ''}",
  "de": "${isGerman ? 'German' : 'English'} sentence here",
  "ar": "الجملة بالعربية هنا"
}''';

    try {
      final raw = await AiService.ask(prompt);
      if (raw.isEmpty) throw Exception('Empty');

      var text = raw
          .trim()
          .replaceAll(RegExp(r'```json\s*'), '')
          .replaceAll(RegExp(r'```\s*'), '')
          .trim();
      final json = jsonDecode(text) as Map<String, dynamic>;
      return {
        'de': json['de'] as String? ?? '',
        'ar': json['ar'] as String? ?? '',
        'article': json['article'] as String? ?? '',
      };
    } catch (_) {
      return {'de': '', 'ar': '', 'article': ''};
    }
  }

  static Future<List<Map<String, String>>> generateBulkEntries(
    List<String> words,
  ) async {
    final wordList = words.map((w) => '"$w"').join(', ');
    final lang = AppConfig.learningLang;
    final isGerman = lang == 'de';
    final langLabel = isGerman ? 'German' : 'English';
    final prompt =
        '''You are a $langLabel-Arabic dictionary assistant. Process each of these $langLabel entries: $wordList

Rules for each entry:
1. ${isGerman ? 'If it is a SINGLE NOUN → detect its article (der / die / das). Otherwise leave "article" as empty string.' : 'Always leave "article" as empty string.'}
2. If it looks like a TYPO or misspelling → silently correct it and use the corrected form as "word".
3. If it is a PHRASE or MULTI-WORD EXPRESSION → leave "article" empty, translate the whole phrase naturally.
4. Translate to Arabic. Keep translation SHORT (1-4 words max).
5. Write a VERY SHORT example sentence in $langLabel (max 8 words).
6. Translate that example sentence to Arabic (keep it short too).

Respond ONLY in valid JSON array (no markdown, no extra text):
[
  {
    "word": "corrected or original entry",
    "article": "${isGerman ? 'die' : ''}",
    "translation": "الترجمة",
    "de": "Short $langLabel sentence.",
    "ar": "جملة قصيرة."
  }
]''';

    final raw = await AiService.ask(prompt);
    if (raw.isEmpty) throw Exception('Empty response');

    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'```json\s*'), '')
        .replaceAll(RegExp(r'```\s*'), '')
        .trim();

    final list = jsonDecode(cleaned) as List;
    return list
        .map(
          (e) => {
            'word': e['word'] as String? ?? '',
            'article': e['article'] as String? ?? '',
            'translation': e['translation'] as String? ?? '',
            'de': e['de'] as String? ?? '',
            'ar': e['ar'] as String? ?? '',
          },
        )
        .toList();
  }

  static TranslationHistoryEntry _parse(
    String source,
    String raw, {
    bool reversed = false,
  }) {
    try {
      var text = raw.trim();
      text = text
          .replaceAll(RegExp(r'```json\s*'), '')
          .replaceAll(RegExp(r'```\s*'), '')
          .trim();
      final json = jsonDecode(text) as Map<String, dynamic>;
      final alts = (json['alternatives'] as List? ?? [])
          .map((a) => _AltTranslation.fromJson(a as Map<String, dynamic>))
          .toList();
      return TranslationHistoryEntry(
        sourceText: source,
        translatedText: json['translation'] as String? ?? '—',
        detectedContext: json['context'] as String?,
        alternatives: alts,
        createdAt: DateTime.now(),
        reversed: reversed,
      );
    } catch (_) {
      return TranslationHistoryEntry(
        sourceText: source,
        translatedText: raw.length > 120 ? raw.substring(0, 120) : raw,
        createdAt: DateTime.now(),
        reversed: reversed,
      );
    }
  }

  static Future<List<TranslationHistoryEntry>> loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_historyKey);
      if (raw == null) return [];
      final list = jsonDecode(raw) as List;
      return list
          .map(
            (e) => TranslationHistoryEntry.fromJson(e as Map<String, dynamic>),
          )
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> addToHistory(TranslationHistoryEntry entry) async {
    final history = await loadHistory();
    history.removeWhere((e) => e.sourceText == entry.sourceText);
    history.insert(0, entry);
    final trimmed = history.take(50).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _historyKey,
      jsonEncode(trimmed.map((e) => e.toJson()).toList()),
    );
  }

  static Future<void> clearHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_historyKey);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TRANSLATOR SCREEN
// ─────────────────────────────────────────────────────────────────────────────

class TranslatorScreen extends StatefulWidget {
  const TranslatorScreen({super.key});

  @override
  State<TranslatorScreen> createState() => _TranslatorScreenState();
}

class _TranslatorScreenState extends State<TranslatorScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  final _inputCtrl = TextEditingController();
  TranslationHistoryEntry? _result;
  bool _translating = false;
  bool _reversed = false;
  List<TranslationHistoryEntry> _history = [];
  bool _savedToDictionary = false;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 3, vsync: this);
    _loadHistory();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _inputCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    final h = await TranslatorService.loadHistory();
    if (mounted) setState(() => _history = h);
  }

  void _swapLanguages() {
    setState(() {
      _reversed = !_reversed;
      _result = null;
      _savedToDictionary = false;
      if (_result != null) {
        _inputCtrl.text = _result!.translatedText;
      } else {
        _inputCtrl.clear();
      }
    });
  }

  Future<void> _translate() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _translating = true;
      _result = null;
      _savedToDictionary = false;
    });
    final result = await TranslatorService.translate(text, reversed: _reversed);
    await TranslatorService.addToHistory(result);
    await _loadHistory();
    if (mounted) {
      setState(() {
        _result = result;
        _translating = false;
      });
    }
  }

  Future<void> _openPhraseDialog(
    TranslationHistoryEntry entry, {
    bool autoGenerate = false,
  }) async {
    final deCtrl = TextEditingController();
    final arCtrl = TextEditingController();
    String detectedArticle = '';
    bool generating = autoGenerate;
    bool saved = false;

    await showDialog(
      context: context,
      barrierDismissible: !generating,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, setS) {
            if (generating && deCtrl.text.isEmpty) {
              TranslatorService.generatePhrase(entry.sourceText).then((result) {
                if (ctx.mounted) {
                  setS(() {
                    deCtrl.text = result['de'] ?? '';
                    arCtrl.text = result['ar'] ?? '';
                    detectedArticle = result['article'] ?? '';
                    generating = false;
                  });
                }
              });
            }

            final isGerman = AppConfig.learningLang == 'de';

            return AlertDialog(
              backgroundColor: cs.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              title: Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, color: cs.primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Phrase for "${entry.sourceText}"',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: double.maxFinite,
                child: generating
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${isGerman ? 'German' : 'English'} phrase',
                            style: TextStyle(
                              fontSize: 11,
                              color: cs.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: deCtrl,
                            maxLines: 2,
                            style: TextStyle(fontSize: 14, color: cs.onSurface),
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: cs.surfaceContainerHighest,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide.none,
                              ),
                              contentPadding: const EdgeInsets.all(12),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Arabic translation',
                            style: TextStyle(
                              fontSize: 11,
                              color: cs.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Directionality(
                            textDirection: TextDirection.rtl,
                            child: TextField(
                              controller: arCtrl,
                              maxLines: 2,
                              textDirection: TextDirection.rtl,
                              style: TextStyle(
                                fontSize: 14,
                                color: cs.onSurface,
                              ),
                              decoration: InputDecoration(
                                filled: true,
                                fillColor: cs.surfaceContainerHighest,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide.none,
                                ),
                                contentPadding: const EdgeInsets.all(12),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Center(
                            child: TextButton.icon(
                              onPressed: () {
                                setS(() => generating = true);
                                TranslatorService.generatePhrase(
                                  entry.sourceText,
                                ).then((result) {
                                  if (ctx.mounted) {
                                    setS(() {
                                      deCtrl.text = result['de'] ?? '';
                                      arCtrl.text = result['ar'] ?? '';
                                      detectedArticle = result['article'] ?? '';
                                      generating = false;
                                    });
                                  }
                                });
                              },
                              icon: const Icon(Icons.refresh_rounded, size: 16),
                              label: const Text(
                                'Regenerate',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
              actions: generating
                  ? []
                  : [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Cancel'),
                      ),
                      FilledButton.icon(
                        onPressed: () async {
                          final de = deCtrl.text.trim();
                          final ar = arCtrl.text.trim();
                          final tr = TranslationResult(
                            word: entry.sourceText,
                            arabicTranslation: entry.translatedText,
                            article: detectedArticle.isEmpty
                                ? null
                                : detectedArticle,
                            exampleSentence: de,
                            exampleSentenceArabic: ar,
                          );
                          await DictionaryService.saveEntry(tr);
                          saved = true;
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                        icon: const Icon(Icons.bookmark_rounded, size: 16),
                        label: const Text('Save to Dictionary'),
                        style: FilledButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ],
            );
          },
        );
      },
    );

    if (saved && mounted) {
      setState(() => _savedToDictionary = true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: const [
              Icon(Icons.check_circle, color: Colors.white, size: 16),
              SizedBox(width: 8),
              Text('Saved to dictionary!'),
            ],
          ),
          backgroundColor: Colors.green.shade700,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _copyResult() {
    if (_result == null) return;
    Clipboard.setData(
      ClipboardData(text: '${_result!.sourceText}\n${_result!.translatedText}'),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Row(
          children: [
            Icon(Icons.check_circle, color: Colors.white, size: 16),
            SizedBox(width: 8),
            Text('Copied!'),
          ],
        ),
        backgroundColor: Colors.green.shade700,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        duration: const Duration(seconds: 2),
      ),
    );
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
            Icon(Icons.translate_rounded, color: cs.primary, size: 22),
            const SizedBox(width: 8),
            const Text(
              'Translator',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
        actions: [
          if (_history.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: 'Clear history',
              onPressed: () async {
                await TranslatorService.clearHistory();
                await _loadHistory();
              },
            ),
        ],
        bottom: TabBar(
          controller: _tabCtrl,
          tabs: const [
            Tab(text: 'Translate'),
            Tab(text: 'History'),
            Tab(text: 'Bulk Add'),
          ],
          labelStyle: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: TabBarView(
        controller: _tabCtrl,
        children: [
          _buildTranslateTab(cs),
          _buildHistoryTab(cs),
          _BulkAddTab(cs: cs),
        ],
      ),
    );
  }

  // ── Translate Tab ─────────────────────────────────────────────────────────
  Widget _buildTranslateTab(ColorScheme cs) {
    final isGerman = AppConfig.learningLang == 'de';
    final learnFlag = isGerman ? '🇩🇪' : '🇬🇧';
    final learnLabel = isGerman ? 'German' : 'English';
    final sourceLang = _reversed
        ? const _LangBadge(flag: '🇪🇬', label: 'Arabic')
        : _LangBadge(flag: learnFlag, label: learnLabel);
    final targetLang = _reversed
        ? _LangBadge(flag: learnFlag, label: learnLabel)
        : const _LangBadge(flag: '🇪🇬', label: 'Arabic');

    final inputDirection = _reversed ? TextDirection.rtl : TextDirection.ltr;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              sourceLang,
              Expanded(
                child: Center(
                  child: AnimatedRotation(
                    turns: _reversed ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 300),
                    child: IconButton(
                      onPressed: _swapLanguages,
                      icon: Icon(
                        Icons.swap_horiz_rounded,
                        color: cs.primary,
                        size: 26,
                      ),
                      tooltip: 'Swap languages',
                    ),
                  ),
                ),
              ),
              targetLang,
            ],
          ),
          const SizedBox(height: 16),
          Container(
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                Directionality(
                  textDirection: inputDirection,
                  child: TextField(
                    controller: _inputCtrl,
                    maxLines: 5,
                    minLines: 3,
                    textDirection: inputDirection,
                    style: TextStyle(fontSize: 16, color: cs.onSurface),
                    decoration: InputDecoration(
                      hintText: _reversed
                          ? 'أدخل كلمة أو جملة عربية...'
                          : isGerman
                              ? 'Enter German word or sentence...'
                              : 'Enter English word or sentence...',
                      hintStyle: TextStyle(color: cs.onSurfaceVariant),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.all(16),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        icon: Icon(
                          Icons.clear_rounded,
                          color: cs.onSurfaceVariant,
                          size: 18,
                        ),
                        onPressed: () {
                          _inputCtrl.clear();
                          setState(() => _result = null);
                        },
                        tooltip: 'Clear',
                      ),
                      FilledButton.icon(
                        onPressed: _translating ? null : _translate,
                        icon: _translating
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.translate_rounded, size: 18),
                        label: Text(
                          _translating ? 'Translating…' : 'Translate',
                        ),
                        style: FilledButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          if (_result != null) _buildResultCard(_result!, cs),
        ],
      ),
    );
  }

  Widget _buildResultCard(TranslationHistoryEntry r, ColorScheme cs) {
    final resultDirection = r.reversed ? TextDirection.ltr : TextDirection.rtl;
    final isSingleWord = !r.sourceText.contains(' ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (r.detectedContext != null)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: cs.secondaryContainer.withOpacity(0.5),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              r.detectedContext!,
              style: TextStyle(fontSize: 11, color: cs.onSecondaryContainer),
            ),
          ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: cs.primaryContainer.withOpacity(0.25),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: cs.primary.withOpacity(0.3)),
          ),
          child: Column(
            crossAxisAlignment: r.reversed
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.end,
            children: [
              Directionality(
                textDirection: resultDirection,
                child: Text(
                  r.translatedText,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    color: cs.primary,
                    height: 1.5,
                  ),
                  textAlign: r.reversed ? TextAlign.left : TextAlign.right,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  IconButton(
                    icon: Icon(
                      Icons.copy_rounded,
                      size: 18,
                      color: cs.onSurfaceVariant,
                    ),
                    tooltip: 'Copy',
                    onPressed: _copyResult,
                    constraints: const BoxConstraints(),
                    padding: const EdgeInsets.all(6),
                  ),
                  const SizedBox(width: 4),
                  if (isSingleWord && !r.reversed) ...[
                    FilledButton.icon(
                      onPressed: _savedToDictionary
                          ? null
                          : () => _openPhraseDialog(r, autoGenerate: true),
                      icon: Icon(
                        _savedToDictionary
                            ? Icons.bookmark
                            : Icons.auto_awesome_rounded,
                        size: 16,
                      ),
                      label: Text(
                        _savedToDictionary ? 'Saved' : 'Make Phrase & Save',
                        style: const TextStyle(fontSize: 12),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: _savedToDictionary
                            ? Colors.green.withOpacity(0.2)
                            : null,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        if (r.alternatives.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            'Alternative translations',
            style: TextStyle(
              fontSize: 11,
              color: cs.onSurfaceVariant,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 8),
          ...r.alternatives.map(
            (alt) => Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Directionality(
                      textDirection: resultDirection,
                      child: Text(
                        alt.text,
                        style: TextStyle(
                          fontSize: 15,
                          color: cs.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    alt.note,
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  // ── History Tab ───────────────────────────────────────────────────────────
  Widget _buildHistoryTab(ColorScheme cs) {
    if (_history.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.history_rounded,
              size: 64,
              color: cs.onSurfaceVariant.withOpacity(0.4),
            ),
            const SizedBox(height: 16),
            Text(
              'No translations yet',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _history.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final entry = _history[i];
        final isSingleWord = !entry.sourceText.contains(' ');
        final isGerman = AppConfig.learningLang == 'de';
        final learnFlag = isGerman ? '🇩🇪' : '🇬🇧';
        final directionLabel = entry.reversed
            ? '🇪🇬→$learnFlag'
            : '$learnFlag→🇪🇬';

        return GestureDetector(
          onTap: () {
            _inputCtrl.text = entry.sourceText;
            setState(() {
              _result = entry;
              _reversed = entry.reversed;
              _savedToDictionary = false;
            });
            _tabCtrl.animateTo(0);
          },
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            entry.sourceText,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: cs.onSurface,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            directionLabel,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Directionality(
                        textDirection: entry.reversed
                            ? TextDirection.ltr
                            : TextDirection.rtl,
                        child: Text(
                          entry.translatedText,
                          style: TextStyle(
                            fontSize: 14,
                            color: cs.primary,
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (entry.detectedContext != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            entry.detectedContext!,
                            style: TextStyle(
                              fontSize: 10,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (isSingleWord && !entry.reversed)
                  IconButton(
                    icon: Icon(
                      Icons.auto_awesome_rounded,
                      size: 18,
                      color: cs.primary.withOpacity(0.7),
                    ),
                    tooltip: 'Make phrase & save',
                    constraints: const BoxConstraints(),
                    padding: const EdgeInsets.all(6),
                    onPressed: () =>
                        _openPhraseDialog(entry, autoGenerate: true),
                  )
                else
                  Icon(
                    Icons.north_west_rounded,
                    size: 16,
                    color: cs.onSurfaceVariant.withOpacity(0.5),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// BULK ADD TAB
// ─────────────────────────────────────────────────────────────────────────────

class _BulkAddTab extends StatefulWidget {
  final ColorScheme cs;
  const _BulkAddTab({required this.cs});

  @override
  State<_BulkAddTab> createState() => _BulkAddTabState();
}

class _BulkAddTabState extends State<_BulkAddTab> {
  final _inputCtrl = TextEditingController();
  List<BulkWordItem> _items = [];
  bool _processing = false;
  bool _committed = false;

  // Words imported from subtitle history that should be deleted
  // ONLY after a successful commit to dictionary
  List<String> _wordsToDeleteFromHistory = [];

  ColorScheme get cs => widget.cs;

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  List<String> _parseWords(String raw) {
    final seen = <String>{};
    return raw
        .split(',')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .where((l) => seen.add(l.toLowerCase()))
        .toList();
  }

  // ── Import from YouTube history ─────────────────────────────────────────

  Future<void> _openHistoryPicker() async {
    final history = await TranslationHistoryService.load();
    if (!mounted) return;

    if (history.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.info_outline_rounded, color: Colors.white, size: 16),
              SizedBox(width: 8),
              Text('No subtitle history found.'),
            ],
          ),
          backgroundColor: cs.secondary,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _HistoryPickerSheet(
        history: history,
        onImport: _importWords,
        // Store selected words for deferred deletion after commit
        onDelete: (words) {
          _wordsToDeleteFromHistory = words;
        },
      ),
    );
  }

  void _importWords(List<String> words) {
    final existing = _parseWords(
      _inputCtrl.text,
    ).map((w) => w.toLowerCase()).toSet();
    final toAdd = words
        .where((w) => !existing.contains(w.toLowerCase()))
        .toList();
    if (toAdd.isEmpty) return;

    final current = _inputCtrl.text.trim();
    final joined = toAdd.join(', ');
    _inputCtrl.text = current.isEmpty ? joined : '$current, $joined';
  }

  // ── Delete from subtitle history ────────────────────────────────────────

  Future<void> _deleteFromHistory(List<String> words) async {
    final history = await TranslationHistoryService.load();
    final wordSet = words.map((w) => w.toLowerCase()).toSet();
    final updated = history
        .where((e) => !wordSet.contains(e.word.toLowerCase()))
        .toList();

    await TranslationHistoryService.clear();
    for (final entry in updated) {
      await TranslationHistoryService.save(entry);
    }
  }

  // ── AI processing ───────────────────────────────────────────────────────

  Future<void> _processWords() async {
    final words = _parseWords(_inputCtrl.text);
    if (words.isEmpty) return;

    setState(() {
      _processing = true;
      _committed = false;
      _items = words.map((w) => BulkWordItem(word: w)).toList();
    });

    for (int i = 0; i < _items.length; i += 4) {
      final batchEnd = (i + 4).clamp(0, _items.length);
      final batchIndices = List.generate(batchEnd - i, (j) => i + j);
      final batchWords = batchIndices.map((idx) => _items[idx].word).toList();

      setState(() {
        for (final idx in batchIndices) {
          _items[idx].state = BulkItemState.loading;
        }
      });

      try {
        final results = await TranslatorService.generateBulkEntries(batchWords);
        if (!mounted) return;
        setState(() {
          for (int j = 0; j < results.length; j++) {
            final idx = i + j;
            if (idx >= _items.length) break;
            _items[idx]
              ..article = results[j]['article'] ?? ''
              ..arabicTranslation = results[j]['translation'] ?? ''
              ..exampleDe = results[j]['de'] ?? ''
              ..exampleAr = results[j]['ar'] ?? ''
              ..state = BulkItemState.done;
          }
        });
      } catch (e) {
        if (!mounted) return;
        setState(() {
          for (final idx in batchIndices) {
            _items[idx]
              ..errorMessage = e.toString()
              ..state = BulkItemState.error;
          }
        });
      }
    }

    if (mounted) setState(() => _processing = false);
  }

  // ── Retry failed ────────────────────────────────────────────────────────

  Future<void> _retryFailed() async {
    final failedIndexes = _items
        .asMap()
        .entries
        .where((e) => e.value.state == BulkItemState.error)
        .map((e) => e.key)
        .toList();
    if (failedIndexes.isEmpty) return;

    setState(() {
      for (final idx in failedIndexes) {
        _items[idx].state = BulkItemState.loading;
        _items[idx].errorMessage = null;
      }
      _processing = true;
    });

    for (int i = 0; i < failedIndexes.length; i += 4) {
      final batchEnd = (i + 4).clamp(0, failedIndexes.length);
      final batchIdxs = failedIndexes.sublist(i, batchEnd);
      final batchWords = batchIdxs.map((idx) => _items[idx].word).toList();

      try {
        final results = await TranslatorService.generateBulkEntries(batchWords);
        if (!mounted) return;
        setState(() {
          for (int j = 0; j < results.length; j++) {
            final idx = batchIdxs[j];
            _items[idx]
              ..article = results[j]['article'] ?? ''
              ..arabicTranslation = results[j]['translation'] ?? ''
              ..exampleDe = results[j]['de'] ?? ''
              ..exampleAr = results[j]['ar'] ?? ''
              ..state = BulkItemState.done;
          }
        });
      } catch (e) {
        if (!mounted) return;
        setState(() {
          for (final idx in batchIdxs) {
            _items[idx]
              ..errorMessage = e.toString()
              ..state = BulkItemState.error;
          }
        });
      }
    }

    if (mounted) setState(() => _processing = false);
  }

  // ── Commit ──────────────────────────────────────────────────────────────

  Future<void> _commitSelected() async {
    final toSave = _items
        .where((i) => i.selected && i.state == BulkItemState.done)
        .toList();

    int count = 0;
    for (final item in toSave) {
      final tr = TranslationResult(
        word: item.word,
        arabicTranslation: item.arabicTranslation,
        article: item.article.isEmpty ? null : item.article,
        exampleSentence: item.exampleDe,
        exampleSentenceArabic: item.exampleAr,
      );
      await DictionaryService.saveEntry(tr);
      count++;
    }

    if (!mounted) return;

    // ── Delete from subtitle history only after successful save ──────────
    if (_wordsToDeleteFromHistory.isNotEmpty) {
      final savedWordSet = toSave.map((i) => i.word.toLowerCase()).toSet();
      final toDelete = _wordsToDeleteFromHistory
          .where((w) => savedWordSet.contains(w.toLowerCase()))
          .toList();
      if (toDelete.isNotEmpty) await _deleteFromHistory(toDelete);
      _wordsToDeleteFromHistory = [];
    }

    setState(() => _committed = true);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle, color: Colors.white, size: 16),
            const SizedBox(width: 8),
            Text('$count word${count != 1 ? 's' : ''} saved to dictionary!'),
          ],
        ),
        backgroundColor: Colors.green.shade700,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  // ── Reset ───────────────────────────────────────────────────────────────

  void _reset() {
    setState(() {
      _items = [];
      _inputCtrl.clear();
      _processing = false;
      _committed = false;
      _wordsToDeleteFromHistory = [];
    });
  }

  // ── Copy failed ─────────────────────────────────────────────────────────

  void _copyFailedWords() {
    final failedItems = _items
        .where((i) => i.state == BulkItemState.error)
        .toList();
    if (failedItems.isEmpty) return;
    final text = failedItems.map((i) => i.word).join(', ');
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle, color: Colors.white, size: 16),
            const SizedBox(width: 8),
            Text(
              '${failedItems.length} failed word${failedItems.length != 1 ? 's' : ''} copied!',
            ),
          ],
        ),
        backgroundColor: Colors.orange.shade700,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // ── Edit dialog ─────────────────────────────────────────────────────────

  void _openEditDialog(int index) {
    final item = _items[index];
    final articleCtrl = TextEditingController(text: item.article);
    final translationCtrl = TextEditingController(text: item.arabicTranslation);
    final deCtrl = TextEditingController(text: item.exampleDe);
    final arCtrl = TextEditingController(text: item.exampleAr);
    final isGerman = AppConfig.learningLang == 'de';

    showDialog(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return AlertDialog(
          backgroundColor: cs.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(
            'Edit "${item.word}"',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isGerman) ...[
                  _dialogLabel('Article (der / die / das)', cs),
                  _dialogField(articleCtrl, cs),
                  const SizedBox(height: 12),
                ],
                _dialogLabel('Arabic translation', cs),
                Directionality(
                  textDirection: TextDirection.rtl,
                  child: _dialogField(
                    translationCtrl,
                    cs,
                    direction: TextDirection.rtl,
                  ),
                ),
                const SizedBox(height: 12),
                _dialogLabel('${isGerman ? 'German' : 'English'} example sentence', cs),
                _dialogField(deCtrl, cs, maxLines: 2),
                const SizedBox(height: 12),
                _dialogLabel('Arabic example sentence', cs),
                Directionality(
                  textDirection: TextDirection.rtl,
                  child: _dialogField(
                    arCtrl,
                    cs,
                    maxLines: 2,
                    direction: TextDirection.rtl,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                setState(() {
                  _items[index]
                    ..article = articleCtrl.text.trim()
                    ..arabicTranslation = translationCtrl.text.trim()
                    ..exampleDe = deCtrl.text.trim()
                    ..exampleAr = arCtrl.text.trim();
                });
                Navigator.pop(ctx);
              },
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
  }

  Widget _dialogLabel(String text, ColorScheme cs) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 11,
        color: cs.onSurfaceVariant,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _dialogField(
    TextEditingController ctrl,
    ColorScheme cs, {
    int maxLines = 1,
    TextDirection direction = TextDirection.ltr,
  }) => TextField(
    controller: ctrl,
    maxLines: maxLines,
    textDirection: direction,
    style: TextStyle(fontSize: 14, color: cs.onSurface),
    decoration: InputDecoration(
      filled: true,
      fillColor: cs.surfaceContainerHighest,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
      contentPadding: const EdgeInsets.all(12),
    ),
  );

  // ── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final hasItems = _items.isNotEmpty;
    final doneItems = _items.where((i) => i.state == BulkItemState.done);
    final failedItems = _items
        .where((i) => i.state == BulkItemState.error)
        .toList();
    final selectedCount = doneItems.where((i) => i.selected).length;
    final isGerman = AppConfig.learningLang == 'de';

    return Column(
      children: [
        if (!hasItems) ...[
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Header row with YouTube import button ──────────
                  Row(
                    children: [
                      Icon(
                        Icons.playlist_add_rounded,
                        color: cs.primary,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Bulk Add Words',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurface,
                        ),
                      ),
                      const Spacer(),
                      Tooltip(
                        message: 'Import from subtitle history',
                        child: InkWell(
                          onTap: _openHistoryPicker,
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFF0000).withOpacity(0.12),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(
                                  0xFFFF0000,
                                ).withOpacity(0.25),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.smart_display_rounded,
                                  size: 16,
                                  color: Color(0xFFFF0000),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  'From Videos',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: const Color(
                                      0xFFFF0000,
                                    ).withOpacity(0.9),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Paste ${isGerman ? 'German' : 'English'} words or phrases separated by commas.\nAI will translate each, generate ${isGerman ? 'an article and ' : ''}an example sentence, then you review before saving.',
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: TextField(
                      controller: _inputCtrl,
                      maxLines: 12,
                      minLines: 6,
                      style: TextStyle(fontSize: 15, color: cs.onSurface),
                      decoration: InputDecoration(
                        hintText: isGerman
                            ? 'Schule, Buch, Wie üblich, übernehmen, ...'
                            : 'school, book, as usual, take over, ...',
                        hintStyle: TextStyle(color: cs.onSurfaceVariant),
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.all(16),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _processWords,
                      icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                      label: const Text(
                        'Process with AI',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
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
        ] else ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Text(
                  '${_items.length} words',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
                const Spacer(),
                if (!_processing && !_committed) ...[
                  TextButton(
                    onPressed: () => setState(() {
                      for (final i in _items) {
                        if (i.state == BulkItemState.done) i.selected = true;
                      }
                    }),
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                    ),
                    child: const Text('All', style: TextStyle(fontSize: 12)),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      for (final i in _items) i.selected = false;
                    }),
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                    ),
                    child: const Text('None', style: TextStyle(fontSize: 12)),
                  ),
                  if (failedItems.isNotEmpty) ...[
                    TextButton.icon(
                      onPressed: _copyFailedWords,
                      icon: const Icon(
                        Icons.copy_rounded,
                        size: 14,
                        color: Colors.orange,
                      ),
                      label: Text(
                        'Copy ${failedItems.length} failed',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.orange,
                        ),
                      ),
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _processing ? null : _retryFailed,
                      icon: const Icon(
                        Icons.refresh_rounded,
                        size: 14,
                        color: Colors.red,
                      ),
                      label: Text(
                        'Retry ${failedItems.length}',
                        style: const TextStyle(fontSize: 12, color: Colors.red),
                      ),
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                      ),
                    ),
                  ],
                ],
                IconButton(
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  tooltip: 'Start over',
                  onPressed: _reset,
                  constraints: const BoxConstraints(),
                  padding: const EdgeInsets.all(6),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              itemCount: _items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, i) => _buildItemCard(_items[i], i),
            ),
          ),
          if (!_processing)
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
              decoration: BoxDecoration(
                color: cs.surface,
                border: Border(
                  top: BorderSide(color: cs.outline.withOpacity(0.15)),
                ),
              ),
              child: _committed
                  ? SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _reset,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text(
                          'Add More Words',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    )
                  : SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: selectedCount == 0 ? null : _commitSelected,
                        icon: const Icon(Icons.bookmark_add_rounded, size: 18),
                        label: Text(
                          selectedCount == 0
                              ? 'Select words to save'
                              : 'Save $selectedCount word${selectedCount != 1 ? 's' : ''} to Dictionary',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
            ),
        ],
      ],
    );
  }

  Widget _buildItemCard(BulkWordItem item, int index) {
    final isLoading = item.state == BulkItemState.loading;
    final isError = item.state == BulkItemState.error;
    final isDone = item.state == BulkItemState.done;
    final isPending = item.state == BulkItemState.pending;
    final isGerman = AppConfig.learningLang == 'de';

    Color borderColor = Colors.transparent;
    if (isDone && item.selected) borderColor = cs.primary.withOpacity(0.4);
    if (isError) borderColor = Colors.red.withOpacity(0.4);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: isDone && item.selected
            ? cs.primaryContainer.withOpacity(0.15)
            : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor, width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 28,
              child: isLoading
                  ? Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: cs.primary,
                        ),
                      ),
                    )
                  : isPending
                  ? Icon(
                      Icons.hourglass_empty_rounded,
                      size: 18,
                      color: cs.onSurfaceVariant,
                    )
                  : isError
                  ? const Icon(
                      Icons.error_outline_rounded,
                      size: 18,
                      color: Colors.red,
                    )
                  : Checkbox(
                      value: item.selected,
                      onChanged: _committed
                          ? null
                          : (v) => setState(() => item.selected = v ?? false),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (isDone && isGerman && item.article.isNotEmpty)
                        Text(
                          '${item.article} ',
                          style: TextStyle(
                            fontSize: 13,
                            color: _articleColor(item.article),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      Flexible(
                        child: Text(
                          item.word,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (isLoading)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Generating…',
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if (isPending)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Waiting…',
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if (isError) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        item.errorMessage ?? 'Failed to generate',
                        style: const TextStyle(fontSize: 11, color: Colors.red),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: GestureDetector(
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: item.word));
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('"${item.word}" copied!'),
                              backgroundColor: Colors.orange.shade700,
                              behavior: SnackBarBehavior.floating,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              duration: const Duration(seconds: 1),
                            ),
                          );
                        },
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.copy_rounded,
                              size: 12,
                              color: Colors.orange.shade400,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Copy word',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.orange.shade400,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (isDone) ...[
                    const SizedBox(height: 4),
                    Directionality(
                      textDirection: TextDirection.rtl,
                      child: Text(
                        item.arabicTranslation,
                        style: TextStyle(
                          fontSize: 14,
                          color: cs.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.exampleDe,
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                    Directionality(
                      textDirection: TextDirection.rtl,
                      child: Text(
                        item.exampleAr,
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (isDone && !_committed)
              IconButton(
                icon: Icon(
                  Icons.edit_outlined,
                  size: 16,
                  color: cs.onSurfaceVariant,
                ),
                tooltip: 'Edit',
                constraints: const BoxConstraints(),
                padding: const EdgeInsets.all(6),
                onPressed: () => _openEditDialog(index),
              ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// History Picker Bottom Sheet
// ─────────────────────────────────────────────────────────────────────────────

class _HistoryPickerSheet extends StatefulWidget {
  final List<SubtitleHistory> history;
  final void Function(List<String> words) onImport;
  final void Function(List<String> words) onDelete;

  const _HistoryPickerSheet({
    required this.history,
    required this.onImport,
    required this.onDelete,
  });

  @override
  State<_HistoryPickerSheet> createState() => _HistoryPickerSheetState();
}

class _HistoryPickerSheetState extends State<_HistoryPickerSheet> {
  final _searchCtrl = TextEditingController();
  late List<String> _allWords;
  final Set<String> _selected = {};
  String _query = '';

  @override
  void initState() {
    super.initState();
    final seen = <String>{};
    _allWords = widget.history
        .map((e) => e.word)
        .where((w) => w.isNotEmpty && seen.add(w.toLowerCase()))
        .toList();

    _searchCtrl.addListener(
      () => setState(() => _query = _searchCtrl.text.trim().toLowerCase()),
    );
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<String> get _filtered {
    if (_query.isEmpty) return _allWords;
    return _allWords.where((w) => w.toLowerCase().contains(_query)).toList();
  }

  void _toggle(String word) => setState(() {
    _selected.contains(word) ? _selected.remove(word) : _selected.add(word);
  });

  void _selectAll() => setState(() => _selected.addAll(_filtered));
  void _clearAll() => setState(() => _selected.clear());

  void _confirm() {
    final ordered = _allWords.where((w) => _selected.contains(w)).toList();
    widget.onImport(ordered);
    widget.onDelete(ordered);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = _filtered;
    final total = _selected.length;

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (ctx, scrollCtrl) {
        return Container(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              // ── Handle ────────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 4),
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outline.withOpacity(0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),

              // ── Header ────────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.smart_display_rounded,
                      size: 20,
                      color: Color(0xFFFF0000),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Subtitle History',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${_allWords.length}',
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: _selectAll,
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                      ),
                      child: const Text('All', style: TextStyle(fontSize: 12)),
                    ),
                    TextButton(
                      onPressed: _clearAll,
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                      ),
                      child: const Text('None', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),

              // ── Search bar ────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                child: TextField(
                  controller: _searchCtrl,
                  style: TextStyle(fontSize: 14, color: cs.onSurface),
                  decoration: InputDecoration(
                    hintText: 'Search words…',
                    hintStyle: TextStyle(
                      fontSize: 14,
                      color: cs.onSurfaceVariant,
                    ),
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: cs.onSurfaceVariant,
                    ),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: cs.onSurfaceVariant,
                            ),
                            onPressed: _searchCtrl.clear,
                          )
                        : null,
                    filled: true,
                    fillColor: cs.surfaceContainerHighest,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 8),

              // ── Word chips ────────────────────────────────────────
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Text(
                          'No results',
                          style: TextStyle(
                            color: cs.onSurfaceVariant,
                            fontSize: 14,
                          ),
                        ),
                      )
                    : SingleChildScrollView(
                        controller: scrollCtrl,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: filtered.map((word) {
                            final isSelected = _selected.contains(word);
                            return GestureDetector(
                              onTap: () => _toggle(word),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? cs.primaryContainer
                                      : cs.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isSelected
                                        ? cs.primary.withOpacity(0.5)
                                        : Colors.transparent,
                                    width: 1.5,
                                  ),
                                ),
                                child: Text(
                                  word,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: isSelected
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                                    color: isSelected
                                        ? cs.onPrimaryContainer
                                        : cs.onSurface,
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
              ),

              // ── Confirm button ────────────────────────────────────
              Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                decoration: BoxDecoration(
                  color: cs.surface,
                  border: Border(
                    top: BorderSide(color: cs.outline.withOpacity(0.15)),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (total > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              size: 13,
                              color: cs.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Selected words will be removed from history after you save to Dictionary.',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: cs.onSurfaceVariant,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: total == 0 ? null : _confirm,
                        icon: const Icon(Icons.download_done_rounded, size: 18),
                        label: Text(
                          total == 0
                              ? 'Select words to import'
                              : 'Import $total word${total != 1 ? 's' : ''}',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// HELPERS
// ─────────────────────────────────────────────────────────────────────────────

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

class _LangBadge extends StatelessWidget {
  final String flag;
  final String label;
  const _LangBadge({required this.flag, required this.label});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(flag, style: const TextStyle(fontSize: 18)),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: cs.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}