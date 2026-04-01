import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/dictionary_service.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ══════════════════════════════════════════════════════════════════════════════
// Data model — no pronunciation field
// ══════════════════════════════════════════════════════════════════════════════
class GermanExpression {
  final String german;
  final String arabic;
  bool isFavorite;
  bool isLearned;

  GermanExpression({
    required this.german,
    required this.arabic,
    this.isFavorite = false,
    this.isLearned = false,
  });

  factory GermanExpression.fromJson(Map<String, dynamic> j) =>
      GermanExpression(
        german: j['german'] ?? '',
        arabic: j['arabic'] ?? '',
      );
}

// ══════════════════════════════════════════════════════════════════════════════
// Main screen
// ══════════════════════════════════════════════════════════════════════════════
class HowToSay extends StatefulWidget {
  const HowToSay({super.key});

  @override
  State<HowToSay> createState() => _HowToSayState();
}

class _HowToSayState extends State<HowToSay> {
  final _ctrl = TextEditingController();

  bool _loading = false;
  String? _errorMessage;
  List<GermanExpression> _results = [];
  List<String> _history = [];

  static const _historyKey = 'german_expression_history';

  final List<String> _suggestions = [
    'ana saiid jiddan',
    'urid talab qahwa',
    'kayfa aatazir',
    'ash3ur bil-ta3ab',
    'urid almusa3ada',
    'ana khaif',
    'shukran jazilan',
    'lam afham, mumkin tukarrir',
    'urid an uwaddi3 shakhsan',
    'ana fakhir bi-nafsi',
  ];

  // Arabic display labels matching suggestions order
  final List<String> _suggestionLabels = [
    'انا سعيد جداً',
    'اريد طلب قهوة',
    'كيف اعتذر؟',
    'اشعر بالتعب',
    'اريد المساعدة',
    'انا خائف',
    'شكراً جزيلاً',
    'لم افهم، ممكن تكرر؟',
    'اريد ان اودع شخصاً',
    'انا فخور بنفسي',
  ];

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _history = prefs.getStringList(_historyKey) ?? []);
  }

  Future<void> _saveHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_historyKey, _history);
  }

  Future<void> _clearHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_historyKey);
    if (mounted) setState(() => _history = []);
  }

  // ══════════════════════════════════════════════════════════════════════════
  // AI call
  // ══════════════════════════════════════════════════════════════════════════
  Future<void> _generate() async {
    final input = _ctrl.text.trim();
    if (input.isEmpty) return;
    setState(() {
      _loading = true;
      _errorMessage = null;
      _results = [];
    });
    try {
      final prompt =
          'You are a German language assistant for Arabic speakers.\n'
          'The user writes what they want to express (in any language).\n'
          'Return exactly 5 German sentences that express it naturally.\n'
          'Mix formal and casual styles.\n'
          'For each sentence provide:\n'
          '  - german: the German sentence\n'
          '  - arabic: its accurate Arabic translation\n'
          'Reply ONLY with a pure JSON array, no extra text, no markdown:\n'
          '[\n'
          '  { "german": "...", "arabic": "..." }\n'
          ']\n'
          'User request: $input';

      final raw = await AiService.ask(prompt);
      final cleaned =
          raw.trim().replaceAll(RegExp(r'```json|```'), '').trim();
      final List<dynamic> parsed = jsonDecode(cleaned);
      final expressions = parsed
          .map((e) => GermanExpression.fromJson(e as Map<String, dynamic>))
          .toList();

      if (!_history.contains(input)) {
        _history.insert(0, input);
        if (_history.length > 20) _history = _history.sublist(0, 20);
        await _saveHistory();
      }

      if (mounted) setState(() => _results = expressions);
    } catch (e) {
      if (mounted) {
        setState(
            () => _errorMessage = 'حدث خطأ، يرجى المحاولة مرة أخرى');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // History bottom sheet
  // ══════════════════════════════════════════════════════════════════════════
  void _showHistory() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTokens.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text(
                    'السجل',
                    style: TextStyle(
                      color: AppTokens.textPrimary,
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                  const Spacer(),
                  if (_history.isNotEmpty)
                    TextButton(
                      onPressed: () {
                        _clearHistory();
                        Navigator.pop(ctx);
                      },
                      child: const Text(
                        'مسح السجل',
                        style: TextStyle(
                            color: Colors.redAccent, fontSize: 12),
                      ),
                    ),
                ],
              ),
              const Divider(color: AppTokens.border),
              if (_history.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(
                      'لا يوجد سجل بعد',
                      style: TextStyle(
                          color: AppTokens.textMuted, fontSize: 14),
                    ),
                  ),
                )
              else
                Expanded(
                  child: ListView.separated(
                    itemCount: _history.length,
                    separatorBuilder: (_, __) =>
                        const Divider(color: AppTokens.border, height: 1),
                    itemBuilder: (_, i) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.history_rounded,
                          color: AppTokens.textMuted, size: 18),
                      title: Text(
                        _history[i],
                        style: const TextStyle(
                            color: AppTokens.textSecondary,
                            fontSize: 14),
                      ),
                      onTap: () {
                        _ctrl.text = _history[i];
                        Navigator.pop(ctx);
                        _generate();
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // Build
  // ══════════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppTokens.bgDeep,
        appBar: AppBar(
          backgroundColor: AppTokens.bgDeep,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_rounded,
                color: AppTokens.textPrimary, size: 18),
            onPressed: () => Navigator.pop(context),
          ),
          title: const Text(
            'تعلم التعبير بالألمانية',
            style: TextStyle(
              color: AppTokens.textPrimary,
              fontWeight: FontWeight.w700,
              fontSize: 17,
            ),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.history_rounded,
                  color: AppTokens.textMuted, size: 22),
              onPressed: _showHistory,
            ),
          ],
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Input field ───────────────────────────────────────────────
              Container(
                decoration: BoxDecoration(
                  color: AppTokens.bgCard,
                  borderRadius:
                      BorderRadius.circular(AppTokens.radiusMd),
                  border: Border.all(color: AppTokens.border),
                ),
                child: TextField(
                  controller: _ctrl,
                  textDirection: TextDirection.rtl,
                  maxLines: 4,
                  minLines: 2,
                  style: const TextStyle(
                      color: AppTokens.textPrimary,
                      fontSize: 15,
                      height: 1.6),
                  decoration: const InputDecoration(
                    contentPadding: EdgeInsets.all(14),
                    border: InputBorder.none,
                    hintText: 'اكتب ما تريد قوله او التعبير عنه...',
                    hintStyle: TextStyle(
                        color: AppTokens.textMuted, fontSize: 14),
                    hintTextDirection: TextDirection.rtl,
                  ),
                ),
              ),

              const SizedBox(height: 10),

              // ── Quick suggestions ─────────────────────────────────────────
              SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  reverse: true,
                  itemCount: _suggestionLabels.length,
                  separatorBuilder: (_, __) =>
                      const SizedBox(width: 6),
                  itemBuilder: (_, i) => GestureDetector(
                    onTap: () {
                      _ctrl.text = _suggestionLabels[i];
                      _generate();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: AppTokens.accent.withOpacity(0.10),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                            color:
                                AppTokens.accent.withOpacity(0.25)),
                      ),
                      child: Text(
                        _suggestionLabels[i],
                        style: const TextStyle(
                          color: AppTokens.accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 12),

              // ── Generate button ───────────────────────────────────────────
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: _loading ? null : _generate,
                  icon: _loading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white),
                        )
                      : const Icon(
                          Icons.auto_awesome_rounded,
                          size: 18),
                  label: Text(
                    _loading
                        ? 'جاري التوليد...'
                        : 'توليد الجمل بالالمانية',
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTokens.accent,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(AppTokens.radiusMd),
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 20),

              // ── Error ─────────────────────────────────────────────────────
              if (_errorMessage != null)
                Center(
                  child: Text(
                    _errorMessage!,
                    style: const TextStyle(
                        color: Colors.redAccent, fontSize: 14),
                  ),
                ),

              // ── Results ───────────────────────────────────────────────────
              if (_results.isNotEmpty) ...[
                const Text(
                  'الجمل المقترحة',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: AppTokens.textMuted,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 10),
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: _results.length,
                  separatorBuilder: (_, __) =>
                      const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final expr = _results[i];
                    return _ExpressionCard(
                      key: ValueKey(i),
                      expression: expr,
                      onFavoriteToggle: () => setState(
                          () => expr.isFavorite = !expr.isFavorite),
                      onLearnedToggle: () {
                        setState(
                            () => expr.isLearned = !expr.isLearned);
                        if (expr.isLearned) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: const Text(
                                'تم حفظ الجملة',
                                textDirection: TextDirection.rtl,
                              ),
                              backgroundColor: AppTokens.accent
                                  .withOpacity(0.85),
                              duration:
                                  const Duration(seconds: 2),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      },
                      onCopy: () {
                        Clipboard.setData(
                            ClipboardData(text: expr.german));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'تم نسخ الجملة',
                              textDirection: TextDirection.rtl,
                            ),
                            duration: Duration(seconds: 1),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Expression card — top half tappable for translation, buttons independent
// ══════════════════════════════════════════════════════════════════════════════
class _ExpressionCard extends StatefulWidget {
  final GermanExpression expression;
  final VoidCallback onFavoriteToggle;
  final VoidCallback onLearnedToggle;
  final VoidCallback onCopy;

  const _ExpressionCard({
    super.key,
    required this.expression,
    required this.onFavoriteToggle,
    required this.onLearnedToggle,
    required this.onCopy,
  });

  @override
  State<_ExpressionCard> createState() => _ExpressionCardState();
}

class _ExpressionCardState extends State<_ExpressionCard> {
  bool _showTranslation = false;

  @override
  Widget build(BuildContext context) {
    final expr = widget.expression;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: expr.isLearned
            ? AppTokens.accent.withOpacity(0.07)
            : AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(
          color: expr.isLearned
              ? AppTokens.accent.withOpacity(0.3)
              : AppTokens.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Top section: tap to reveal translation ────────────────────────
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () =>
                setState(() => _showTranslation = !_showTranslation),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // German sentence
                  TappableWordText(
                    text: expr.german,
                    style: const TextStyle(
                      color: AppTokens.textPrimary,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  // Translation or hint
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    child: _showTranslation
                        ? Container(
                            key: const ValueKey('show'),
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: AppTokens.accent.withOpacity(0.08),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              expr.arabic,
                              textDirection: TextDirection.rtl,
                              style: const TextStyle(
                                color: AppTokens.textSecondary,
                                fontSize: 14,
                                height: 1.5,
                              ),
                            ),
                          )
                        : Align(
                            key: const ValueKey('hint'),
                            alignment: AlignmentDirectional.centerStart,
                            child: const Text(
                              'اضغط لرؤية الترجمة',
                              textDirection: TextDirection.rtl,
                              style: TextStyle(
                                color: AppTokens.textMuted,
                                fontSize: 11,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),

          const Divider(color: AppTokens.border, height: 1),

          // ── Bottom action bar — each button is its own InkWell ────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: Row(
              children: [
                // Copy button
                _ActionButton(
                  icon: Icons.copy_rounded,
                  label: 'نسخ',
                  active: false,
                  onTap: widget.onCopy,
                ),
                const SizedBox(width: 8),
                // Learned button
                _ActionButton(
                  icon: expr.isLearned
                      ? Icons.check_circle_rounded
                      : Icons.check_circle_outline_rounded,
                  label: expr.isLearned ? 'تم الحفظ' : 'حفظت',
                  active: expr.isLearned,
                  onTap: widget.onLearnedToggle,
                ),
                const Spacer(),
                // Favorite button
                InkWell(
                  onTap: widget.onFavoriteToggle,
                  borderRadius: BorderRadius.circular(20),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: Icon(
                        expr.isFavorite
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        key: ValueKey(expr.isFavorite),
                        color: expr.isFavorite
                            ? Colors.redAccent
                            : AppTokens.textMuted,
                        size: 22,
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
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Small action button
// ══════════════════════════════════════════════════════════════════════════════
class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? AppTokens.accent.withOpacity(0.12)
              : AppTokens.bgDeep,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: active
                ? AppTokens.accent.withOpacity(0.3)
                : AppTokens.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: active ? AppTokens.accent : AppTokens.textMuted,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: active ? AppTokens.accent : AppTokens.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}