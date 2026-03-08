import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

// ─────────────────────────────────────────────────────────────────────────────
// PhraseExplainScreen
// ─────────────────────────────────────────────────────────────────────────────

class PhraseExplainScreen extends StatefulWidget {
  const PhraseExplainScreen({super.key, required this.phrase, required this.url});

  final String phrase;
  final String url;

  @override
  State<PhraseExplainScreen> createState() => _PhraseExplainScreenState();
}

class _PhraseExplainScreenState extends State<PhraseExplainScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  // ── state ────────────────────────────────────────────────────────────────
  _LoadState _meaningState = _LoadState.idle;
  _LoadState _grammarState = _LoadState.idle;

  String _meaningText = '';
  String _grammarText = '';

  String _meaningError = '';
  String _grammarError = '';

  // ── lifecycle ─────────────────────────────────────────────────────────────
  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);

    // Load meaning immediately
    _fetchMeaning();

    // Load grammar lazily: fires on both tap AND swipe to tab 1
    _tabs.addListener(_onTabChanged);
  }

  void _onTabChanged() {
    // addListener fires repeatedly during swipe animation;
    // !_tabs.indexIsChanging means the tab has fully settled
    if (_tabs.index == 1 && !_tabs.indexIsChanging && _grammarState == _LoadState.idle) {
      _fetchGrammar();
    }
  }

  @override
  void dispose() {
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    super.dispose();
  }

  // ── AI calls ──────────────────────────────────────────────────────────────

  Future<void> _fetchMeaning() async {
    setState(() {
      _meaningState = _LoadState.loading;
      _meaningError = '';
    });
    try {
      final result = await _ExplainService.explainMeaning(widget.phrase, widget.url);
      if (mounted) setState(() { _meaningText = result; _meaningState = _LoadState.done; });
    } catch (e) {
      if (mounted) setState(() { _meaningError = e.toString(); _meaningState = _LoadState.error; });
    }
  }

  Future<void> _fetchGrammar() async {
    setState(() {
      _grammarState = _LoadState.loading;
      _grammarError = '';
    });
    try {
      final result = await _ExplainService.explainGrammar(widget.phrase, widget.url);
      if (mounted) setState(() { _grammarText = result; _grammarState = _LoadState.done; });
    } catch (e) {
      if (mounted) setState(() { _grammarError = e.toString(); _grammarState = _LoadState.error; });
    }
  }

  // ── build ─────────────────────────────────────────────────────────────────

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
              'شرح العبارة',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
            ),
          ],
        ),
        bottom: TabBar(
          controller: _tabs,
          indicatorColor: cs.primary,
          labelColor: cs.primary,
          unselectedLabelColor: cs.onSurfaceVariant,
          tabs: const [
            Tab(icon: Icon(Icons.lightbulb_outline_rounded), text: 'المعنى والمفردات'),
            Tab(icon: Icon(Icons.account_tree_outlined), text: 'القواعد النحوية'),
          ],
        ),
      ),
      body: Column(
        children: [
          // ── phrase preview ──────────────────────────────────────────────
          _PhraseBanner(phrase: widget.phrase),
          // ── tab views ───────────────────────────────────────────────────
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                // Tab 0 — Meaning & vocabulary
                _ExplainTab(
                  state: _meaningState,
                  text: _meaningText,
                  error: _meaningError,
                  onRetry: _fetchMeaning,
                  emptyMessage: 'لا يوجد شرح بعد',
                ),
                // Tab 1 — Grammar
                _ExplainTab(
                  state: _grammarState,
                  text: _grammarText,
                  error: _grammarError,
                  onRetry: _fetchGrammar,
                  emptyMessage: 'لا توجد ملاحظات نحوية',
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
// Sub-widgets
// ─────────────────────────────────────────────────────────────────────────────

/// Shows the original phrase at the top of the screen.
class _PhraseBanner extends StatelessWidget {
  const _PhraseBanner({required this.phrase});

  final String phrase;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withOpacity(0.45),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.primary.withOpacity(0.3)),
      ),
      child: Text(
        phrase,
        style: TextStyle(
          fontSize: 15,
          color: cs.onSurface,
          height: 1.55,
          fontStyle: FontStyle.italic,
        ),
        textAlign: TextAlign.start,
      ),
    );
  }
}

/// A single tab: shows loading, error, or the AI-generated Arabic text.
class _ExplainTab extends StatelessWidget {
  const _ExplainTab({
    required this.state,
    required this.text,
    required this.error,
    required this.onRetry,
    required this.emptyMessage,
  });

  final _LoadState state;
  final String text;
  final String error;
  final VoidCallback onRetry;
  final String emptyMessage;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    switch (state) {
      case _LoadState.idle:
        return _centeredMessage(emptyMessage, cs);

      case _LoadState.loading:
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: cs.primary),
              const SizedBox(height: 16),
              Text(
                'جارٍ التحليل...',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
              ),
            ],
          ),
        );

      case _LoadState.error:
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline_rounded, color: cs.error, size: 48),
                const SizedBox(height: 12),
                Text(
                  'حدث خطأ أثناء الاتصال بالخادم',
                  style: TextStyle(
                      color: cs.onSurface,
                      fontSize: 16,
                      fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  error,
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('إعادة المحاولة'),
                ),
              ],
            ),
          ),
        );

      case _LoadState.done:
        if (text.trim().isEmpty) return _centeredMessage(emptyMessage, cs);
        return Directionality(
          textDirection: TextDirection.rtl,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            child: _ArabicTextCard(text: text),
          ),
        );
    }
  }

  Widget _centeredMessage(String msg, ColorScheme cs) => Center(
        child: Text(msg,
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 15)),
      );
}

/// Renders the Arabic explanation text with a styled card.
class _ArabicTextCard extends StatelessWidget {
  const _ArabicTextCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final sections = _parseSections(text);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: sections.map((s) {
        final isHeader = s.startsWith('##');
        final content = s.replaceFirst(RegExp(r'^##\s*'), '');

        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isHeader
                ? cs.primaryContainer.withOpacity(0.35)
                : cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
            border: isHeader
                ? Border.all(color: cs.primary.withOpacity(0.4))
                : null,
          ),
          child: Text(
            content,
            style: TextStyle(
              fontSize: isHeader ? 16 : 15,
              fontWeight: isHeader ? FontWeight.bold : FontWeight.normal,
              color: cs.onSurface,
              height: 1.7,
            ),
            textAlign: TextAlign.right,
          ),
        );
      }).toList(),
    );
  }

  /// Very simple parser: splits on numbered headings like "1." or "١."
  List<String> _parseSections(String raw) {
    final lines = raw.split('\n');
    final List<String> sections = [];
    final StringBuffer buf = StringBuffer();

    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;

      final isHeading = RegExp(r'^(\d+\.|[١٢٣٤٥٦٧٨٩٠]+\.|##|\*\*)').hasMatch(trimmed);

      if (isHeading && buf.isNotEmpty) {
        sections.add(buf.toString().trim());
        buf.clear();
      }
      buf.writeln(isHeading ? '## $trimmed' : trimmed);
    }
    if (buf.isNotEmpty) sections.add(buf.toString().trim());

    return sections.isEmpty ? [raw] : sections;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Service — Explain
// ─────────────────────────────────────────────────────────────────────────────

class _ExplainService {
  _ExplainService._();

 static Future<String> explainMeaning(String phrase, String url) async {
  final prompt =
      'أنت مدرس لغة بتشرح بالعامية المصرية البسيطة.\n\n'
      'اشرح الجملة دي لطالب بيتعلم:\n"$phrase"\n\n'
      '1. المعنى العام: اشرح معنى الجملة بالمصري البسيط\n'
      '2. الكلمات الصعبة: لو فيه كلمات صعبة، اشرحها بكلام سهل\n'
      '3. بتتقال امتى: امتى بنستخدم الجملة دي في الكلام\n\n'
      'اكتب بالعامية المصرية، وكأنك بتكلم صاحبك، من غير كلام رسمي أو معقد.';

  return _generate(prompt, url);
}

static Future<String> explainGrammar(String phrase, String url) async {
  final prompt =
      'أنت مدرس لغة بتشرح القواعد بالعامية المصرية البسيطة.\n\n'
      'حلل الجملة دي:\n"$phrase"\n\n'
      '1. نوع الجملة: إيه نوعها؟ (خبر / سؤال / أمر)\n'
      '2. الزمن: بتتكلم عن امتى؟ (دلوقتي / الماضي / المستقبل) وازاي اتعمل الزمن ده\n'
      '3. تركيب مهم: لو فيه حاجة في التركيب لازم يعرفها، اشرحها ببساطة\n'
      '4. نصيحة: قوله حاجة مهمة يفضل يعرفها عن الجملة دي\n\n'
      'اكتب بالعامية المصرية، وكأنك بتكلم صاحبك، من غير كلام رسمي أو معقد.';

  return _generate(prompt, url);
}
  static Future<String> _generate(String prompt, String url) async {
    final uri = Uri.parse('$url/v1beta/models/gemini-pro:generateContent');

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
          uri,
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 90));

    if (res.statusCode != 200) {
      throw Exception('Server error ${res.statusCode}');
    }

    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final text = _extractText(data);
    if (text.isEmpty) throw Exception('Empty AI response');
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
}

// ─────────────────────────────────────────────────────────────────────────────
// Helper enum
// ─────────────────────────────────────────────────────────────────────────────

enum _LoadState { idle, loading, done, error }