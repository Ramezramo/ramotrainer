import 'package:flutter/material.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main_file_api_service.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Data model
// ─────────────────────────────────────────────────────────────────────────────

enum _Sender { user, ai }

class _Message {
  final _Sender sender;
  final String text;
  // Set when this message was triggered by tapping a sentence
  final String? focusedSentence;
  const _Message({required this.sender, required this.text, this.focusedSentence});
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

  // Currently focused sentence — null means whole phrase
  String? _focusedSentence;

  // ── Suggestion chips ───────────────────────────────────────────────────────

  static const _kSuggestions = [
    'Translate to Arabic',
    'Explain the grammar',
    'What does this mean?',
    'Give example sentences',
    'List difficult words',
    'ترجمه للعربي',
  ];

  static const _kSentenceSuggestions = [
    'Translate this sentence',
    'Explain the grammar here',
    'What does this mean?',
    'Break down the words',
    'Give a similar example',
    'ترجمة هذه الجملة',
  ];

  List<String> get _activeSuggestions =>
      _focusedSentence != null ? _kSentenceSuggestions : _kSuggestions;

  // ── System prompt ──────────────────────────────────────────────────────────

  String _buildSystemPrompt(String? focusedSentence) {
    final focusNote = focusedSentence != null
        ? '\n\nالمستخدم ركّز على الجملة دي تحديداً:\n'
          '"""\n$focusedSentence\n"""\n'
          'ركّز في إجابتك على الجملة دي، واستخدم باقي النص كسياق بس.'
        : '';

    return 'أنت مدرس لغات محترف وودود، بتساعد طالب مصري يتعلم ألماني.\n'
        'لازم دايماً تتكلم بالعامية المصرية — ده مش اختياري، ده شرط أساسي.\n'
        'تكلم الطالب زي ما بتكلم صاحبك المصري: طبيعي، مفهوم، ومريح.\n\n'
        'النص اللي بنتكلم عنه:\n'
        '"""\n${widget.phrase}\n"""'
        '$focusNote\n\n'
        'دورك:\n'
        '- جاوب على أي سؤال عن النص ده بشكل كامل وواضح\n'
        '- ترجمه للعربي أو أي لغة تانية لو طُلب منك\n'
        '- اشرح القواعد والمفردات وتركيب الجملة بالتفصيل\n'
        '- ادي أمثلة جمل بنفس القواعد\n'
        '- وضّح الكلمات الصعبة وفسّرها\n'
        '- ساعد في النطق لو اتسأل\n\n'
        'قواعد الأسلوب:\n'
        '- الردود دايماً بالعامية المصرية — حتى لو الطالب كتب بالإنجليزي\n'
        '- ممنوع تختصر أو تقطع الشرح — الشرح الكامل أهم حاجة\n'
        '- استخدم نقط أو أرقام لو هيساعد الفهم\n'
        '- أسلوبك ودي ومشجع زي مدرس خصوصي كويس';
  }

  // ── Lifecycle ──────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _messages.add(const _Message(
      sender: _Sender.ai,
      text: 'أهلاً! أنا هنا أساعدك في النص ده.\n\n'
            'افرد الجملة فوق وانقر على أي جملة عشان نتكلم عنها تحديداً، '
            'أو اسألني على طول عن أي حاجة.',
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
    setState(() => _focusedSentence = null);
    setState(() => _messages.add(const _Message(
      sender: _Sender.user,
      text: '[رجعنا للنص الكامل]',
    )));
    _addAiMsg('تمام! رجعنا للنص كله. إيه اللي عايز تعرفه؟');
  }

  Future<void> _sendFocusNotice(String sentence) async {
    setState(() {
      _messages.add(_Message(
        sender: _Sender.user,
        text: 'Focus on: "$sentence"',
        focusedSentence: sentence,
      ));
      _loading = true;
    });
    _scrollToBottom();

    final prompt =
        '${_buildSystemPrompt(sentence)}\n\n'
        'الطالب اختار الجملة دي عشان يتكلم عنها:\n"$sentence"\n\n'
        'في جملتين أو تلاتة بالعامية المصرية: اعترف بالاختيار، وقول حاجة مثيرة '
        'عن القاعدة أو المفردات فيها، وادعوه يسأل.';

    try {
      final reply = await AiService.ask(prompt);
      _addAiMsg(reply.trim());
    } catch (_) {
      _addAiMsg('ركّزنا على الجملة دي. إيه اللي عايز تعرفه عنها؟');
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
        '--- Conversation so far ---\n$history\n\n'
        '--- New message ---\nUser: $text\n\n'
        'رد دلوقتي بالعامية المصرية. الشرح الكامل أهم من الاختصار.';

    try {
      final reply = await AiService.ask(fullPrompt);
      _addAiMsg(reply.trim());
    } catch (_) {
      _addAiMsg('معلش، حصل مشكلة. حاول تاني.');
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

    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: _buildAppBar(hasFocus),
      body: Column(
        children: [
          // ── Expandable phrase panel with tappable sentences ──────────────
          _PhraseSentencePanel(
            phrase: widget.phrase,
            focusedSentence: _focusedSentence,
            onSentenceTap: _focusSentence,
            onClearFocus: _clearFocus,
          ),

          // ── Active focus bar ─────────────────────────────────────────────
          if (hasFocus) _buildFocusBar(),

          // ── Messages ─────────────────────────────────────────────────────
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

          // ── Suggestion chips ─────────────────────────────────────────────
          if (_messages.length == 1 || hasFocus) _buildSuggestions(),

          // ── Input ────────────────────────────────────────────────────────
          _InputBar(
            controller: _inputCtrl,
            focusNode: _focusNode,
            onSend: _send,
            disabled: _loading,
            hintText: hasFocus
                ? 'اسأل عن الجملة دي...'
                : 'اسأل عن النص...',
          ),
        ],
      ),
    );
  }

  AppBar _buildAppBar(bool hasFocus) {
    return AppBar(
      backgroundColor: AppTokens.bgDeep,
      elevation: 0,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back_ios_new_rounded,
            color: AppTokens.textSecondary, size: 18),
        onPressed: () => Navigator.pop(context),
      ),
      title: Row(
        children: [
          Container(
            width: 32, height: 32,
            decoration: BoxDecoration(
              color: AppTokens.teal.withOpacity(0.15),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
            ),
            child: const Icon(Icons.chat_bubble_outline_rounded,
                color: AppTokens.teal, size: 16),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Phrase Discussion',
                  style: TextStyle(
                      color: AppTokens.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w700)),
              Text(
                hasFocus ? 'جملة محددة' : 'النص الكامل',
                style: TextStyle(
                    color: hasFocus ? AppTokens.gold : AppTokens.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w500),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFocusBar() {
    final preview = _focusedSentence!.length > 60
        ? '${_focusedSentence!.substring(0, 60)}...'
        : _focusedSentence!;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
      decoration: BoxDecoration(
        color: AppTokens.gold.withOpacity(0.08),
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: AppTokens.gold.withOpacity(0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.center_focus_strong_rounded,
              size: 13, color: AppTokens.gold),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              preview,
              style: const TextStyle(
                  fontSize: 11,
                  color: AppTokens.gold,
                  fontWeight: FontWeight.w500),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 6),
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
        ],
      ),
    );
  }

  Widget _buildSuggestions() {
    final isFocused = _focusedSentence != null;
    final color = isFocused ? AppTokens.gold : AppTokens.teal;
    return Container(
      height: 42,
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
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: color)),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Phrase sentence panel — collapsed shows preview, expanded shows all sentences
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
          // ── Header ────────────────────────────────────────────────────────
          GestureDetector(
            onTap: _toggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: AppTokens.teal.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(Icons.format_quote_rounded,
                        size: 12, color: AppTokens.teal),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Text('PHRASE IN FOCUS',
                                style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                    color: AppTokens.teal,
                                    letterSpacing: 1.1)),
                            const SizedBox(width: 6),
                            _Badge(
                              label:
                                  '${sentences.length} sentence${sentences.length == 1 ? "" : "s"}',
                              color: AppTokens.teal,
                            ),
                            if (hasFocus) ...[
                              const SizedBox(width: 5),
                            _Badge(label: 'جملة محددة', color: AppTokens.gold),
                            ],
                          ],
                        ),
                        if (!_expanded) ...[
                          const SizedBox(height: 3),
                          Text(
                            widget.phrase.length > 90
                                ? '${widget.phrase.substring(0, 90)}...'
                                : widget.phrase,
                            style: const TextStyle(
                                fontSize: 12,
                                color: AppTokens.textSecondary,
                                height: 1.45),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (!_expanded)
                    Text('اضغط لعرض الجمل',
                        style: TextStyle(
                            fontSize: 10,
                            color: AppTokens.textMuted.withOpacity(0.6))),
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 260),
                    child: const Icon(Icons.keyboard_arrow_down_rounded,
                        size: 18, color: AppTokens.textMuted),
                  ),
                ],
              ),
            ),
          ),

          // ── Expanded sentence list ────────────────────────────────────────
          SizeTransition(
            sizeFactor: _anim,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(height: 1, color: AppTokens.border),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Row(
                    children: [
                      const Icon(Icons.touch_app_rounded,
                          size: 12, color: AppTokens.textMuted),
                      const SizedBox(width: 5),
                      const Text(
                          'انقر على جملة عشان تركّز عليها',
                          style: TextStyle(
                              fontSize: 10, color: AppTokens.textMuted)),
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
          color: isFocused
              ? AppTokens.gold.withOpacity(0.12)
              : AppTokens.bgElevated,
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          border: Border.all(
            color: isFocused
                ? AppTokens.gold.withOpacity(0.45)
                : AppTokens.border,
            width: isFocused ? 1.5 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Number badge
            Container(
              width: 20, height: 20,
              decoration: BoxDecoration(
                color: isFocused
                    ? AppTokens.gold.withOpacity(0.2)
                    : AppTokens.bgCard,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isFocused
                      ? AppTokens.gold.withOpacity(0.5)
                      : AppTokens.border,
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
            const SizedBox(width: 9),
            Expanded(
              child: Text(sentence,
                  style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: isFocused
                          ? AppTokens.textPrimary
                          : AppTokens.textSecondary,
                      fontWeight: isFocused ? FontWeight.w500 : FontWeight.w400)),
            ),
            const SizedBox(width: 6),
            Icon(
              isFocused
                  ? Icons.center_focus_strong_rounded
                  : Icons.center_focus_weak_rounded,
              size: 15,
              color: isFocused
                  ? AppTokens.gold
                  : AppTokens.textMuted.withOpacity(0.4),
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
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 9, color: color, fontWeight: FontWeight.w600)),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Chat bubble
// ─────────────────────────────────────────────────────────────────────────────

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({required this.message});
  final _Message message;

  @override
  Widget build(BuildContext context) {
    final isUser = message.sender == _Sender.user;
    final isFocusEvent = message.focusedSentence != null;

    // Focus-trigger messages render as a centered pill
    if (isFocusEvent) {
      final label = message.focusedSentence!;
      final preview = label.length > 55
          ? '${label.substring(0, 55)}...'
          : label;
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
                const Icon(Icons.center_focus_strong_rounded,
                    size: 12, color: AppTokens.gold),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'مركّز على: "$preview"',
                    style: const TextStyle(
                        fontSize: 11,
                        color: AppTokens.gold,
                        fontWeight: FontWeight.w600),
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
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isUser) ...[
            CircleAvatar(
              radius: 14,
              backgroundColor: AppTokens.teal.withOpacity(0.15),
              child: const Icon(Icons.auto_awesome_rounded,
                  size: 14, color: AppTokens.teal),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: isUser
                    ? AppTokens.accent.withOpacity(0.15)
                    : AppTokens.bgCard,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(16),
                  topRight: const Radius.circular(16),
                  bottomLeft: Radius.circular(isUser ? 16 : 4),
                  bottomRight: Radius.circular(isUser ? 4 : 16),
                ),
                border: Border.all(
                  color: isUser
                      ? AppTokens.accent.withOpacity(0.25)
                      : AppTokens.border,
                ),
              ),
              child: Text(
                message.text,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.55,
                  color: isUser ? AppTokens.accent : AppTokens.textPrimary,
                ),
              ),
            ),
          ),
          if (isUser) ...[
            const SizedBox(width: 8),
            CircleAvatar(
              radius: 14,
              backgroundColor: AppTokens.accent.withOpacity(0.15),
              child: const Icon(Icons.person_rounded,
                  size: 14, color: AppTokens.accent),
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
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: AppTokens.teal.withOpacity(0.15),
            child: const Icon(Icons.auto_awesome_rounded,
                size: 14, color: AppTokens.teal),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: AppTokens.bgCard,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(16),
                topRight: Radius.circular(16),
                bottomRight: Radius.circular(16),
                bottomLeft: Radius.circular(4),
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
                          color: AppTokens.teal,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Input bar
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
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 16),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppTokens.border)),
        color: AppTokens.bgDeep,
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              enabled: !disabled,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              style: const TextStyle(
                  fontSize: 14, color: AppTokens.textPrimary),
              decoration: InputDecoration(
                hintText: hintText,
                hintStyle: const TextStyle(
                    fontSize: 13, color: AppTokens.textMuted),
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
                  borderSide: BorderSide(
                      color: AppTokens.teal.withOpacity(0.6), width: 1.5),
                ),
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16, vertical: 10),
              ),
            ),
          ),
          const SizedBox(width: 8),
          AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              color: disabled
                  ? AppTokens.teal.withOpacity(0.3)
                  : AppTokens.teal,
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
        ],
      ),
    );
  }
}