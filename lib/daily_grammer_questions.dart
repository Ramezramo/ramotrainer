import 'dart:async';
import 'package:flutter/material.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/conversation_screen.dart';
import 'package:ramotrainer/daily_lesson_screen.dart';
import 'package:ramotrainer/dictionary_service.dart';
import 'package:ramotrainer/main_file_api_service.dart';


// ─── Data model ───────────────────────────────────────────────────────────────

enum _Sender { user, ai }

class _ChatMsg {
  final _Sender sender;
  final String text;
  final DateTime time;
  const _ChatMsg({required this.sender, required this.text, required this.time});
}

// ─── Public widget ─────────────────────────────────────────────────────────────

class FloatingAiChatButton extends StatefulWidget {
  final String contextPrompt;
  final String? badgeLabel;
  final List<String>? quickReplies;

  const FloatingAiChatButton({
    super.key,
    required this.contextPrompt,
    this.badgeLabel,
    this.quickReplies,
  });

  @override
  State<FloatingAiChatButton> createState() => _FloatingAiChatButtonState();
}

class _FloatingAiChatButtonState extends State<FloatingAiChatButton>
    with TickerProviderStateMixin {

  late final AnimationController _pulseCtrl;
  late final AnimationController _sheetCtrl;
  late final Animation<double> _sheetAnim;

  bool _isOpen = false;
  bool _aiTyping = false;
  int _unread = 0;
  final List<_ChatMsg> _messages = [];
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final FocusNode _focusNode = FocusNode();

  // Position stored as fraction of local layout area (LayoutBuilder size).
  // This is the core fix — never use MediaQuery size for positioning.
  double _fracX = -1;
  double _fracY = -1;
  bool _isDragging = false;
  Offset _dragStartLocal = Offset.zero;

  static const double _btnSize   = 56.0;
  static const double _sheetW    = 290.0;
  static const double _sheetMaxH = 420.0;
  static const double _margin    = 12.0;
  static const double _minDrag   = 10.0;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(vsync: this,
        duration: const Duration(milliseconds: 1800))..repeat(reverse: true);
    _sheetCtrl = AnimationController(vsync: this,
        duration: const Duration(milliseconds: 280));
    _sheetAnim = CurvedAnimation(parent: _sheetCtrl,
        curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _sheetCtrl.dispose();
    _input.dispose();
    _scroll.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _initIfNeeded(Size area) {
    if (_fracX >= 0) return;
    _fracX = (area.width  - _btnSize - _margin) / area.width;
    _fracY = (area.height - _btnSize - _margin) / area.height;
  }

  Offset _pixelPos(Size area) => Offset(
    (_fracX * area.width ).clamp(0.0, area.width  - _btnSize),
    (_fracY * area.height).clamp(0.0, area.height - _btnSize),
  );

  void _snapToEdge(Size area) {
    final px = _fracX * area.width;
    setState(() {
      _fracX = px < area.width / 2
          ? _margin / area.width
          : (area.width - _btnSize - _margin) / area.width;
    });
  }

  void _toggleChat() {
    setState(() => _isOpen = !_isOpen);
    if (_isOpen) {
      _unread = 0;
      _sheetCtrl.forward();
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _focusNode.requestFocus());
    } else {
      _sheetCtrl.reverse();
      _focusNode.unfocus();
    }
  }

  String _systemPrompt() {
    final isGerman = AppConfig.learningLang == 'de';
    final lang = isGerman ? 'German' : 'English';
    return '''
You are a friendly $lang tutor inside a study app for Egyptian Arabic speakers.
Style: warm WhatsApp tone, 1-3 sentences max, no bullet points, no markdown.
Use Egyptian Arabic (عامية مصرية) for grammar explanations alongside the $lang term.
Student profile: Egyptian Arabic speaker, self-studying $lang, approximately B1.
Current screen context:
${widget.contextPrompt}''';
  }

  Future<void> _sendMessage(String text) async {
    text = text.trim();
    if (text.isEmpty || _aiTyping) return;
    _input.clear();
    setState(() {
      _messages.add(_ChatMsg(sender: _Sender.user, text: text, time: DateTime.now()));
      _aiTyping = true;
    });
    _scrollToBottom();
    final history = _messages
        .map((m) => '${m.sender == _Sender.user ? "Student" : "Tutor"}: ${m.text}')
        .join('\n');
    try {
      final reply = await AiService.ask(
          '${_systemPrompt()}\n\n─── Chat ───\n$history\n\nStudent: $text\n\nReply:');
      _addAiMsg(reply.trim());
    } catch (_) {
      _addAiMsg('حصلت مشكلة بسيطة، حاول تاني! 🙏');
    } finally {
      if (mounted) setState(() => _aiTyping = false);
    }
  }

  void _addAiMsg(String text) {
    if (!mounted) return;
    setState(() {
      _messages.add(_ChatMsg(sender: _Sender.ai, text: text, time: DateTime.now()));
      if (!_isOpen) _unread++;
    });
    _scrollToBottom();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
      }
    });
  }

  List<String> get _defaultQuickReplies => AppConfig.learningLang == 'de'
      ? ['ليه الإجابة غلط؟', 'اشرحلي القاعدة دي', 'امتى نستخدم ده؟', 'طريقة أسهل؟']
      : ['Why is this wrong?', 'Explain the rule', 'Give me an example', 'Easier way?'];

  @override
  Widget build(BuildContext context) {
    // LayoutBuilder gives us the BODY/Stack area, not the full screen.
    return LayoutBuilder(builder: (context, constraints) {
      final area = Size(constraints.maxWidth, constraints.maxHeight);
      _initIfNeeded(area);

      final pos      = _pixelPos(area);
      final px       = pos.dx;
      final py       = pos.dy;
      final openUp   = py > area.height * 0.55;
      final openLeft = px > area.width  * 0.55;

      final sheetLeft = openLeft
          ? (px + _btnSize - _sheetW).clamp(0.0, area.width - _sheetW)
          : px.clamp(0.0, area.width - _sheetW);

      final roomAbove = py - 8.0;
      final roomBelow = area.height - py - _btnSize - 8.0;
      final maxH = (openUp ? roomAbove : roomBelow).clamp(120.0, _sheetMaxH);

      return Stack(
        clipBehavior: Clip.none,
        children: [

          // Chat sheet
          AnimatedBuilder(
            animation: _sheetAnim,
           builder: (_, child) {
              if (_sheetAnim.value == 0) return const SizedBox.shrink();
              final dy = 14 * (1 - _sheetAnim.value);
              return Positioned(
                left:   0,
                right:  0,
                bottom: 0,
                child: Opacity(
                  opacity: _sheetAnim.value.clamp(0.0, 1.0),
                  child: Transform.translate(offset: Offset(0, dy), child: child),
                ),
              );
            },
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: _sheetMaxH),
              child: _ChatSheet(
                messages:     _messages,
                aiTyping:     _aiTyping,
                input:        _input,
                focusNode:    _focusNode,
                scroll:       _scroll,
                badgeLabel:   widget.badgeLabel,
                quickReplies: _messages.isEmpty
                    ? (widget.quickReplies ?? _defaultQuickReplies)
                    : const [],
                onSend:  _sendMessage,
                onClose: _toggleChat,
              ),
            ),
          ),

          // FAB
          if (!_isOpen)
          Positioned(
            left: px, top: py,
            child: GestureDetector(
              onPanStart: (_) {
                _dragStartLocal = Offset(px, py);
                setState(() => _isDragging = false);
              },
              onPanUpdate: (d) {
                setState(() {
                  _isDragging = true;
                  _fracX = (px + d.delta.dx).clamp(0.0, area.width  - _btnSize) / area.width;
                  _fracY = (py + d.delta.dy).clamp(0.0, area.height - _btnSize) / area.height;
                });
              },
              onPanEnd: (_) {
                if ((Offset(px, py) - _dragStartLocal).distance > _minDrag) {
                  _snapToEdge(area);
                }
                setState(() => _isDragging = false);
              },
              onTap: _toggleChat,
              child: _FabButton(
                isOpen: _isOpen, isDragging: _isDragging,
                unread: _unread, pulseCtrl: _pulseCtrl, btnSize: _btnSize,
              ),
            ),
          ),
        ],
      );
    });
  }
}

// ─── FAB button ───────────────────────────────────────────────────────────────

class _FabButton extends StatelessWidget {
  const _FabButton({
    required this.isOpen, required this.isDragging,
    required this.unread, required this.pulseCtrl, required this.btnSize,
  });
  final bool isOpen, isDragging;
  final int unread;
  final Animation<double> pulseCtrl;
  final double btnSize;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: pulseCtrl,
      builder: (_, __) {
        final pulse = isOpen ? 0.0 : pulseCtrl.value * 7;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            if (!isOpen)
              Positioned(
                top: -pulse, left: -pulse, right: -pulse, bottom: -pulse,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppTokens.teal.withOpacity(0.10 * pulseCtrl.value),
                  ),
                ),
              ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              width: btnSize, height: btnSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isOpen ? AppTokens.bgCard : AppTokens.teal,
                border: Border.all(
                  color: isOpen ? AppTokens.teal.withOpacity(0.5) : AppTokens.teal,
                  width: 1.5,
                ),
                boxShadow: [BoxShadow(
                  color: AppTokens.teal.withOpacity(isOpen ? 0.12 : 0.30),
                  blurRadius: 12, offset: const Offset(0, 4),
                )],
              ),
              child: Center(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: Icon(
                    isOpen ? Icons.keyboard_arrow_down_rounded : Icons.chat_bubble_rounded,
                    key: ValueKey(isOpen),
                    color: isOpen ? AppTokens.teal : Colors.white, size: 24,
                  ),
                ),
              ),
            ),
            if (unread > 0)
              Positioned(
                top: -2, right: -2,
                child: Container(
                  width: 19, height: 19,
                  decoration: const BoxDecoration(color: AppTokens.accent, shape: BoxShape.circle),
                  alignment: Alignment.center,
                  child: Text(unread > 9 ? '9+' : '$unread',
                      style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Colors.white)),
                ),
              ),
            if (!isOpen && !isDragging)
              Positioned(
                bottom: 5, left: 0, right: 0,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(3, (i) => Container(
                    width: 3, height: 3,
                    margin: const EdgeInsets.symmetric(horizontal: 1),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.5), shape: BoxShape.circle,
                    ),
                  )),
                ),
              ),
          ],
        );
      },
    );
  }
}

// ─── Chat sheet ───────────────────────────────────────────────────────────────

class _ChatSheet extends StatelessWidget {
  const _ChatSheet({
    required this.messages, required this.aiTyping, required this.input,
    required this.focusNode, required this.scroll, required this.badgeLabel,
    required this.quickReplies, required this.onSend, required this.onClose,
  });
  final List<_ChatMsg> messages;
  final bool aiTyping;
  final TextEditingController input;
  final FocusNode focusNode;
  final ScrollController scroll;
  final String? badgeLabel;
  final List<String> quickReplies;
  final Future<void> Function(String) onSend;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        decoration: BoxDecoration(
          color: AppTokens.bgCard,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppTokens.teal.withOpacity(0.28)),
          boxShadow: [
            BoxShadow(color: AppTokens.teal.withOpacity(0.08), blurRadius: 20, offset: const Offset(0, 6)),
            BoxShadow(color: Colors.black.withOpacity(0.18), blurRadius: 32, offset: const Offset(0, 12)),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              decoration: BoxDecoration(
                color: AppTokens.teal.withOpacity(0.09),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
              ),
              child: Row(children: [
                Container(
                  width: 30, height: 30,
                  decoration: BoxDecoration(color: AppTokens.teal.withOpacity(0.15), shape: BoxShape.circle),
                  child: const Icon(Icons.auto_awesome_rounded, size: 15, color: AppTokens.teal),
                ),
                const SizedBox(width: 9),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('AI Tutor', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTokens.textPrimary)),
                    if (badgeLabel != null)
                      Text(badgeLabel!, style: const TextStyle(fontSize: 10, color: AppTokens.teal, fontWeight: FontWeight.w500),
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                )),
                Container(width: 7, height: 7,
                  margin: const EdgeInsets.only(right: 4),
                  decoration: const BoxDecoration(color: Color(0xFF4CAF50), shape: BoxShape.circle)),
                GestureDetector(onTap: onClose,
                  child: const Icon(Icons.close_rounded, color: AppTokens.textSecondary, size: 18)),
              ]),
            ),

            // Messages
            Flexible(
              child: messages.isEmpty && !aiTyping
                  ? _EmptyState(quickReplies: quickReplies, onTap: onSend)
                  : ListView.builder(
                      controller: scroll,
                      padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
                      shrinkWrap: true,
                      itemCount: messages.length + (aiTyping ? 1 : 0),
                      itemBuilder: (_, i) {
                        if (aiTyping && i == messages.length) return const _TypingIndicator();
                        return _Bubble(msg: messages[i]);
                      },
                    ),
            ),

            // Quick reply bar (after first message)
            if (messages.isNotEmpty && !aiTyping && quickReplies.isNotEmpty)
              SizedBox(
                height: 34,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  scrollDirection: Axis.horizontal,
                  itemCount: quickReplies.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 5),
                  itemBuilder: (_, i) => GestureDetector(
                    onTap: () => onSend(quickReplies[i]),
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: AppTokens.teal.withOpacity(0.07),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppTokens.teal.withOpacity(0.28)),
                      ),
                      child: Text(quickReplies[i],
                          style: const TextStyle(fontSize: 10, color: AppTokens.teal, fontWeight: FontWeight.w500)),
                    ),
                  ),
                ),
              ),

            Container(height: 1, color: AppTokens.border),

            // Input
            Padding(
              padding: const EdgeInsets.fromLTRB(9, 7, 7, 9),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: input, focusNode: focusNode,
                    enabled: !aiTyping,
                    textInputAction: TextInputAction.send,
                    onSubmitted: onSend,
                    style: const TextStyle(fontSize: 12, color: AppTokens.textPrimary),
                    decoration: InputDecoration(
                      hintText: 'اسأل عن أي حاجة…',
                      hintStyle: const TextStyle(fontSize: 12, color: AppTokens.textMuted),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: AppTokens.border)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: AppTokens.border)),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide(color: AppTokens.teal.withOpacity(0.55))),
                      filled: true, fillColor: AppTokens.bgElevated,
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                GestureDetector(
                  onTap: aiTyping ? null : () => onSend(input.text),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 36, height: 36,
                    decoration: BoxDecoration(
                      color: aiTyping ? AppTokens.teal.withOpacity(0.3) : AppTokens.teal,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.send_rounded, size: 15, color: Colors.white),
                  ),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Empty state ──────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.quickReplies, required this.onTap});
  final List<String> quickReplies;
  final Future<void> Function(String) onTap;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AppTokens.teal.withOpacity(0.10), shape: BoxShape.circle),
            child: const Icon(Icons.auto_awesome_rounded, color: AppTokens.teal, size: 22),
          ),
          const SizedBox(height: 8),
          const Text('مساعدك الشخصي',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTokens.textPrimary)),
          const SizedBox(height: 3),
          const Text('اسألني على أي قاعدة أو غلطة',
              style: TextStyle(fontSize: 11, color: AppTokens.textSecondary, height: 1.5),
              textAlign: TextAlign.center),
          if (quickReplies.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 5, runSpacing: 5, alignment: WrapAlignment.center,
              children: quickReplies.map((q) => GestureDetector(
                onTap: () => onTap(q),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: AppTokens.teal.withOpacity(0.07),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTokens.teal.withOpacity(0.28)),
                  ),
                  child: Text(q, style: const TextStyle(fontSize: 10.5, color: AppTokens.teal, fontWeight: FontWeight.w500)),
                ),
              )).toList(),
            ),
          ],
        ],
      ),
    );
  }
}

// ─── Chat bubble ──────────────────────────────────────────────────────────────

class _Bubble extends StatelessWidget {
  const _Bubble({required this.msg});
  final _ChatMsg msg;

  @override
  Widget build(BuildContext context) {
    final isUser = msg.sender == _Sender.user;
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        mainAxisAlignment: isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isUser) ...[
            CircleAvatar(radius: 11,
              backgroundColor: AppTokens.teal.withOpacity(0.15),
              child: const Icon(Icons.auto_awesome_rounded, size: 11, color: AppTokens.teal)),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: isUser ? AppTokens.teal.withOpacity(0.14) : AppTokens.bgElevated,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(12), topRight: const Radius.circular(12),
                  bottomLeft: Radius.circular(isUser ? 12 : 3),
                  bottomRight: Radius.circular(isUser ? 3 : 12),
                ),
                border: Border.all(
                  color: isUser ? AppTokens.teal.withOpacity(0.22) : AppTokens.border),
              ),
              child: Text(msg.text,
                  style: TextStyle(fontSize: 12.5, height: 1.5,
                      color: isUser ? AppTokens.teal : AppTokens.textPrimary)),
            ),
          ),
          if (isUser) ...[
            const SizedBox(width: 5),
            CircleAvatar(radius: 11,
              backgroundColor: AppTokens.teal.withOpacity(0.18),
              child: const Icon(Icons.person_rounded, size: 11, color: AppTokens.teal)),
          ],
        ],
      ),
    );
  }
}

// ─── Typing indicator ─────────────────────────────────────────────────────────

class _TypingIndicator extends StatefulWidget {
  const _TypingIndicator();
  @override
  State<_TypingIndicator> createState() => _TypingIndicatorState();
}

class _TypingIndicatorState extends State<_TypingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();
  }

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(children: [
        CircleAvatar(radius: 11,
          backgroundColor: AppTokens.teal.withOpacity(0.15),
          child: const Icon(Icons.auto_awesome_rounded, size: 11, color: AppTokens.teal)),
        const SizedBox(width: 5),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: AppTokens.bgElevated,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(12), topRight: Radius.circular(12),
              bottomRight: Radius.circular(12), bottomLeft: Radius.circular(3),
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
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Opacity(
                    opacity: 0.3 + opacity * 0.7,
                    child: Container(width: 5, height: 5,
                        decoration: const BoxDecoration(color: AppTokens.teal, shape: BoxShape.circle)),
                  ),
                );
              }),
            ),
          ),
        ),
      ]),
    );
  }
}
// ─────────────────────────────────────────────────────────────────────────────
// Grammar Quiz Screen
// ─────────────────────────────────────────────────────────────────────────────

enum QuizQuestionType { multipleChoice, fillInBlank, sentenceReorder }

class QuizQuestion {
  final QuizQuestionType type;
  final String questionText;
  final String arabicHint;
  final List<String> options;
  final int correctIndex;
  final String explanation;

  const QuizQuestion({
    required this.type,
    required this.questionText,
    required this.arabicHint,
    required this.options,
    required this.correctIndex,
    required this.explanation,
  });

  factory QuizQuestion.fromJson(Map<String, dynamic> j) => QuizQuestion(
        type: _parseType(j['type'] as String? ?? 'multiple_choice'),
        questionText: j['question'] as String? ?? '',
        arabicHint: j['arabic_hint'] as String? ?? '',
        options: (j['options'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        correctIndex: (j['correct_index'] as num?)?.toInt() ?? 0,
        explanation: j['explanation'] as String? ?? '',
      );

  static QuizQuestionType _parseType(String raw) {
    switch (raw) {
      case 'fill_in_blank':
        return QuizQuestionType.fillInBlank;
      case 'sentence_reorder':
        return QuizQuestionType.multipleChoice;
      default:
        return QuizQuestionType.multipleChoice;
    }
  }
}

class GrammarQuizScreen extends StatefulWidget {
  final String grammarTopic;
  final String grammarExplanation;
  final String level;
  final List<DailyWord> words;
  final int batchNumber;

  const GrammarQuizScreen({
    super.key,
    required this.grammarTopic,
    required this.grammarExplanation,
    required this.level,
    required this.words,
    this.batchNumber = 1,
  });

  @override
  State<GrammarQuizScreen> createState() => _GrammarQuizScreenState();
}

class _GrammarQuizScreenState extends State<GrammarQuizScreen> {
  List<QuizQuestion> _questions = [];
  bool _loading = true;
  String? _error;

  int _currentIndex = 0;
  int? _selectedOption;
  bool _answered = false;
  int _correctCount = 0;

  final List<_MistakeRecord> _mistakes = [];

  int _attemptCount = 0;
  static const int _targetQuestionCount = 5;
  static const int _maxRetries = 3;

  @override
  void initState() {
    super.initState();
    _generateQuestions();
  }

  GermanLevel get _levelEnum {
    switch (widget.level) {
      case 'a2':
        return GermanLevel.a2;
      case 'b1':
        return GermanLevel.b1;
      case 'b2':
        return GermanLevel.b2;
      default:
        return GermanLevel.a1;
    }
  }

  bool _isValidQuestion(QuizQuestion q) {
    return q.questionText.trim().length > 10 &&
        q.options.length >= 2 &&
        q.correctIndex >= 0 &&
        q.correctIndex < q.options.length &&
        q.explanation.trim().isNotEmpty;
  }

  List<QuizQuestion> _generateFallbackQuestions(
      int count, List<String> words) {
    final fallbacks = <QuizQuestion>[];
    final sampleWords = words.isEmpty
        ? (AppConfig.learningLang == 'en'
            ? [
                'the man',
                'a woman',
                'to go',
                'to speak',
                'to eat',
                'to drink',
                'to learn',
                'happy',
              ]
            : [
                'der Mann',
                'die Frau',
                'das Kind',
                'gehen',
                'sprechen',
                'essen',
                'trinken',
                'lernen',
              ])
        : words;

    final explanations = AppConfig.learningLang == 'en'
        ? [
            'تدرب على الـ articles مع كل اسم جديد — a/an/the مهمين جداً.',
            'الأفعال بتتصرف حسب الزمن — احفظ التصريفات الأساسية أولاً.',
            'حروف الجر في الإنجليزي محيرة — اتعلمهم مع السياق.',
            'ترتيب الجملة الإنجليزية: Subject + Verb + Object دايماً.',
            'الصفات في الإنجليزي بتيجي قبل الاسم دايماً.',
          ]
        : [
            'اتدرب على الأرتيكيلات مع كل اسم جديد — دي أساس اللغة الألمانية.',
            'الفعل بيتصرف حسب الفاعل — احفظ التصريفات الأساسية أولاً.',
            'حروف الجر بتغير الحالة الإعرابية — ركز على accusative vs dative.',
            'الجملة الألمانية الفعل بييجي في المركز التاني غالباً.',
            'الصفات بتاخد نهايات مختلفة حسب الأرتيكيل والحالة.',
          ];

    for (int i = 0; i < count; i++) {
      final word = sampleWords[i % sampleWords.length];
      final isArticle = i % 3 == 0;
      fallbacks.add(QuizQuestion(
        type: isArticle
            ? QuizQuestionType.multipleChoice
            : QuizQuestionType.fillInBlank,
        questionText: isArticle
            ? 'What is the correct article for "$word"?'
            : 'Complete: Ich _____ heute Deutsch. ($word)',
        arabicHint: isArticle
            ? 'اختر الأرتيكيل الصح'
            : 'اختر الفعل المناسب في الفراغ',
        options: isArticle
            ? ['der', 'die', 'das', 'die (plural)']
            : ['gehe', 'gehst', 'geht', 'gehen'],
        correctIndex: (i * 2) % 4,
        explanation: explanations[i % explanations.length],
      ));
    }
    return fallbacks;
  }

  Future<void> _generateQuestions() async {
    setState(() {
      _loading = true;
      _error = null;
      _attemptCount = 0;
    });

    List<QuizQuestion> questions = [];

    while (_attemptCount < _maxRetries &&
        questions.length < _targetQuestionCount) {
      _attemptCount++;

      try {
        final wordList =
            widget.words.take(8).map((w) => w.german).toList();
        final levelHint = _levelEnum.promptHint;

        final isEnglish = AppConfig.learningLang == 'en';
        final langLabel = isEnglish ? 'الإنجليزي' : 'الألماني';
        final langCode = isEnglish ? 'English' : 'Deutsch';
        final grammarNote = isEnglish
            ? 'tenses, articles, prepositions, phrasal verbs'
            : 'der/die/das, Kasus, Verb, Präposition';

        final prompt = '''
أنت مدرس $langLabel محترف بتعمل اختبار قصير لطالب مصري.

📚 موضوع القاعدة: "${widget.grammarTopic}"
📝 شرح القاعدة: "${widget.grammarExplanation}"
🎯 مستوى الطالب: $levelHint
🔤 كلمات من الدرس ($langCode) — استخدم 3-4 منهم في الأسئلة: ${wordList.join(', ')}
📌 نوع القواعد المتوقعة: $grammarNote

⚠️ متطلبات صارمة جداً:
1. ارجع **بالضبط 5 أسئلة** فقط — لا أقل ولا أكثر.
2. خلي الأسئلة متنوعة: 3 multiple_choice + 2 fill_in_blank.
3. كل سؤال لازم يختبر فهم القاعدة بشكل مباشر وواضح.
4. استخدم الكلمات من الدرس في الأمثلة بشكل طبيعي.
5. ارجع JSON نقي فقط — من غير markdown، من غير \`\`\`، من غير أي نص زيادة قبل أو بعد.

📦 شكل الـ JSON المطلوب بالضبط:
{
  "questions": [
    {
      "type": "multiple_choice",
      "question": "جملة ألمانية بها ___ مكان الفراغ",
      "arabic_hint": "توضيح بسيط بالعامية المصرية",
      "options": ["خيار 1", "خيار 2", "خيار 3", "خيار 4"],
      "correct_index": 0,
      "explanation": "شرح الإجابة بالعامية في جملة أو اتنين"
    }
  ]
}
''';

        final raw = await AiService.ask(prompt).timeout(
          const Duration(seconds: 45),
          onTimeout: () => throw TimeoutException('AI response timed out'),
        );

        final json = parseJson(raw);
        var parsedQuestions =
            (json['questions'] as List<dynamic>? ?? [])
                .map((e) =>
                    QuizQuestion.fromJson(e as Map<String, dynamic>))
                .where(_isValidQuestion)
                .toList();

        final seen = <String>{};
        parsedQuestions = parsedQuestions.where((q) {
          final key = q.questionText.trim().toLowerCase();
          return seen.add(key);
        }).toList();

        questions.addAll(parsedQuestions);

        if (questions.length >= _targetQuestionCount) break;

        if (_attemptCount < _maxRetries) {
          await Future.delayed(
              Duration(milliseconds: 600 * _attemptCount));
        }
      } catch (e) {
        if (_attemptCount >= _maxRetries) {
          questions = _generateFallbackQuestions(
            _targetQuestionCount,
            widget.words.take(8).map((w) => w.german).toList(),
          );
          break;
        }
        await Future.delayed(
            Duration(milliseconds: 800 * _attemptCount));
      }
    }

    if (questions.isEmpty) {
      questions = _generateFallbackQuestions(
        _targetQuestionCount,
        widget.words.take(8).map((w) => w.german).toList(),
      );
    }

    if (questions.length > _targetQuestionCount) {
      questions = questions.sublist(0, _targetQuestionCount);
    }

    if (mounted) {
      setState(() {
        _questions = questions;
        _loading = false;
      });
    }
  }

  void _selectOption(int index) {
    if (_answered) return;
    setState(() {
      _selectedOption = index;
      _answered = true;
      final q = _questions[_currentIndex];
      if (index == q.correctIndex) {
        _correctCount++;
      } else {
        _mistakes.add(_MistakeRecord(
          questionIndex: _currentIndex + 1,
          questionText: q.questionText,
          explanation: q.explanation,
        ));
      }
    });
  }

  void _next() {
    if (_currentIndex < _questions.length - 1) {
      setState(() {
        _currentIndex++;
        _selectedOption = null;
        _answered = false;
      });
    } else {
      _showResults();
    }
  }

  void _showResults() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _QuizResultScreen(
          topic: widget.grammarTopic,
          correct: _correctCount,
          total: _questions.length,
          batchNumber: widget.batchNumber,
          mistakes: List.unmodifiable(_mistakes),
          onRetry: () {
            Navigator.pop(context);
            setState(() {
              _currentIndex = 0;
              _selectedOption = null;
              _answered = false;
              _correctCount = 0;
              _mistakes.clear();
            });
            _generateQuestions();
          },
          onContinue: () {
            Navigator.pop(context);
            setState(() {
              _currentIndex = 0;
              _selectedOption = null;
              _answered = false;
              _correctCount = 0;
              _mistakes.clear();
            });
            _generateQuestions();
          },
        ),
      ),
    );
  }

  void _restart() {
    setState(() {
      _currentIndex = 0;
      _selectedOption = null;
      _answered = false;
      _correctCount = 0;
      _mistakes.clear();
    });
    _generateQuestions();
  }

  String get _aiContextPrompt {
    if (_loading || _questions.isEmpty) {
      return '''
Grammar topic  : ${widget.grammarTopic}
Level          : ${widget.level}
Explanation    : ${widget.grammarExplanation}
Status         : Loading questions…
      ''';
    }
    final q = _questions[_currentIndex];
    return '''
Grammar topic  : ${widget.grammarTopic}
Level          : ${widget.level}
Explanation    : ${widget.grammarExplanation}
Question ${_currentIndex + 1} of ${_questions.length}: ${q.questionText}
Options        : ${q.options.asMap().entries.map((e) => '${String.fromCharCode(65 + e.key)}) ${e.value}').join(' | ')}
Student answer : ${_answered ? q.options[_selectedOption!] : 'not answered yet'}
Result         : ${_answered ? (_selectedOption == q.correctIndex ? 'Correct ✅' : 'Wrong ❌ — correct was: ${q.options[q.correctIndex]}') : 'pending'}
Explanation    : ${_answered ? q.explanation : '(not revealed yet)'}
Score so far   : $_correctCount correct out of ${_currentIndex + (_answered ? 1 : 0)} answered
    ''';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgCard,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          color: AppTokens.textPrimary,
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('Grammar Quiz',
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppTokens.textPrimary)),
                if (widget.batchNumber > 1)
                  Container(
                    margin: const EdgeInsets.only(left: 8),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTokens.accent.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text('Batch ${widget.batchNumber}',
                        style: const TextStyle(
                            fontSize: 10,
                            color: AppTokens.accent,
                            fontWeight: FontWeight.w600)),
                  ),
              ],
            ),
            Text(widget.grammarTopic,
                style: const TextStyle(
                    fontSize: 11,
                    color: AppTokens.teal,
                    fontWeight: FontWeight.w500)),
          ],
        ),
        actions: [
          if (!_loading && _error == null)
            IconButton(
              icon: const Icon(Icons.refresh_rounded, size: 20),
              color: AppTokens.textSecondary,
              tooltip: 'New questions',
              onPressed: _restart,
            ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: AppTokens.border),
        ),
      ),
      // ── Body: Stack with fit: StackFit.expand so the FAB gets correct coords
      body: Stack(
        fit: StackFit.expand, // ← THE FIX: forces Stack to fill the body
        children: [
          // Main content
          _loading
              ? _buildLoading()
              : _error != null
                  ? _buildError()
                  : _buildQuiz(),

          // Draggable AI chat — floats freely over the body
          FloatingAiChatButton(
            badgeLabel: widget.grammarTopic,
            contextPrompt: _aiContextPrompt,
          ),
        ],
      ),
    );
  }

  Widget _buildLoading() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppTokens.teal.withOpacity(0.1),
                shape: BoxShape.circle,
              ),
              child: const CircularProgressIndicator(
                  color: AppTokens.teal, strokeWidth: 2.5),
            ),
            const SizedBox(height: 24),
            Text(
              'بيجهّز أسئلة على ${widget.grammarTopic}…',
              style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppTokens.textPrimary),
              textDirection: TextDirection.rtl,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            if (_attemptCount > 0 && _attemptCount < _maxRetries)
              Text('Attempt $_attemptCount/$_maxRetries...',
                  style: const TextStyle(
                      fontSize: 11, color: AppTokens.textMuted)),
            const Text('Generating 5 personalised questions',
                style:
                    TextStyle(fontSize: 12, color: AppTokens.textMuted),
                textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.wifi_off_rounded,
                color: AppTokens.danger, size: 48),
            const SizedBox(height: 16),
            const Text('Could not generate quiz',
                style: TextStyle(
                    color: AppTokens.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(_error ?? '',
                style: const TextStyle(
                    color: AppTokens.textMuted, fontSize: 12),
                textAlign: TextAlign.center),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: _restart,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try Again'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTokens.teal,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.circular(AppTokens.radiusMd)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuiz() {
    if (_questions.isEmpty) return _buildError();

    final q = _questions[_currentIndex];
    final progress =
        (_currentIndex + (_answered ? 1 : 0)) / _questions.length;

    return Column(
      children: [
        Container(
          color: AppTokens.bgCard,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: Column(children: [
            Row(children: [
              miniPill(
                  label: 'Q ${_currentIndex + 1} / ${_questions.length}',
                  color: AppTokens.teal),
              const SizedBox(width: 8),
              miniPill(
                label: '$_correctCount correct',
                color: _correctCount > 0
                    ? AppTokens.teal
                    : AppTokens.textSecondary,
              ),
              const Spacer(),
              _QuizTypeBadge(type: q.type),
            ]),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 4,
                backgroundColor: AppTokens.bgElevated,
                valueColor:
                    const AlwaysStoppedAnimation<Color>(AppTokens.teal),
              ),
            ),
          ]),
        ),

        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppTokens.bgCard,
                    borderRadius:
                        BorderRadius.circular(AppTokens.radiusLg),
                    border: Border.all(color: AppTokens.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TappableWordText(
                        text: q.questionText,
                        style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: AppTokens.textPrimary,
                            height: 1.5),
                      ),
                      if (q.arabicHint.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(q.arabicHint,
                            style: const TextStyle(
                                fontSize: 13,
                                color: AppTokens.textSecondary,
                                height: 1.5),
                            textDirection: TextDirection.rtl),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                ...List.generate(q.options.length, (i) {
                  final isSelected = _selectedOption == i;
                  final isCorrect = i == q.correctIndex;
                  Color borderColor = AppTokens.border;
                  Color bgColor = AppTokens.bgCard;
                  Color letterBg = AppTokens.bgElevated;
                  Color letterFg = AppTokens.textSecondary;

                  if (_answered) {
                    if (isCorrect) {
                      borderColor = AppTokens.teal;
                      bgColor = AppTokens.teal.withOpacity(0.07);
                      letterBg = AppTokens.teal;
                      letterFg = Colors.white;
                    } else if (isSelected && !isCorrect) {
                      borderColor = AppTokens.danger;
                      bgColor = AppTokens.danger.withOpacity(0.06);
                      letterBg = AppTokens.danger;
                      letterFg = Colors.white;
                    }
                  } else if (isSelected) {
                    borderColor = AppTokens.accent;
                    bgColor = AppTokens.accent.withOpacity(0.07);
                    letterBg = AppTokens.accent;
                    letterFg = Colors.white;
                  }

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: GestureDetector(
                      onTap: () => _selectOption(i),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 12),
                        decoration: BoxDecoration(
                          color: bgColor,
                          borderRadius: BorderRadius.circular(
                              AppTokens.radiusMd),
                          border: Border.all(
                              color: borderColor,
                              width:
                                  _answered && isCorrect ? 1.5 : 1.0),
                        ),
                        child: Row(children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                                color: letterBg,
                                borderRadius:
                                    BorderRadius.circular(7)),
                            alignment: Alignment.center,
                            child: Text(
                              String.fromCharCode(65 + i),
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: letterFg),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(q.options[i],
                                style: const TextStyle(
                                    fontSize: 14,
                                    color: AppTokens.textPrimary,
                                    height: 1.4)),
                          ),
                          if (_answered && isCorrect)
                            const Icon(Icons.check_circle_rounded,
                                color: AppTokens.teal, size: 18),
                          if (_answered && isSelected && !isCorrect)
                            const Icon(Icons.cancel_rounded,
                                color: AppTokens.danger, size: 18),
                        ]),
                      ),
                    ),
                  );
                }),

                if (_answered && q.explanation.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTokens.gold.withOpacity(0.07),
                      borderRadius:
                          BorderRadius.circular(AppTokens.radiusMd),
                      border: Border.all(
                          color: AppTokens.gold.withOpacity(0.35)),
                    ),
                    child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.lightbulb_rounded,
                              size: 15, color: AppTokens.gold),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(q.explanation,
                                style: const TextStyle(
                                    fontSize: 13,
                                    color: AppTokens.textPrimary,
                                    height: 1.6),
                                textDirection: TextDirection.rtl),
                          ),
                        ]),
                  ),
                ],
              ],
            ),
          ),
        ),

        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
          decoration: const BoxDecoration(
            color: AppTokens.bgCard,
            border: Border(top: BorderSide(color: AppTokens.border)),
          ),
          child: SafeArea(
            top: false,
            child: _answered
                ? SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      onPressed: _next,
                      icon: Icon(
                        _currentIndex < _questions.length - 1
                            ? Icons.arrow_forward_rounded
                            : Icons.emoji_events_rounded,
                        size: 20,
                      ),
                      label: Text(
                        _currentIndex < _questions.length - 1
                            ? 'Next Question'
                            : 'See Results',
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTokens.teal,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                                AppTokens.radiusMd)),
                      ),
                    ),
                  )
                : SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: OutlinedButton(
                      onPressed: null,
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: AppTokens.border),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                                AppTokens.radiusMd)),
                      ),
                      child: const Text('Select an answer',
                          style: TextStyle(
                              color: AppTokens.textMuted, fontSize: 14)),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Result Screen
// ─────────────────────────────────────────────────────────────────────────────

class _MistakeRecord {
  final int questionIndex;
  final String questionText;
  final String explanation;
  const _MistakeRecord({
    required this.questionIndex,
    required this.questionText,
    required this.explanation,
  });
}

class _QuizResultScreen extends StatelessWidget {
  final String topic;
  final int correct;
  final int total;
  final int batchNumber;
  final List<_MistakeRecord> mistakes;
  final VoidCallback onRetry;
  final VoidCallback? onContinue;

  const _QuizResultScreen({
    required this.topic,
    required this.correct,
    required this.total,
    this.batchNumber = 1,
    required this.mistakes,
    required this.onRetry,
    this.onContinue,
  });

  @override
  Widget build(BuildContext context) {
    final pct = total == 0 ? 0 : (correct / total * 100).round();
    final color = pct >= 80
        ? AppTokens.teal
        : pct >= 50
            ? AppTokens.gold
            : AppTokens.danger;
    final emoji = pct >= 80
        ? '🎉'
        : pct >= 50
            ? '💪'
            : '📖';

    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgCard,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, size: 22),
          color: AppTokens.textPrimary,
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('Quiz Results',
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppTokens.textPrimary)),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: AppTokens.border),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Score card
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 28),
              decoration: BoxDecoration(
                color: AppTokens.bgCard,
                borderRadius: BorderRadius.circular(AppTokens.radiusLg),
                border: Border.all(color: color.withOpacity(0.4)),
              ),
              child: Column(children: [
                Text(emoji, style: const TextStyle(fontSize: 36)),
                const SizedBox(height: 10),
                Text('$correct / $total',
                    style: TextStyle(
                        fontSize: 40,
                        fontWeight: FontWeight.w800,
                        color: color)),
                Text('questions correct  ·  $pct%',
                    style: const TextStyle(
                        fontSize: 13,
                        color: AppTokens.textSecondary)),
                const SizedBox(height: 4),
                if (batchNumber > 1)
                  Text('Batch $batchNumber completed',
                      style: const TextStyle(
                          fontSize: 11, color: AppTokens.accent)),
                Text(topic,
                    style: const TextStyle(
                        fontSize: 12, color: AppTokens.textMuted)),
              ]),
            ),
            const SizedBox(height: 20),

            // Mistakes review
            if (mistakes.isNotEmpty) ...[
              Row(children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppTokens.danger.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.rate_review_rounded,
                      size: 15, color: AppTokens.danger),
                ),
                const SizedBox(width: 10),
                const Text('Review Mistakes',
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppTokens.textPrimary)),
              ]),
              const SizedBox(height: 12),
              ...mistakes.map((m) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppTokens.bgCard,
                        borderRadius:
                            BorderRadius.circular(AppTokens.radiusMd),
                        border: Border.all(
                            color: AppTokens.danger.withOpacity(0.25)),
                      ),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(12, 10, 12, 8),
                              child: Text(
                                  'Q${m.questionIndex}   ${m.questionText}',
                                  style: const TextStyle(
                                      fontSize: 13,
                                      color: AppTokens.textPrimary,
                                      fontWeight: FontWeight.w600,
                                      height: 1.4)),
                            ),
                            const Divider(
                                height: 1, color: AppTokens.border),
                            Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(12, 9, 12, 11),
                              child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    const Icon(Icons.lightbulb_rounded,
                                        size: 14, color: AppTokens.gold),
                                    const SizedBox(width: 7),
                                    Expanded(
                                      child: Text(m.explanation,
                                          style: const TextStyle(
                                              fontSize: 13,
                                              color: AppTokens.textPrimary,
                                              height: 1.6),
                                          textDirection: TextDirection.rtl),
                                    ),
                                  ]),
                            ),
                          ]),
                    ),
                  )),
              const SizedBox(height: 8),
            ] else ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 16),
                decoration: BoxDecoration(
                  color: AppTokens.teal.withOpacity(0.06),
                  borderRadius:
                      BorderRadius.circular(AppTokens.radiusMd),
                  border: Border.all(
                      color: AppTokens.teal.withOpacity(0.3)),
                ),
                child: const Column(children: [
                  Icon(Icons.star_rounded,
                      color: AppTokens.teal, size: 24),
                  SizedBox(height: 6),
                  Text('Perfect score! No mistakes.',
                      style: TextStyle(
                          color: AppTokens.teal,
                          fontWeight: FontWeight.w600)),
                ]),
              ),
              const SizedBox(height: 8),
            ],

            if (onContinue != null) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: onContinue,
                  icon:
                      const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('5 More Questions',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTokens.accent,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(AppTokens.radiusMd)),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],

            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.replay_rounded, size: 18),
                label: const Text('Try Again',
                    style: TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w700)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTokens.teal,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(AppTokens.radiusMd)),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton.icon(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_rounded, size: 18),
                label: const Text('Back to Lesson',
                    style: TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTokens.textSecondary,
                  side: BorderSide(color: AppTokens.border),
                  shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(AppTokens.radiusMd)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Small helpers
// ─────────────────────────────────────────────────────────────────────────────

class _QuizTypeBadge extends StatelessWidget {
  const _QuizTypeBadge({required this.type});
  final QuizQuestionType type;

  @override
  Widget build(BuildContext context) {
    final label = type == QuizQuestionType.fillInBlank
        ? 'Fill in blank'
        : 'Multiple choice';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppTokens.accent.withOpacity(0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTokens.accent.withOpacity(0.3)),
      ),
      child: Text(label,
          style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: AppTokens.accent)),
    );
  }
}