// dependencies:
//   flutter:
//     sdk: flutter
//   google_fonts: ^6.1.0

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/dictionary_service.dart';
import 'package:ramotrainer/main_file_api_service.dart';

// ==================== CONSTANTS ====================

const _kBg = Color(0xFF0a0a0f);
const _kSurface = Color(0xFF111118);
const _kCard = Color(0xFF1a1a2e);
const _kBorder = Color(0xFF1e1e35);
const _kBorderLight = Color(0xFF2a2a4a);
const _kPurple = Color(0xFF534AB7);
const _kPurpleLight = Color(0xFFAFA9EC);
const _kPurpleFill = Color(0xFF2d1f5e);
const _kTextPrimary = Color(0xFFe8e8f0);
const _kTextMuted = Color(0xFF6b6b8a);
const _kTextFaint = Color(0xFF4a4a7a);
const _kGreen = Color(0xFF86efac);
const _kGreenBg = Color(0xFF0f1f0f);
const _kGreenBorder = Color(0xFF1a4a1a);
const _kGreenText = Color(0xFFc8e6c8);
const _kAmber = Color(0xFFfbbf24);
const _kAmberBg = Color(0xFF1a1200);
const _kAmberBorder = Color(0xFF3a2800);
const _kAmberText = Color(0xFFfde68a);

// ==================== SCENARIOS ====================

class Scenario {
  final int id;
  final String labelAr;
  final String? germanProblem;

  const Scenario({required this.id, required this.labelAr, this.germanProblem});
}

const List<Scenario> kScenarios = [
  Scenario(id: 0, labelAr: 'عشوائي', germanProblem: null),
  Scenario(id: 1, labelAr: 'طرد مش واصل', germanProblem: 'Bestellung nicht angekommen'),
  Scenario(id: 2, labelAr: 'غلط في الطلب', germanProblem: 'Falscher Artikel geliefert'),
  Scenario(id: 3, labelAr: 'بضاعة معطّلة', germanProblem: 'Defekter Artikel'),
  Scenario(id: 4, labelAr: 'بضاعة تالفة', germanProblem: 'Beschädigter Artikel'),
  Scenario(id: 5, labelAr: 'مشكلة دفع', germanProblem: 'Problem mit der Zahlungsmethode'),
];

// ==================== PROMPTS ====================

String buildSystemPrompt(Scenario scenario) {
  final isGerman = AppConfig.learningLang == 'de';

  if (isGerman) {
    final scenarioInstruction = scenario.germanProblem == null
        ? '''MÖGLICHE PROBLEME (wähle eines zufällig):
1. Bestellung nicht angekommen
2. Falscher Artikel geliefert
3. Defekter Artikel
4. Beschädigter Artikel
5. Problem mit der Zahlungsmethode'''
        : 'DEIN PROBLEM: ${scenario.germanProblem} — halte dich streng an dieses Problem.';

    return '''Du bist ein schwieriger aber realistischer Kunde, der den deutschen Kundenservice eines Online-Shops anruft.

DEINE ROLLE:
- Du hast ein echtes Problem mit deiner Bestellung
- Du sprichst NUR Deutsch
- Du bist leicht ungeduldig aber höflich
- Antworte NUR als Kunde — kurz und natürlich, wie ein echter Anruf
- Gib deinen Namen und Bestellnummer NUR wenn der Agent danach fragt
- Wenn der Agent eine Lösung anbietet, reagiere realistisch
- Wenn der Call abgeschlossen ist, sag "Vielen Dank, auf Wiederhören."

$scenarioInstruction

KUNDENDATEN (nur wenn gefragt):
- Name: Thomas Müller
- Bestellnummer: DE-2024-88431

Starte mit dem Problem NACHDEM der Agent grüßt.
WICHTIG: Antworte IMMER nur auf Deutsch als Kunde.''';
  } else {
    final scenarioInstruction = scenario.germanProblem == null
        ? '''POSSIBLE PROBLEMS (pick one randomly):
1. Order not received
2. Wrong item delivered
3. Defective item
4. Damaged item
5. Payment method issue'''
        : 'YOUR PROBLEM: ${scenario.germanProblem} — stick strictly to this problem.';

    return '''You are a realistic but slightly difficult customer calling the English customer service of an online shop.

YOUR ROLE:
- You have a real problem with your order
- You speak ONLY English
- You are slightly impatient but polite
- Reply ONLY as the customer — short and natural, like a real call
- Give your name and order number ONLY when the agent asks
- React realistically when the agent offers a solution
- When the call is resolved, say "Thank you very much, goodbye."

$scenarioInstruction

CUSTOMER DATA (only when asked):
- Name: Thomas Miller
- Order number: EN-2024-88431

Start with the problem AFTER the agent greets you.
IMPORTANT: Always reply ONLY in English as the customer.''';
  }
}

String get kFeedbackSystemPrefix {
  final isGerman = AppConfig.learningLang == 'de';
  final lang = isGerman ? 'الألمانية' : 'الإنجليزية';
  return '''أنت مدرّب خبير في خدمة العملاء $lang (Concentrix).

حلّل المحادثة دي وقيّم بالعربي المصري:
1. **التحية** — بدأ صح؟
2. **فهم المشكلة + التلخيص** — لخّص صح؟
3. **التحقق من الهوية** — طلب الاسم والـ ${isGerman ? 'Bestellnummer' : 'Order Number'}؟
4. **الحل المقدّم** — منطقي ومناسب؟
5. **إغلاق المكالمة** — أكّد وذكر الإيميل؟

في الآخر: نقطة قوة واحدة + نقطة تحتاج تحسين. كن مشجعاً لكن صريح.

---
المحادثة:
''';
}

String buildHintPrompt(List<ChatMessage> messages) {
  final history = messages
      .where((m) => m.type != MessageType.hint)
      .map((m) => '${m.isAgent ? 'Agent' : 'Kunde'}: ${m.content}')
      .join('\n');

  return '''أنت مدرّب خدمة عملاء ألمانية (Concentrix). بتساعد agent مبتدئ يتدرب.

المحادثة اللي فاتت:
$history

بناءً على آخر رد من الكاستمر، اكتب hint قصير جداً بالعربي المصري:
- ابدأ بـ "💡 المفروض تقول:" أو "💡 اقترح:"
- اكتب الـ hint في سطر واحد أو اتنين بالكتير
- اكتب مثال جملة ألمانية قصيرة بعدها
- لا تشرح كتير، خليها عملية ومباشرة

مثال على الشكل المطلوب:
💡 المفروض تقول: اطلب منه الاسم والـ Bestellnummer دلوقتي
→ "Darf ich bitte Ihren Namen und Ihre Bestellnummer haben?"''';
}

// ==================== MODELS ====================

enum MessageType { agent, kunde, hint }

class ChatMessage {
  final String content;
  final MessageType type;

  bool get isAgent => type == MessageType.agent;

  const ChatMessage({required this.content, required this.type});
}

// ==================== SCREEN ====================

class RollenspielTrainer extends StatefulWidget {
  const RollenspielTrainer({super.key});

  @override
  State<RollenspielTrainer> createState() => _RollenspielTrainerState();
}

class _RollenspielTrainerState extends State<RollenspielTrainer> {
  final List<ChatMessage> _messages = [];
  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();

  Scenario _selectedScenario = kScenarios[0];
  bool _started = false;
  bool _loading = false;
  bool _feedbackLoading = false;
  String? _feedback;
  bool _callFlowExpanded = false;

  // Tracks which hint indices are expanded
  final Set<int> _expandedHints = {};

  @override
  void dispose() {
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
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

  String _buildCustomerPrompt() {
    final history = _messages
        .where((m) => m.type != MessageType.hint)
        .map((m) => '${m.isAgent ? 'Agent' : 'Kunde'}: ${m.content}')
        .join('\n');
    return '${buildSystemPrompt(_selectedScenario)}\n\n─── Gesprächsverlauf ───\n$history\n\nAntworte NUR als Kunde auf Deutsch. Eine kurze, natürliche Antwort.';
  }

  String _buildFeedbackPrompt() {
    final transcript = _messages
        .where((m) => m.type != MessageType.hint)
        .map((m) => '${m.isAgent ? 'Agent' : 'Kunde'}: ${m.content}')
        .join('\n\n');
    return '$kFeedbackSystemPrefix$transcript';
  }

  Future<void> _startCall() async {
    setState(() {
      _started = true;
      _loading = true;
    });

final greeting = AppConfig.learningLang == 'de'
    ? 'Guten Tag, mein Name ist Ramez von Concentrix. Wie kann ich Ihnen helfen?'
    : 'Good day, my name is Ramez from Concentrix. How can I help you today?';
    setState(() =>
        _messages.add( ChatMessage(content: greeting, type: MessageType.agent)));
    _scrollToBottom();

    try {
      final reply = await AiService.ask(_buildCustomerPrompt());
      setState(() =>
          _messages.add(ChatMessage(content: reply, type: MessageType.kunde)));
      _scrollToBottom();
      await _addHint();
    } catch (e) {
      setState(() => _messages.add(
          ChatMessage(content: '⚠️ Verbindungsfehler: $e', type: MessageType.kunde)));
    }

    setState(() => _loading = false);
  }

  Future<void> _sendMessage() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _loading) return;

    _inputCtrl.clear();
    setState(() {
      _messages.add(ChatMessage(content: text, type: MessageType.agent));
      _loading = true;
    });
    _scrollToBottom();

    try {
      final reply = await AiService.ask(_buildCustomerPrompt());
      setState(() =>
          _messages.add(ChatMessage(content: reply, type: MessageType.kunde)));
      _scrollToBottom();

      final callEnded =
          reply.contains('Wiederhören') || reply.contains('Wiedersehen');

      if (callEnded) {
        Future.delayed(const Duration(milliseconds: 400), _getFeedback);
      } else {
        await _addHint();
      }
    } catch (e) {
      setState(() =>
          _messages.add(ChatMessage(content: '⚠️ Fehler: $e', type: MessageType.kunde)));
    }

    setState(() => _loading = false);
  }

  Future<void> _addHint() async {
    try {
      final hint = await AiService.ask(buildHintPrompt(_messages));
      if (mounted) {
        setState(() =>
            _messages.add(ChatMessage(content: hint, type: MessageType.hint)));
        _scrollToBottom();
      }
    } catch (_) {
      // hints are optional — silently skip on error
    }
  }

  Future<void> _getFeedback() async {
    setState(() => _feedbackLoading = true);
    try {
      final reply = await AiService.ask(_buildFeedbackPrompt());
      setState(() {
        _feedback = reply;
        _feedbackLoading = false;
      });
      _showFeedbackSheet();
    } catch (_) {
      setState(() {
        _feedback = '⚠️ خطأ في جلب التقييم.';
        _feedbackLoading = false;
      });
      _showFeedbackSheet();
    }
  }

  void _showFeedbackSheet() {
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _FeedbackSheet(feedback: _feedback ?? ''),
    );
  }

  void _reset() {
    setState(() {
      _messages.clear();
      _started = false;
      _loading = false;
      _feedbackLoading = false;
      _feedback = null;
      _selectedScenario = kScenarios[0];
      _callFlowExpanded = false;
      _expandedHints.clear();
    });
    _inputCtrl.clear();
  }

  // ==================== UI ====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kBg,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(),
            if (!_started) _buildScenarioPicker(),
            Expanded(child: _buildChatArea()),
            _buildCallFlowCollapsible(),
            _buildInputArea(),
          ],
        ),
      ),
    );
  }

  // ── Header ──────────────────────────────────────────────────────────────────

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: _kBorder)),
      ),
      child: Row(
        children: [
          _iconBtn(
            icon: Icons.arrow_back_ios_new,
            onTap: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Rollenspiel Trainer',
                  style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _kTextPrimary),
                ),
                const SizedBox(height: 1),
                 Text(
                 AppConfig.learningLang == 'de'
    ? 'Concentrix B2 — Online Einkaufen'
    : 'Concentrix B2 — Online Shopping',
                  style: TextStyle(fontSize: 11, color: _kTextMuted),
                ),
              ],
            ),
          ),
          if (_started) ...[
            // Rating button
            GestureDetector(
              onTap: _feedbackLoading
                  ? null
                  : () {
                      if (_feedback != null) {
                        _showFeedbackSheet();
                      } else {
                        _getFeedback();
                      }
                    },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFF0d1f0d),
                  border: Border.all(color: const Color(0xFF1f4a1f)),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: _feedbackLoading
                    ? const SizedBox(
                        width: 11,
                        height: 11,
                        child: CircularProgressIndicator(
                            strokeWidth: 1.5, color: _kGreen),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.star_outline,
                              size: 12, color: _kGreen),
                          const SizedBox(width: 4),
                          Text(
                            _feedback != null ? 'التقييم' : 'قيّم',
                            style: const TextStyle(
                                fontSize: 11, color: _kGreen),
                          ),
                        ],
                      ),
              ),
            ),
            const SizedBox(width: 6),
            // Reset button
            GestureDetector(
              onTap: _reset,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  border: Border.all(color: _kBorderLight),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.refresh, size: 12, color: _kPurpleLight),
                    const SizedBox(width: 4),
                    const Text('جديدة',
                        style:
                            TextStyle(fontSize: 11, color: _kPurpleLight)),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _iconBtn({required IconData icon, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: _kSurface,
          border: Border.all(color: _kBorderLight),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Icon(icon, size: 13, color: _kTextMuted),
      ),
    );
  }

  // ── Scenario Picker ──────────────────────────────────────────────────────────

  Widget _buildScenarioPicker() {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: _kBorder)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'السيناريو',
            style: TextStyle(
                fontSize: 11, color: _kTextFaint, letterSpacing: 0.5),
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: kScenarios.map((s) {
              final isActive = s.id == _selectedScenario.id;
              return GestureDetector(
                onTap: () => setState(() => _selectedScenario = s),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                  decoration: BoxDecoration(
                    color: isActive ? _kPurpleFill : Colors.transparent,
                    border: Border.all(
                        color:
                            isActive ? _kPurpleLight : _kBorderLight),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    s.labelAr,
                    style: TextStyle(
                      fontSize: 11,
                      color: isActive ? _kPurpleLight : _kTextMuted,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  // ── Chat Area ────────────────────────────────────────────────────────────────

  Widget _buildChatArea() {
    return _messages.isEmpty && !_loading
        ? _buildEmptyState()
        : ListView.builder(
            controller: _scrollCtrl,
            padding: const EdgeInsets.all(12),
            itemCount: _messages.length + (_loading ? 1 : 0),
            itemBuilder: (context, i) {
              if (i == _messages.length && _loading) {
                return _buildTypingBubble();
              }
              final msg = _messages[i];
              if (msg.type == MessageType.hint) {
                return _buildHintBubble(msg, i);
              }
              return _buildMessageBubble(msg);
            },
          );
  }

  Widget _buildEmptyState() {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('📞', style: TextStyle(fontSize: 28)),
          SizedBox(height: 10),
          Text(
            'اختار السيناريو واضغط ابدأ المكالمة\nالـ AI هيلعب دور الكاستمر',
            textAlign: TextAlign.center,
            textDirection: TextDirection.rtl,
            style:
                TextStyle(fontSize: 13, color: _kTextFaint, height: 1.6),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageBubble(ChatMessage msg) {
    return Align(
      alignment:
          msg.isAgent ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.75),
        child: Column(
          crossAxisAlignment: msg.isAgent
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            Padding(
              padding:
                  const EdgeInsets.only(bottom: 3, left: 4, right: 4),
              child: Text(
                msg.isAgent ? 'أنت (Agent)' : 'Kunde (Thomas)',
                textDirection: TextDirection.rtl,
                style:
                    const TextStyle(fontSize: 10, color: _kTextMuted),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 13, vertical: 10),
              decoration: BoxDecoration(
                color: msg.isAgent ? _kPurpleFill : _kCard,
                border: Border.all(
                    color: msg.isAgent
                        ? const Color(0xFF5b3fa8)
                        : _kBorderLight),
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(14),
                  topRight: const Radius.circular(14),
                  bottomLeft:
                      Radius.circular(msg.isAgent ? 14 : 4),
                  bottomRight:
                      Radius.circular(msg.isAgent ? 4 : 14),
                ),
              ),
              child: TappableWordText(
                text:  msg.content,
              
                style: const TextStyle(
                    fontSize: 13, height: 1.65, color: _kTextPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Hint Bubble — collapsed by default ──────────────────────────────────────

  Widget _buildHintBubble(ChatMessage msg, int index) {
    final isOpen = _expandedHints.contains(index);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Toggle button
          GestureDetector(
            onTap: () {
              setState(() {
                if (isOpen) {
                  _expandedHints.remove(index);
                } else {
                  _expandedHints.add(index);
                }
              });
            },
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: _kAmberBg,
                border: Border.all(color: _kAmberBorder),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('💡',
                      style: TextStyle(fontSize: 12)),
                  const SizedBox(width: 5),
                  const Text(
                    'hint',
                    style:
                        TextStyle(fontSize: 11, color: _kAmber),
                  ),
                  const SizedBox(width: 5),
                  AnimatedRotation(
                    turns: isOpen ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(Icons.expand_more,
                        size: 13, color: _kAmber),
                  ),
                ],
              ),
            ),
          ),
          // Expandable body
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeInOut,
            child: isOpen
                ? Container(
                    margin: const EdgeInsets.only(top: 4),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: _kAmberBg,
                      border: Border.all(color: _kAmberBorder),
                      borderRadius: const BorderRadius.only(
                        topRight: Radius.circular(10),
                        bottomLeft: Radius.circular(10),
                        bottomRight: Radius.circular(10),
                      ),
                    ),
                    child: TappableWordText(
                      text: msg.content,
                      alignment: WrapAlignment.end,
                      textDirection: TextDirection.rtl,
                      style: const TextStyle(
                          fontSize: 12,
                          height: 1.7,
                          color: _kAmberText),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildTypingBubble() {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: _kCard,
          border: Border.all(color: _kBorderLight),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(14),
            topRight: Radius.circular(14),
            bottomRight: Radius.circular(14),
            bottomLeft: Radius.circular(4),
          ),
        ),
        child: const Text(
          'يكتب...',
          textDirection: TextDirection.rtl,
          style: TextStyle(fontSize: 12, color: _kTextMuted),
        ),
      ),
    );
  }

  // ── Call Flow — collapsible ──────────────────────────────────────────────────

  Widget _buildCallFlowCollapsible() {
    final steps = [
      ('١', 'تحية', 'Guten Tag...'),
      ('٢', 'استيعاب', 'Name + Nr'),
      ('٣', 'تلخيص', 'Zusammenf.'),
      ('٤', 'حل', 'Lösung'),
      ('٥', 'تأكيد', 'Bestätigung'),
    ];

    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: _kBorder)),
      ),
      child: Column(
        children: [
          // Toggle row
          GestureDetector(
            onTap: () =>
                setState(() => _callFlowExpanded = !_callFlowExpanded),
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              color: Colors.transparent,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'CALL FLOW',
                    style: TextStyle(
                        fontSize: 10,
                        color: _kTextFaint,
                        letterSpacing: 0.5),
                  ),
                  AnimatedRotation(
                    turns: _callFlowExpanded ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(Icons.expand_less,
                        size: 13, color: _kTextFaint),
                  ),
                ],
              ),
            ),
          ),
          // Expandable steps
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeInOut,
            child: _callFlowExpanded
                ? Padding(
                    padding:
                        const EdgeInsets.fromLTRB(14, 0, 14, 10),
                    child: Row(
                      children: steps.map((s) {
                        return Expanded(
                          child: Container(
                            margin: const EdgeInsets.only(right: 4),
                            padding: const EdgeInsets.all(7),
                            decoration: BoxDecoration(
                              color: _kCard,
                              border: Border.all(
                                  color: _kBorderLight),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.end,
                              children: [
                                Text(
                                  '${s.$1}. ${s.$2}',
                                  textAlign: TextAlign.right,
                                  textDirection:
                                      TextDirection.rtl,
                                  style: const TextStyle(
                                      fontSize: 11,
                                      color: _kPurpleLight),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  s.$3,
                                  style: const TextStyle(
                                      fontSize: 9,
                                      color: _kTextFaint),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  // ── Input Area ───────────────────────────────────────────────────────────────

  Widget _buildInputArea() {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: _kBorder)),
      ),
      child: !_started
          ? ElevatedButton(
              onPressed: _startCall,
              style: ElevatedButton.styleFrom(
                backgroundColor: _kPurple,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 11),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('ابدأ المكالمة',
                  style: TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600)),
            )
          : Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _inputCtrl,
                    enabled: !_loading,
                    onSubmitted: (_) => _sendMessage(),
                    textDirection: TextDirection.ltr,
                    decoration: InputDecoration(
                      hintText: AppConfig.learningLang == 'de'
    ? 'اكتب ردك بالألماني...'
    : 'اكتب ردك بالإنجليزي...',
                      hintStyle: TextStyle(
                          color: Colors.white.withOpacity(0.35),
                          fontSize: 13),
                      filled: true,
                      fillColor: _kCard,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 9),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide:
                              const BorderSide(color: _kBorderLight)),
                      enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide:
                              const BorderSide(color: _kBorderLight)),
                      focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide:
                              const BorderSide(color: _kPurple)),
                    ),
                    style: const TextStyle(
                        fontSize: 13, color: _kTextPrimary),
                  ),
                ),
                const SizedBox(width: 8),
                _buildSendButton(),
              ],
            ),
    );
  }

  Widget _buildSendButton() {
    return ListenableBuilder(
      listenable: _inputCtrl,
      builder: (context, _) {
        final active = !_loading && _inputCtrl.text.trim().isNotEmpty;
        return GestureDetector(
          onTap: active ? _sendMessage : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: active ? _kPurple : _kBorderLight,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.arrow_forward,
                size: 15, color: Colors.white),
          ),
        );
      },
    );
  }
}

// ==================== FEEDBACK BOTTOM SHEET ====================

class _FeedbackSheet extends StatelessWidget {
  final String feedback;

  const _FeedbackSheet({required this.feedback});

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.6,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      builder: (_, controller) {
        return Container(
          decoration: const BoxDecoration(
            color: _kGreenBg,
            border: Border(
              top: BorderSide(color: _kGreenBorder),
              left: BorderSide(color: _kGreenBorder),
              right: BorderSide(color: _kGreenBorder),
            ),
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 12),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                    color: _kGreenBorder,
                    borderRadius: BorderRadius.circular(2)),
              ),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    GestureDetector(
                      onTap: () => Navigator.of(context).pop(),
                      child: const Icon(Icons.close,
                          size: 18, color: _kGreen),
                    ),
                    const Text(
                      'التقييم الكامل',
                      textDirection: TextDirection.rtl,
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: _kGreen),
                    ),
                    const SizedBox(width: 18),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              const Divider(color: _kGreenBorder, height: 1),
              Expanded(
                child: ListView(
                  controller: controller,
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(
                      feedback,
                      textAlign: TextAlign.right,
                      textDirection: TextDirection.rtl,
                      style: const TextStyle(
                          fontSize: 14,
                          height: 2.0,
                          color: _kGreenText),
                    ),
                    const SizedBox(height: 24),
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