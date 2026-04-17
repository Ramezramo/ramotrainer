import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:ramotrainer/phrase_with_ten_words.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Models
// ─────────────────────────────────────────────────────────────────────────────

class _ErrorItem {
  final String original;
  final String corrected;
  final String explanation;

  const _ErrorItem({
    required this.original,
    required this.corrected,
    required this.explanation,
  });
}

class _CheckResult {
  final bool perfect;
  final String overallFeedback;
  final List<_ErrorItem> errors;
  final String? correctedSentence;

  const _CheckResult({
    required this.perfect,
    required this.overallFeedback,
    required this.errors,
    this.correctedSentence,
  });
}

// ─────────────────────────────────────────────────────────────────────────────
// Screen
// ─────────────────────────────────────────────────────────────────────────────

class SentenceCheckerScreen extends StatefulWidget {
  final String? initialText;
  final void Function(String text)? onLoadPhrase;
  const SentenceCheckerScreen({super.key, this.initialText, this.onLoadPhrase});

  @override
  State<SentenceCheckerScreen> createState() => _SentenceCheckerScreenState();
}

class _SentenceCheckerScreenState extends State<SentenceCheckerScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();

  bool _checking = false;
  _CheckResult? _result;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.initialText != null) {
      _controller.text = widget.initialText!;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  Map<String, dynamic> _extractJson(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'```json\s*'), '')
        .replaceAll(RegExp(r'```\s*'), '')
        .trim();
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start == -1 || end == -1) throw Exception('No JSON found');
    return jsonDecode(cleaned.substring(start, end + 1))
        as Map<String, dynamic>;
  }

  // ── AI call ───────────────────────────────────────────────────────────────

  Future<void> _checkSentence() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;

    _focus.unfocus();
    setState(() {
      _checking = true;
      _result = null;
      _error = null;
    });

    final lang = AppConfig.learningLang;
    final langLabel = lang == 'en' ? 'الإنجليزية' : 'الألمانية';
    final langNote = lang == 'en'
        ? 'افحص: القواعد، ترتيب الكلمات، الأفعال، الإملاء، الـ articles (a/an/the)'
        : 'افحص: القواعد، ترتيب الكلمات، الـ articles (der/die/das)، تصريف الأفعال، الإملاء';

    final prompt = '''
أنت مدرس $langLabel محترف بتصحح جمل لطالب مصري بيتعلم $langLabel.

الجملة اللي كتبها الطالب:
"$text"

مهمتك:
- $langNote
- لو الجملة صح تماماً أو مقبولة جداً: قول كده وامدحه بالعامية المصرية، من غير ما تشرح أي حاجة
- لو فيه أخطاء: اشرح كل خطأ بالعامية المصرية بشكل واضح وبسيط

قواعد مهمة:
- لو الجملة كويسة: "errors" يبقى array فاضي []
- لو فيه أخطاء: اذكر كل خطأ لوحده مع الجزء الغلط، التصحيح، وشرح بسيط بالعامية المصرية
- "correctedSentence": الجملة الصح الكاملة (بس لو فيه أخطاء، لو صح خليها null)
- "overallFeedback": جملة أو جملتين تلخص الموقف بالعامية المصرية

رد بـ JSON فقط (من غير markdown):
{
  "perfect": true | false,
  "overallFeedback": "...",
  "correctedSentence": "..." | null,
  "errors": [
    {
      "original": "الجزء الغلط من الجملة",
      "corrected": "التصحيح الصح",
      "explanation": "شرح بسيط بالعامية المصرية"
    }
  ]
}
''';

    try {
      final raw = await AiService.ask(prompt);
      final json = _extractJson(raw);

      final errors = (json['errors'] as List? ?? [])
          .map(
            (e) => _ErrorItem(
              original: (e['original'] as String?) ?? '',
              corrected: (e['corrected'] as String?) ?? '',
              explanation: (e['explanation'] as String?) ?? '',
            ),
          )
          .toList();

      if (mounted) {
        setState(() {
          _result = _CheckResult(
            perfect: (json['perfect'] as bool?) ?? errors.isEmpty,
            overallFeedback: (json['overallFeedback'] as String?) ?? '',
            errors: errors,
            correctedSentence: json['correctedSentence'] as String?,
          );
          _checking = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'حصل خطأ. جرب تاني. 🙏';
          _checking = false;
        });
      }
    }
  }

  void _reset() {
    setState(() {
      _result = null;
      _error = null;
      _controller.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  void _tryAgain() {
    setState(() {
      _result = null;
      _error = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  // ── Load into editor ──────────────────────────────────────────────────────

  void _loadIntoEditor() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    widget.onLoadPhrase?.call(text);
    Navigator.pop(context);
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final hasLoadableText = widget.onLoadPhrase != null &&
        _controller.text.trim().isNotEmpty;

    return Scaffold(
      backgroundColor: AppTokens.bgElevated,
      appBar: AppBar(
        backgroundColor: AppTokens.bgElevated,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_rounded,
            color: AppTokens.textPrimary,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: AppTokens.teal.withOpacity(0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.spellcheck_rounded,
                color: AppTokens.teal,
                size: 18,
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'Sentence Checker',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppTokens.textPrimary,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_note_rounded, color: AppTokens.teal),
            tooltip: 'Phrase Builder',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => PhraseBuilderScreen(
                  onLoadPhrase: (text) {
                    setState(() {
                      _controller.text = text;
                      _result = null;
                      _error = null;
                    });
                  },
                ),
              ),
            ),
          ),
          if (_result != null || _controller.text.isNotEmpty)
            TextButton.icon(
              onPressed: _reset,
              icon: const Icon(
                Icons.refresh_rounded,
                size: 15,
                color: AppTokens.teal,
              ),
              label: const Text(
                'Clear',
                style: TextStyle(fontSize: 12, color: AppTokens.teal),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Instruction banner ───────────────────────────────
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTokens.teal.withOpacity(0.07),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTokens.teal.withOpacity(0.2),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          size: 16,
                          color: AppTokens.teal,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                           AppConfig.learningLang == 'en'
                                ? 'اكتب جملة إنجليزية وهصححلك فيها الأخطاء بالعامية المصرية.'
                                : 'اكتب جملة ألمانية وهصححلك فيها الأخطاء بالعامية المصرية.',
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppTokens.teal,
                              height: 1.5,
                            ),
                            textDirection: TextDirection.rtl,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // ── Input ────────────────────────────────────────────
                  _SectionLabel(
                    icon: Icons.edit_rounded,
                    label: 'Your German Sentence',
                    color: AppTokens.textSecondary,
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _controller,
                    focusNode: _focus,
                    maxLines: 4,
                    minLines: 3,
                    enabled: !_checking && _result == null,
                    style: const TextStyle(
                      fontSize: 15,
                      color: AppTokens.textPrimary,
                      height: 1.6,
                    ),
                    decoration: InputDecoration(
                      hintText: AppConfig.learningLang == 'en'
                          ? 'e.g. I went to the store yesterday…'
                          : 'z.B. Ich gehe heute in die Schule…',
                      hintStyle: const TextStyle(
                        fontSize: 14,
                        color: AppTokens.textMuted,
                      ),
                      filled: true,
                      fillColor: AppTokens.bgElevated,
                      contentPadding: const EdgeInsets.all(14),
                      suffixIcon: _controller.text.isNotEmpty
                          ? Align(
                              alignment: Alignment.topRight,
                              widthFactor: 1,
                              heightFactor: 1,
                              child: Padding(
                                padding: const EdgeInsets.only(
                                  top: 8,
                                  right: 6,
                                ),
                                child: GestureDetector(
                                  onTap: () {
                                    _controller.clear();
                                    setState(() {
                                      _result = null;
                                      _error = null;
                                    });
                                    _focus.requestFocus();
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: BoxDecoration(
                                      color: AppTokens.textMuted.withOpacity(
                                        0.15,
                                      ),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.close_rounded,
                                      size: 14,
                                      color: AppTokens.textMuted,
                                    ),
                                  ),
                                ),
                              ),
                            )
                          : null,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 16),

                  // ── Loading ──────────────────────────────────────────
                  if (_checking) const _CheckingCard(),

                  // ── Error ────────────────────────────────────────────
                  if (_error != null)
                    _ErrorBanner(message: _error!, onRetry: _checkSentence),

                  // ── Result ───────────────────────────────────────────
                  if (_result != null)
                    _ResultCard(
                      result: _result!,
                      originalText: _controller.text.trim(),
                      onTryAgain: _tryAgain,
                      onApplyFix: (original, corrected) {
                        setState(() {
                          _controller.text = _controller.text
                              .replaceFirst(original, corrected);
                        });
                      },
                    ),
                ],
              ),
            ),
          ),

          // ── Bottom bar ───────────────────────────────────────────────
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // ── Load into Editor — visible whenever there's text ─────
              if (hasLoadableText)
                InkWell(
                  onTap: _loadIntoEditor,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: AppTokens.accent.withOpacity(0.06),
                      border: Border(
                        top: BorderSide(color: AppTokens.border),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.input_rounded,
                          size: 15,
                          color: AppTokens.accent,
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'Load into Editor & Train',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppTokens.accent,
                          ),
                        ),
                        const Spacer(),
                        Icon(
                          Icons.arrow_forward_ios_rounded,
                          size: 11,
                          color: AppTokens.accent.withOpacity(0.5),
                        ),
                      ],
                    ),
                  ),
                ),

              // ── Check button — hidden once result is shown ───────────
              if (_result == null)
                _BottomBar(
                  checking: _checking,
                  enabled: !_checking && _controller.text.trim().isNotEmpty,
                  onTap: _checkSentence,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sub-widgets
// ─────────────────────────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  const _SectionLabel({
    required this.icon,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: color,
            letterSpacing: 0.5,
          ),
        ),
      ],
    );
  }
}

// ── Checking card ─────────────────────────────────────────────────────────────

class _CheckingCard extends StatelessWidget {
  const _CheckingCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTokens.bgElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTokens.border),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: AppTokens.teal,
            ),
          ),
          const SizedBox(width: 14),
          Text(
            'بيفحص جملتك…',
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppTokens.textPrimary,
            ),
            textDirection: TextDirection.rtl,
          ),
        ],
      ),
    );
  }
}

// ── Error banner ──────────────────────────────────────────────────────────────

class _ErrorBanner extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorBanner({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.red.withOpacity(0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.red.withOpacity(0.2)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, color: Colors.red, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 13,
                color: AppTokens.textPrimary,
              ),
              textDirection: TextDirection.rtl,
            ),
          ),
          TextButton(
            onPressed: onRetry,
            child: const Text(
              'Retry',
              style: TextStyle(color: AppTokens.teal, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Result card ───────────────────────────────────────────────────────────────

class _ResultCard extends StatelessWidget {
  final _CheckResult result;
  final String originalText;
  final VoidCallback onTryAgain;
  final void Function(String original, String corrected) onApplyFix;

  const _ResultCard({
    required this.result,
    required this.originalText,
    required this.onTryAgain,
    required this.onApplyFix,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Header ────────────────────────────────────────────────────
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: result.perfect
                ? Colors.green.withOpacity(0.08)
                : Colors.red.withOpacity(0.07),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: result.perfect
                  ? Colors.green.withOpacity(0.35)
                  : Colors.red.withOpacity(0.25),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: result.perfect
                      ? Colors.green.withOpacity(0.15)
                      : Colors.red.withOpacity(0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  result.perfect
                      ? Icons.check_circle_rounded
                      : Icons.cancel_rounded,
                  color: result.perfect ? Colors.green : Colors.red,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      result.perfect
                          ? 'ممتاز! الجملة صح 🎉'
                          : 'فيه أخطاء في الجملة',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: result.perfect ? Colors.green : Colors.red,
                      ),
                      textDirection: TextDirection.rtl,
                    ),
                    if (result.overallFeedback.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        result.overallFeedback,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTokens.textPrimary,
                          height: 1.55,
                        ),
                        textDirection: TextDirection.rtl,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),

        // ── Corrected sentence ────────────────────────────────────────
        if (!result.perfect && result.correctedSentence != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTokens.teal.withOpacity(0.07),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTokens.teal.withOpacity(0.25)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.auto_fix_high_rounded,
                      size: 14,
                      color: AppTokens.teal,
                    ),
                    const SizedBox(width: 6),
                    const Text(
                      'الجملة الصح',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppTokens.teal,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  originalText,
                  style: TextStyle(
                    fontSize: 13,
                    color: AppTokens.textMuted,
                    decoration: TextDecoration.lineThrough,
                    decorationColor: Colors.red.withOpacity(0.6),
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  result.correctedSentence!,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppTokens.teal,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],

        // ── Error breakdown ───────────────────────────────────────────
        if (result.errors.isNotEmpty) ...[
          const SizedBox(height: 12),
          _SectionLabel(
            icon: Icons.warning_amber_rounded,
            label:
                '${result.errors.length} ${result.errors.length == 1 ? 'Error' : 'Errors'} Found',
            color: Colors.orange,
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: AppTokens.bgElevated,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTokens.border),
            ),
            child: Column(
              children: result.errors.asMap().entries.map((entry) {
                final i = entry.key;
                final err = entry.value;
                final isLast = i == result.errors.length - 1;
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.red.withOpacity(0.1),
                                  borderRadius: BorderRadius.circular(7),
                                  border: Border.all(
                                    color: Colors.red.withOpacity(0.3),
                                  ),
                                ),
                                child: Text(
                                  err.original,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.red,
                                    decoration: TextDecoration.lineThrough,
                                  ),
                                ),
                              ),
                              const Icon(
                                Icons.arrow_forward_rounded,
                                size: 14,
                                color: AppTokens.textMuted,
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.green.withOpacity(0.1),
                                  borderRadius: BorderRadius.circular(7),
                                  border: Border.all(
                                    color: Colors.green.withOpacity(0.3),
                                  ),
                                ),
                                child: Text(
                                  err.corrected,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.green,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppTokens.bgElevated,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppTokens.border),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '💬 ',
                                  style: TextStyle(fontSize: 12),
                                ),
                                Expanded(
                                  child: Text(
                                    err.explanation,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: AppTokens.textPrimary,
                                      height: 1.5,
                                    ),
                                    textDirection: TextDirection.rtl,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: () =>
                                  onApplyFix(err.original, err.corrected),
                              icon: const Icon(
                                Icons.auto_fix_high_rounded,
                                size: 14,
                                color: AppTokens.teal,
                              ),
                              label: const Text(
                                'Apply Fix',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppTokens.teal,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              style: TextButton.styleFrom(
                                backgroundColor:
                                    AppTokens.teal.withOpacity(0.08),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 6),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  side: BorderSide(
                                      color: AppTokens.teal.withOpacity(0.25)),
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!isLast)
                      const Divider(
                        height: 1,
                        indent: 14,
                        endIndent: 14,
                        color: AppTokens.border,
                      ),
                  ],
                );
              }).toList(),
            ),
          ),
        ],

        const SizedBox(height: 16),

        // ── Try again button ──────────────────────────────────────────
        OutlinedButton.icon(
          onPressed: onTryAgain,
          icon: const Icon(Icons.edit_rounded, size: 16, color: AppTokens.teal),
          label: const Text(
            'Edit & Try Again',
            style: TextStyle(color: AppTokens.teal, fontSize: 14),
          ),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 13),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            side: BorderSide(color: AppTokens.teal.withOpacity(0.4)),
          ),
        ),
      ],
    );
  }
}

// ── Bottom bar ────────────────────────────────────────────────────────────────

class _BottomBar extends StatelessWidget {
  final bool checking;
  final bool enabled;
  final VoidCallback onTap;
  const _BottomBar({
    required this.checking,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      decoration: const BoxDecoration(
        color: AppTokens.bgElevated,
        border: Border(top: BorderSide(color: AppTokens.border)),
      ),
      child: SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: enabled ? onTap : null,
          icon: const Icon(Icons.spellcheck_rounded, size: 18),
          label: Text(
            checking ? 'Checking…' : 'Check My Sentence',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTokens.teal,
            foregroundColor: Colors.white,
            disabledBackgroundColor: AppTokens.teal.withOpacity(0.3),
            disabledForegroundColor: Colors.white60,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            elevation: 0,
          ),
        ),
      ),
    );
  }
}

// use the static language var in here and i want to only handle the prompts if english or german give me the edit and the old one should i update with

// ```dart
// class AppConfig {
//   AppConfig._();
//   static String baseUrl = 'http://192.168.1.8:8080';
//   static const String modelName = 'gemini-pro';
//   static const _kUrlKey = 'server_base_url';
// // ── Learning language ────────────────────────────────────────────────────────
// static const _kLearningLang = 'learning_lang';
// static String learningLang = 'de'; // 'de' | 'en'

// static Future<void> loadLearningLang() async {
//   final prefs = await SharedPreferences.getInstance();
//   learningLang = prefs.getString(_kLearningLang) ?? 'de';
// }


// static Future<void> saveLearningLang(String lang) async {
//   learningLang = lang; // ← update static field immediately
//   final prefs = await SharedPreferences.getInstance();
//   await prefs.setString('learning_lang', lang);
// }
//   static Future<void> loadSavedUrl() async {
//     final prefs = await SharedPreferences.getInstance();
//     final saved = prefs.getString(_kUrlKey);
//     if (saved != null && saved.isNotEmpty) baseUrl = saved;
//   }

//   static Future<void> saveUrl(String url) async {
//     baseUrl = url;
//     final prefs = await SharedPreferences.getInstance();
//     await prefs.setString(_kUrlKey, url);
//   }
// }




// ```