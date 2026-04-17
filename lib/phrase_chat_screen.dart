import 'package:flutter/material.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main_file_api_service.dart';
// import 'package:ramotrainer/app_config.dart'; // ← add this

// ─────────────────────────────────────────────────────────────────────────────
// Data model
// ─────────────────────────────────────────────────────────────────────────────

enum _Sender { user, ai }

class _Message {
  final _Sender sender;
  final String text;
  final String? focusedSentence;
  const _Message(
      {required this.sender, required this.text, this.focusedSentence});
}

// ─────────────────────────────────────────────────────────────────────────────
// Sentence splitter
// ─────────────────────────────────────────────────────────────────────────────

List<String> _splitSentences(String text) {
  if (text.trim().isEmpty) return [];
  final raw = text
      .trim()
      .split(RegExp(r'(?<=[.!?])\s+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  return raw.isEmpty ? [text.trim()] : raw;
}

// ─────────────────────────────────────────────────────────────────────────────
// PhraseChatScreen
// ─────────────────────────────────────────────────────────────────────────────

class PhraseChatScreen extends StatefulWidget {
  final String phrase;
  const PhraseChatScreen({super.key, required this.phrase});

  @override
  State<PhraseChatScreen> createState() => _PhraseChatScreenState();
}

class _PhraseChatScreenState extends State<PhraseChatScreen> {
  final _inputCtrl  = TextEditingController();
  final _scrollCtrl = ScrollController();
  final _focusNode  = FocusNode();
  final List<_Message> _messages = [];
  bool _loading = false;

  String? _focusedSentence;

  // ── Helpers ────────────────────────────────────────────────────────────────

  bool get _isGerman  => AppConfig.learningLang == 'de';
  bool get _isEnglish => AppConfig.learningLang == 'en';

  // ── Suggestion chips ───────────────────────────────────────────────────────

  static const _kSuggestionsDE = [
    'ترجمه للعربي',
    'اشرح القاعدة',
    'إيه معناه؟',
    'أمثلة جمل',
    'الكلمات الصعبة',
  ];

  static const _kSuggestionsEN = [
    'ترجمه للعربي',
    'اشرح الجرامر',
    'إيه معناه؟',
    'أمثلة جمل',
    'الكلمات الصعبة',
  ];

  static const _kSentenceSuggestionsDE = [
    'ترجمة الجملة دي',
    'اشرح القاعدة هنا',
    'إيه معنى الجملة؟',
    'حلل الكلمات',
    'مثال مشابه',
  ];

  static const _kSentenceSuggestionsEN = [
    'ترجمة الجملة دي',
    'اشرح الجرامر هنا',
    'إيه معنى الجملة؟',
    'حلل الكلمات',
    'مثال مشابه',
  ];

  List<String> get _activeSuggestions {
    if (_focusedSentence != null) {
      return _isEnglish ? _kSentenceSuggestionsEN : _kSentenceSuggestionsDE;
    }
    return _isEnglish ? _kSuggestionsEN : _kSuggestionsDE;
  }

  // ── System prompt ──────────────────────────────────────────────────────────

  String get _langLabel => _isEnglish ? 'الإنجليزي' : 'الألماني';
  String get _langCode  => _isEnglish ? 'English'   : 'Deutsch';

  String _buildSystemPrompt(String? focusedSentence) {
    final focusNote = focusedSentence != null
        ? '\n\nالمستخدم ركّز على الجملة دي تحديداً:\n'
            '"""\n$focusedSentence\n"""\n'
            'ركّز في إجابتك على الجملة دي، واستخدم باقي النص كسياق بس.'
        : '';

    // Language-specific grammar tip line
    final grammarNote = _isEnglish
        ? 'لو في قاعدة إنجليزية (tenses, articles, prepositions…) اشرحها ببساطة.\n'
        : 'لو في قاعدة ألمانية (der/die/das, Kasus, Verb…) اشرحها ببساطة.\n';

    return 'أنت صاحب مصري بيساعد صاحبه يفهم $_langLabel — مش مدرس رسمي خالص.\n'
        'كلامك زي ما بتكلم أي حد من أصحابك: بسيط، مباشر، ومفيش تكلف.\n'
        'لو حاجة سهلة قولها بسهولة. لو حاجة صعبة بسّطها بمثال من الحياة.\n'
        'دايماً عامية مصرية — حتى لو السؤال بالإنجليزي.\n'
        '${grammarNote}'
        '\nالنص اللي بنتكلم عنه (${_langCode}):\n'
        '"""\n${widget.phrase}\n"""'
        '$focusNote\n\n'
        '🔴 طول الرد — حسب السؤال:\n'
        '• تحية / شكر / كلام عام → جملة أو اتنين بالكتير.\n'
        '• سؤال عن كلمة أو ترجمة → جملتين أو تلاتة.\n'
        '• شرح قاعدة أو موضوع → 4 أو 5 سطور max.\n'
        '• ممنوع حشو أو تكرار — لو محتاج أكتر قول "عرفني".\n\n'
        'أسلوبك:\n'
        '- زي صاحب بيشرح لصاحبه على القهوة\n'
        '- استخدم أمثلة من الحياة اليومية لو هتساعد\n'
        '- emoji طبيعي بس مش في كل جملة';
  }

  // ── Lifecycle ──────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    final langHint = _isEnglish ? 'الإنجليزي' : 'الألماني';
    _messages.add(_Message(
      sender: _Sender.ai,
      text: 'أهلاً! 👋 أنا هنا أساعدك في النص ده ($langHint).\nانقر على أي جملة فوق عشان نتكلم عنها، أو اسألني على طول!',
    ));
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  // ── Focus a sentence ───────────────────────────────────────────────────────

  void _focusSentence(String sentence) {
    setState(() => _focusedSentence = sentence);
    _sendFocusNotice(sentence);
  }

  void _clearFocus() {
    setState(() {
      _focusedSentence = null;
      _messages.add(const _Message(
        sender: _Sender.user,
        text: '[رجعنا للنص الكامل]',
      ));
    });
    _addAiMsg('تمام! 😊 رجعنا للنص كله. إيه اللي عايز تعرفه؟');
  }

  Future<void> _sendFocusNotice(String sentence) async {
    setState(() {
      _messages.add(_Message(
        sender: _Sender.user,
        text: 'ركّز على: "$sentence"',
        focusedSentence: sentence,
      ));
      _loading = true;
    });
    _scrollToBottom();

    final prompt =
        '${_buildSystemPrompt(sentence)}\n\n'
        'الطالب اختار الجملة دي:\n"$sentence"\n\n'
        'رد بجملتين فقط بالعامية المصرية: قول إنك شايف الجملة دي وادعوه يسأل عنها. زي ما بتكلم صاحبك. لا أكتر من جملتين.';

    try {
      final reply = await AiService.ask(prompt);
      _addAiMsg(reply.trim());
    } catch (_) {
      _addAiMsg('ركّزنا على الجملة دي! 🎯 إيه اللي عايز تعرفه؟');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ── Send ───────────────────────────────────────────────────────────────────

  Future<void> _send([String? override]) async {
    final text = (override ?? _inputCtrl.text).trim();
    if (text.isEmpty || _loading) return;

    _inputCtrl.clear();
    setState(() {
      _messages.add(_Message(sender: _Sender.user, text: text));
      _loading = true;
    });
    _scrollToBottom();

    final history = _messages
        .map((m) => '${m.sender == _Sender.user ? "User" : "Tutor"}: ${m.text}')
        .join('\n');

    final fullPrompt =
        '${_buildSystemPrompt(_focusedSentence)}\n\n'
        '--- المحادثة ---\n$history\n\n'
        '--- رسالة جديدة ---\nUser: $text\n\n'
        'رد بالعامية المصرية زي صاحب بيشرح لصاحبه — بسيط ومباشر. '
        'الأسئلة البسيطة → جملة أو اتنين. الترجمة → جملتين أو تلاتة. الشرح → 5 سطور max.';

    try {
      final reply = await AiService.ask(fullPrompt);
      _addAiMsg(reply.trim());
    } catch (_) {
      _addAiMsg('معلش، حصل مشكلة. 😅 حاول تاني.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }


  void _addAiMsg(String text) {
    if (!mounted) return;
    setState(() => _messages.add(_Message(sender: _Sender.ai, text: text)));
    _scrollToBottom();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final hasFocus = _focusedSentence != null;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppTokens.bgDeep,
        appBar: _buildAppBar(hasFocus),
        body: Column(
          children: [
            _PhraseSentencePanel(
              phrase: widget.phrase,
              focusedSentence: _focusedSentence,
              onSentenceTap: _focusSentence,
              onClearFocus: _clearFocus,
            ),

            if (hasFocus) _buildFocusBar(),

            Expanded(
              child: ListView.builder(
                controller: _scrollCtrl,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                itemCount: _messages.length + (_loading ? 1 : 0),
                itemBuilder: (context, index) {
                  if (_loading && index == _messages.length) {
                    return const _TypingBubble();
                  }
                  return _ChatBubble(message: _messages[index]);
                },
              ),
            ),

            if (_messages.length <= 2 || hasFocus) _buildSuggestions(),

            _InputBar(
              controller: _inputCtrl,
              focusNode: _focusNode,
              onSend: _send,
              disabled: _loading,
              hintText: hasFocus ? 'اسأل عن الجملة دي...' : 'اسأل عن النص...',
            ),
          ],
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(bool hasFocus) {
    return AppBar(
      backgroundColor: AppTokens.bgDeep,
      elevation: 0,
      automaticallyImplyLeading: false,
      leading: null,
      titleSpacing: 0,
      title: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.arrow_back_ios_new_rounded,
                  color: AppTokens.textSecondary, size: 18),
              onPressed: () => Navigator.pop(context),
              padding: EdgeInsets.zero,
            ),
            const SizedBox(width: 8),
            Container(
              width: 34, height: 34,
              decoration: BoxDecoration(
                color: AppTokens.teal.withOpacity(0.15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
              ),
              child: const Icon(Icons.chat_bubble_outline_rounded,
                  color: AppTokens.teal, size: 17),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('نقاش النص',
                      style: TextStyle(
                          color: AppTokens.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w700)),
                  Text(
                    hasFocus ? 'جملة محددة 🎯' : 'النص الكامل',
                    style: TextStyle(
                        color: hasFocus ? AppTokens.gold : AppTokens.textMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFocusBar() {
    final preview = _focusedSentence!.length > 55
        ? '${_focusedSentence!.substring(0, 55)}...'
        : _focusedSentence!;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      padding: const EdgeInsets.fromLTRB(8, 7, 12, 7),
      decoration: BoxDecoration(
        color: AppTokens.gold.withOpacity(0.08),
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: AppTokens.gold.withOpacity(0.3)),
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: _clearFocus,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppTokens.gold.withOpacity(0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTokens.gold.withOpacity(0.3)),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.close_rounded, size: 11, color: AppTokens.gold),
                  SizedBox(width: 3),
                  Text('إغلاق',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: AppTokens.gold)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              preview,
              style: const TextStyle(
                  fontSize: 11, color: AppTokens.gold, fontWeight: FontWeight.w500),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textDirection: TextDirection.ltr,
            ),
          ),
          const SizedBox(width: 7),
          const Icon(Icons.center_focus_strong_rounded, size: 13, color: AppTokens.gold),
        ],
      ),
    );
  }

  Widget _buildSuggestions() {
    final isFocused = _focusedSentence != null;
    final color = isFocused ? AppTokens.gold : AppTokens.teal;
    return Container(
      height: 44,
      margin: const EdgeInsets.only(top: 6, bottom: 2),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _activeSuggestions.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) => GestureDetector(
          onTap: () => _send(_activeSuggestions[i]),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              color: color.withOpacity(0.1),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: color.withOpacity(0.3)),
            ),
            child: Text(_activeSuggestions[i],
                style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600, color: color)),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Phrase sentence panel
// ─────────────────────────────────────────────────────────────────────────────

class _PhraseSentencePanel extends StatefulWidget {
  final String phrase;
  final String? focusedSentence;
  final ValueChanged<String> onSentenceTap;
  final VoidCallback onClearFocus;

  const _PhraseSentencePanel({
    required this.phrase,
    required this.focusedSentence,
    required this.onSentenceTap,
    required this.onClearFocus,
  });

  @override
  State<_PhraseSentencePanel> createState() => _PhraseSentencePanelState();
}

class _PhraseSentencePanelState extends State<_PhraseSentencePanel>
    with SingleTickerProviderStateMixin {
  bool _expanded = false;
  late final AnimationController _ctrl;
  late final Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 280));
    _anim = CurvedAnimation(parent: _ctrl, curve: Curves.easeInOutCubic);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    _expanded ? _ctrl.forward() : _ctrl.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final sentences = _splitSentences(widget.phrase);
    final hasFocus = widget.focusedSentence != null;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(
          color: hasFocus
              ? AppTokens.gold.withOpacity(0.4)
              : AppTokens.teal.withOpacity(0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: _toggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Row(
                children: [
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 260),
                    child: const Icon(Icons.keyboard_arrow_down_rounded,
                        size: 18, color: AppTokens.textMuted),
                  ),
                  const SizedBox(width: 4),
                  if (!_expanded)
                    Text('اضغط لعرض الجمل',
                        style: TextStyle(
                            fontSize: 10,
                            color: AppTokens.textMuted.withOpacity(0.6))),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (hasFocus) ...[
                              _Badge(label: 'جملة محددة', color: AppTokens.gold),
                              const SizedBox(width: 5),
                            ],
                            _Badge(label: '${sentences.length} جمل', color: AppTokens.teal),
                            const SizedBox(width: 6),
                            const Text('النص',
                                style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                    color: AppTokens.teal,
                                    letterSpacing: 0.5)),
                          ],
                        ),
                        if (!_expanded) ...[
                          const SizedBox(height: 3),
                          Directionality(
                            textDirection: TextDirection.ltr,
                            child: Text(
                              widget.phrase.length > 90
                                  ? '${widget.phrase.substring(0, 90)}...'
                                  : widget.phrase,
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTokens.textSecondary,
                                  height: 1.45),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.left,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: AppTokens.teal.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(Icons.format_quote_rounded,
                        size: 12, color: AppTokens.teal),
                  ),
                ],
              ),
            ),
          ),

          SizeTransition(
            sizeFactor: _anim,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(height: 1, color: AppTokens.border),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      const Text('انقر على جملة عشان تركّز عليها',
                          style: TextStyle(fontSize: 10, color: AppTokens.textMuted)),
                      const SizedBox(width: 5),
                      const Icon(Icons.touch_app_rounded,
                          size: 12, color: AppTokens.textMuted),
                    ],
                  ),
                ),
                ...sentences.asMap().entries.map((e) => _SentenceTile(
                      index: e.key + 1,
                      sentence: e.value,
                      isFocused: widget.focusedSentence == e.value,
                      onTap: widget.focusedSentence == e.value
                          ? widget.onClearFocus
                          : () => widget.onSentenceTap(e.value),
                    )),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sentence tile
// ─────────────────────────────────────────────────────────────────────────────

class _SentenceTile extends StatelessWidget {
  const _SentenceTile({
    required this.index,
    required this.sentence,
    required this.isFocused,
    required this.onTap,
  });

  final int index;
  final String sentence;
  final bool isFocused;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.fromLTRB(12, 3, 12, 3),
        padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
        decoration: BoxDecoration(
          color: isFocused ? AppTokens.gold.withOpacity(0.12) : AppTokens.bgElevated,
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          border: Border.all(
            color: isFocused ? AppTokens.gold.withOpacity(0.45) : AppTokens.border,
            width: isFocused ? 1.5 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              isFocused ? Icons.center_focus_strong_rounded : Icons.center_focus_weak_rounded,
              size: 15,
              color: isFocused ? AppTokens.gold : AppTokens.textMuted.withOpacity(0.4),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Text(sentence,
                    style: TextStyle(
                        fontSize: 13,
                        height: 1.5,
                        color: isFocused ? AppTokens.textPrimary : AppTokens.textSecondary,
                        fontWeight: isFocused ? FontWeight.w500 : FontWeight.w400),
                    textAlign: TextAlign.left),
              ),
            ),
            const SizedBox(width: 6),
            Container(
              width: 20, height: 20,
              decoration: BoxDecoration(
                color: isFocused ? AppTokens.gold.withOpacity(0.2) : AppTokens.bgCard,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isFocused ? AppTokens.gold.withOpacity(0.5) : AppTokens.border,
                ),
              ),
              child: Center(
                child: Text('$index',
                    style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: isFocused ? AppTokens.gold : AppTokens.textMuted)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Small badge
// ─────────────────────────────────────────────────────────────────────────────

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(label,
            style: TextStyle(fontSize: 9, color: color, fontWeight: FontWeight.w600)),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Chat bubble — RTL-aware
// ─────────────────────────────────────────────────────────────────────────────

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({required this.message});
  final _Message message;

  @override
  Widget build(BuildContext context) {
    final isUser = message.sender == _Sender.user;
    final isFocusEvent = message.focusedSentence != null;

    if (isFocusEvent) {
      final label = message.focusedSentence!;
      final preview = label.length > 55 ? '${label.substring(0, 55)}...' : label;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: AppTokens.gold.withOpacity(0.1),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppTokens.gold.withOpacity(0.3)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.center_focus_strong_rounded, size: 12, color: AppTokens.gold),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'مركّز على: "$preview"',
                    style: const TextStyle(
                        fontSize: 11, color: AppTokens.gold, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: isUser ? MainAxisAlignment.start : MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (isUser) ...[
            CircleAvatar(
              radius: 14,
              backgroundColor: AppTokens.accent.withOpacity(0.15),
              child: const Icon(Icons.person_rounded, size: 14, color: AppTokens.accent),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: isUser ? AppTokens.accent.withOpacity(0.15) : AppTokens.bgCard,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(18),
                  topRight: const Radius.circular(18),
                  bottomLeft: Radius.circular(isUser ? 4 : 18),
                  bottomRight: Radius.circular(isUser ? 18 : 4),
                ),
                border: Border.all(
                  color: isUser ? AppTokens.accent.withOpacity(0.25) : AppTokens.border,
                ),
              ),
              child: Text(
                message.text,
                style: TextStyle(
                    fontSize: 14,
                    height: 1.6,
                    color: isUser ? AppTokens.accent : AppTokens.textPrimary),
                textDirection: TextDirection.rtl,
                textAlign: TextAlign.right,
              ),
            ),
          ),
          if (!isUser) ...[
            const SizedBox(width: 8),
            CircleAvatar(
              radius: 14,
              backgroundColor: AppTokens.teal.withOpacity(0.15),
              child: const Icon(Icons.auto_awesome_rounded, size: 14, color: AppTokens.teal),
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Typing indicator
// ─────────────────────────────────────────────────────────────────────────────

class _TypingBubble extends StatefulWidget {
  const _TypingBubble();
  @override
  State<_TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<_TypingBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat();
  }

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: AppTokens.bgCard,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(18),
                topRight: Radius.circular(18),
                bottomLeft: Radius.circular(18),
                bottomRight: Radius.circular(4),
              ),
              border: Border.all(color: AppTokens.border),
            ),
            child: AnimatedBuilder(
              animation: _ctrl,
              builder: (_, __) => Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(3, (i) {
                  final delay = i / 3;
                  final v = ((_ctrl.value - delay) % 1.0 + 1.0) % 1.0;
                  final opacity = v < 0.5 ? v * 2 : (1.0 - v) * 2;
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Opacity(
                      opacity: 0.3 + opacity * 0.7,
                      child: Container(
                        width: 7, height: 7,
                        decoration: const BoxDecoration(
                            color: AppTokens.teal, shape: BoxShape.circle),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
          const SizedBox(width: 8),
          CircleAvatar(
            radius: 14,
            backgroundColor: AppTokens.teal.withOpacity(0.15),
            child: const Icon(Icons.auto_awesome_rounded, size: 14, color: AppTokens.teal),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Input bar — RTL with Arabic keyboard support
// ─────────────────────────────────────────────────────────────────────────────

class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.controller,
    required this.focusNode,
    required this.onSend,
    required this.disabled,
    required this.hintText,
  });

  final TextEditingController controller;
  final FocusNode             focusNode;
  final VoidCallback          onSend;
  final bool                  disabled;
  final String                hintText;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 16, 16),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppTokens.border)),
        color: AppTokens.bgDeep,
      ),
      child: Row(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              color: disabled ? AppTokens.teal.withOpacity(0.3) : AppTokens.teal,
              shape: BoxShape.circle,
            ),
            child: IconButton(
              onPressed: disabled ? null : onSend,
              icon: const Icon(Icons.send_rounded, size: 18),
              color: Colors.white,
              padding: const EdgeInsets.all(10),
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              enabled: !disabled,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              textDirection: TextDirection.rtl,
              textAlign: TextAlign.right,
              keyboardType: TextInputType.text,
              style: const TextStyle(fontSize: 14, color: AppTokens.textPrimary),
              decoration: InputDecoration(
                hintText: hintText,
                hintStyle: const TextStyle(fontSize: 13, color: AppTokens.textMuted),
                hintTextDirection: TextDirection.rtl,
                filled: true,
                fillColor: AppTokens.bgCard,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: const BorderSide(color: AppTokens.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: const BorderSide(color: AppTokens.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide(color: AppTokens.teal.withOpacity(0.6), width: 1.5),
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              ),
            ),
          ),
        ],
      ),
    );
  }
}