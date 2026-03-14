import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:ramotrainer/consts.dart';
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
  static const _storageKey = 'phrase_trainer_dictionary';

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
    final prompt =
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

    final url = Uri.parse(
        '${AppConfig.baseUrl}/v1beta/models/gemini-pro:generateContent');
    final body = jsonEncode({
      'contents': [
        {
          'parts': [
            {'text': prompt}
          ]
        }
      ]
    });

    try {
      final response = await http
          .post(url,
              headers: {
                'Content-Type': 'application/json',
                'Accept': 'application/json',
              },
              body: body)
          .timeout(const Duration(seconds: 30));

      if (response.statusCode != 200)
        throw Exception('HTTP ${response.statusCode}');

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final text = _extractText(data);
      if (text.isEmpty) throw Exception('Empty response');
      return _parseTranslation(word, text);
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

  static String _extractText(Map<String, dynamic> data) {
    try {
      final c = data['candidates'] as List?;
      if (c != null && c.isNotEmpty) {
        final p = c[0]['content']['parts'] as List?;
        if (p != null) {
          return p
              .whereType<Map>()
              .map((x) => x['text']?.toString() ?? '')
              .join()
              .trim();
        }
      }
    } catch (_) {}
    return '';
  }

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
      buffer.writeln('${i + 1}. $articlePrefix${e.word} — ${e.arabicTranslation}');
      buffer.writeln('   📝 ${e.exampleSentence}');
      buffer.writeln('   ${e.exampleSentenceArabic}');
      if (i < entries.length - 1) buffer.writeln();
    }
    return buffer.toString().trimRight();
  }
}

// ── Tappable Word Text Widget ─────────────────────────────────────────────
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
    final words = text.split(' ');
    return Wrap(
      spacing: 2,
      runSpacing: 6,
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
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
        decoration: BoxDecoration(
          color: _pressed ? cs.primary.withOpacity(0.2) : Colors.transparent,
          borderRadius: BorderRadius.circular(4),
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
  String? _error;

  @override
  void initState() {
    super.initState();
    _translate();
  }

  Future<void> _translate() async {
    try {
      final result = await DictionaryService.translate(widget.word);
      final alreadySaved = await DictionaryService.isInDictionary(widget.word);
      if (mounted) {
        setState(() {
          _result = result;
          _loading = false;
          _saved = alreadySaved;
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
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close, color: cs.onSurfaceVariant),
                ),
              ],
            ),
            const SizedBox(height: 12),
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
              Text('Error: $_error', style: const TextStyle(color: Colors.red))
            else if (_result != null) ...[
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
                  label: Text(
                      _saved ? 'Saved to Dictionary' : 'Save to Dictionary'),
                  style: FilledButton.styleFrom(
                    backgroundColor: _saved ? Colors.green : cs.primary,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Color _articleColor(String article, ColorScheme cs) {
    switch (article.toLowerCase()) {
      case 'der': return Colors.blue;
      case 'die': return Colors.pink;
      case 'das': return Colors.green;
      default: return cs.primary;
    }
  }
}

// ── Dictionary Screen ─────────────────────────────────────────────────────
class DictionaryScreen extends StatefulWidget {
  const DictionaryScreen({super.key});

  @override
  State<DictionaryScreen> createState() => _DictionaryScreenState();
}

class _DictionaryScreenState extends State<DictionaryScreen> {
  List<DictionaryEntry> _entries = [];
  bool _loading = true;
  String _search = '';

  bool _selectionMode = false;
  final Set<String> _selectedWords = {};

  // FAB expand state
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

  Future<void> _delete(String word) async {
    await DictionaryService.deleteEntry(word);
    await _load();
  }

  Future<void> _deleteSelected() async {
    await DictionaryService.deleteEntries(_selectedWords.toList());
    setState(() {
      _selectionMode = false;
      _selectedWords.clear();
    });
    await _load();
  }

  void _enterSelectionMode(String word) {
    setState(() {
      _selectionMode = true;
      _selectedWords.add(word);
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _selectionMode = false;
      _selectedWords.clear();
    });
  }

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

  void _selectAll() {
    setState(() {
      _selectedWords.addAll(_filtered.map((e) => e.word));
    });
  }

  void _copySelected() {
    final selected =
        _filtered.where((e) => _selectedWords.contains(e.word)).toList();
    final text = DictionaryService.formatEntriesForClipboard(selected);
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Text(
                '${selected.length} word${selected.length == 1 ? '' : 's'} copied!'),
          ],
        ),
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
      case 'der': return Colors.blue;
      case 'die': return Colors.pink;
      case 'das': return Colors.green;
      default: return Colors.grey;
    }
  }

  void _openCoach() {
    setState(() => _fabExpanded = false);
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const WordCoachScreen()),
    ).then((_) => _load()); // reload in case coach triggered dictionary changes
  }

  void _openTranslator() {
    setState(() => _fabExpanded = false);
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const TranslatorScreen()),
    ).then((_) => _load());
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final allSelected = _filtered.isNotEmpty &&
        _filtered.every((e) => _selectedWords.contains(e.word));

    return Scaffold(
      backgroundColor: cs.surface,

      // ── AppBar ────────────────────────────────────────────────────────────
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: _selectionMode
            ? IconButton(
                icon: const Icon(Icons.close),
                onPressed: _exitSelectionMode,
              )
            : null,
        title: _selectionMode
            ? Text('${_selectedWords.length} selected',
                style: const TextStyle(fontWeight: FontWeight.bold))
            : Row(children: [
                Icon(Icons.menu_book_rounded, color: cs.primary, size: 22),
                const SizedBox(width: 8),
                const Text('My Dictionary',
                    style: TextStyle(fontWeight: FontWeight.bold)),
              ]),
        actions: _selectionMode
            ? [
                TextButton(
                  onPressed: allSelected
                      ? () => setState(() => _selectedWords.clear())
                      : _selectAll,
                  child: Text(
                    allSelected ? 'Deselect All' : 'Select All',
                    style: TextStyle(color: cs.primary, fontSize: 13),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  tooltip: 'Delete selected',
                  onPressed: _selectedWords.isEmpty ? null : _deleteSelected,
                ),
                IconButton(
                  icon: Icon(Icons.copy_rounded, color: cs.primary),
                  tooltip: 'Copy selected',
                  onPressed: _selectedWords.isEmpty ? null : _copySelected,
                ),
                const SizedBox(width: 4),
              ]
            : [
                // ── Translator shortcut ───────────────────────────────────
                IconButton(
                  icon: Icon(Icons.translate_rounded, color: cs.primary),
                  tooltip: 'Translator',
                  onPressed: _openTranslator,
                ),
                // ── Coach shortcut ────────────────────────────────────────
                IconButton(
                  icon: Icon(Icons.school_rounded, color: cs.primary),
                  tooltip: 'Word Coach',
                  onPressed: _openCoach,
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Center(
                    child: Text(
                      '${_entries.length} words',
                      style:
                          TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                  ),
                ),
              ],
      ),

      // ── Body ──────────────────────────────────────────────────────────────
      body: Column(
        children: [
          // Search bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: TextField(
              onChanged: (v) => setState(() => _search = v),
              style: TextStyle(color: cs.onSurface),
              decoration: InputDecoration(
                hintText: 'Search words...',
                hintStyle: TextStyle(color: cs.onSurfaceVariant),
                prefixIcon:
                    Icon(Icons.search, color: cs.onSurfaceVariant, size: 20),
                filled: true,
                fillColor: cs.surfaceContainerHighest,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),

          // Article legend
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                _ArticlePill('der', Colors.blue),
                const SizedBox(width: 8),
                _ArticlePill('die', Colors.pink),
                const SizedBox(width: 8),
                _ArticlePill('das', Colors.green),
              ],
            ),
          ),
          const SizedBox(height: 8),

          // Selection hint banner
          if (_selectionMode)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withOpacity(0.5),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline, size: 15, color: cs.primary),
                  const SizedBox(width: 8),
                  Text(
                    'Tap cards to select · Copy or delete from toolbar',
                    style:
                        TextStyle(fontSize: 12, color: cs.onPrimaryContainer),
                  ),
                ],
              ),
            ),

          // ── Quick-launch banner (shown when no words saved yet) ───────────
          if (!_loading && _entries.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: _QuickLaunchCard(
                      icon: Icons.translate_rounded,
                      label: 'Translator',
                      color: Colors.teal,
                      onTap: _openTranslator,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _QuickLaunchCard(
                      icon: Icons.school_rounded,
                      label: 'Word Coach',
                      color: Colors.deepPurple,
                      onTap: _openCoach,
                    ),
                  ),
                ],
              ),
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
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, i) {
                          final entry = _filtered[i];
                          final isSelected =
                              _selectedWords.contains(entry.word);

                          return GestureDetector(
                            onLongPress: () {
                              if (!_selectionMode) {
                                _enterSelectionMode(entry.word);
                              }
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
                                              : Icons
                                                  .radio_button_unchecked,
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
                                                  .withOpacity(0.5),
                                        ),
                                      ),
                                      child: Text(
                                        entry.article!,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color:
                                              _articleColor(entry.article),
                                        ),
                                      ),
                                    ),
                                  if (entry.article != null)
                                    const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          entry.word,
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.bold,
                                            color: cs.onSurface,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          entry.exampleSentence,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: cs.onSurfaceVariant,
                                            fontStyle: FontStyle.italic,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Directionality(
                                    textDirection: TextDirection.rtl,
                                    child: Text(
                                      entry.arabicTranslation,
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                        color: cs.primary,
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
        ],
      ),

      // ── Floating Action Button (expandable) ───────────────────────────────
      floatingActionButton: _selectionMode
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Mini FABs — visible when expanded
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
                          onTap: _openTranslator,
                        ),
                        const SizedBox(height: 10),
                        _MiniFab(
                          icon: Icons.school_rounded,
                          label: 'Word Coach',
                          color: Colors.deepPurple,
                          onTap: _openCoach,
                        ),
                        const SizedBox(height: 10),
                      ],
                    ),
                  ),
                ),

                // Main FAB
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
      case 'der': return Colors.blue;
      case 'die': return Colors.pink;
      case 'das': return Colors.green;
      default: return Colors.grey;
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
                  icon: Icon(Icons.close, color: cs.onSurfaceVariant),
                ),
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
            Text(
              'Saved: ${_formatDate(entry.savedAt)}',
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  String _formatDate(DateTime dt) => '${dt.day}/${dt.month}/${dt.year}';
}