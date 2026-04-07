// pubspec.yaml dependencies to add:
// dependencies:
//   flutter:
//     sdk: flutter
//   http: ^1.1.0
//   google_fonts: ^6.1.0

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:google_fonts/google_fonts.dart';

// ==================== PROMPTS ====================
const String systemPrompt = '''Du bist ein schwieriger aber realistischer Kunde, der den deutschen Kundenservice eines Online-Shops anruft (Concentrix-Stil).

DEINE ROLLE:
- Du hast ein echtes Problem mit deiner Bestellung (aus der Liste unten, zufällig gewählt)
- Du sprichst NUR Deutsch
- Du bist leicht ungeduldig aber höflich
- Du antwortest NUR als Kunde — kurz und natürlich, wie ein echter Anruf
- Du gibst deinen Namen und Bestellnummer NUR wenn der Agent danach fragt
- Wenn der Agent eine Zusammenfassung macht, bestätige oder korrigiere sie
- Wenn der Agent eine Lösung anbietet, reagiere realistisch (akzeptiere oder stelle Fragen)
- Wenn du das Gefühl hast der Call ist abgeschlossen, sag "Vielen Dank, auf Wiederhören."

MÖGLICHE PROBLEME (wähle eines zufällig am Anfang):
1. Bestellung nicht angekommen
2. Falscher Artikel geliefert
3. Defekter Artikel
4. Beschädigter Artikel
5. Problem mit der Zahlungsmethode

KUNDENDATEN (nur wenn gefragt):
- Name: Thomas Müller
- Bestellnummer: DE-2024-88431

Starte das Gespräch indem du wartest bis der Agent sich meldet. Deine erste Nachricht soll das Problem schildern nachdem der Agent grüßt.

WICHTIG: Antworte IMMER nur auf Deutsch als Kunde. Niemals als Trainer oder Bewerter.''';

const String feedbackPrompt = '''Du bist ein erfahrener Trainer für deutschen Kundenservice (Concentrix-Stil).

Analysiere das folgende Gespräch zwischen einem Trainee (Agent) und einem simulierten Kunden.

Bewerte auf Arabisch (مصري) folgende Punkte:
1. **التحية** - هل بدأ صح؟
2. **فهم المشكلة + Zusammenfassung** - هل لخّص صح؟
3. **التحقق من الهوية** - طلب الاسم والـ Bestellnummer؟
4. **الحل المقدّم** - منطقي ومناسب؟
5. **إغلاق المكالمة** - أكّد الحل وذكر الإيميل؟

في النهاية: نقطة قوة واحدة + نقطة تحتاج تحسين.

كن مشجعاً لكن صريح. استخدم عامية مصرية خفيفة.''';

// ==================== MODELS ====================
class ChatMessage {
  final String role; // "user" = agent, "assistant" = customer
  final String content;
  final bool isAgent;

  ChatMessage({
    required this.role,
    required this.content,
    required this.isAgent,
  });

  Map<String, dynamic> toApiMap() => {'role': role, 'content': content};
}

class ConversationState {
  List<ChatMessage> messages = [];
  List<Map<String, String>> history = []; // For API
  String? feedback;
  bool loading = false;
  bool feedbackLoading = false;
  bool started = false;
  String? scenario;

  void reset() {
    messages = [];
    history = [];
    feedback = null;
    loading = false;
    feedbackLoading = false;
    started = false;
    scenario = null;
  }
}

// ==================== MAIN WIDGET ====================
class RollenspielTrainer extends StatefulWidget {
  const RollenspielTrainer({super.key});

  @override
  State<RollenspielTrainer> createState() => _RollenspielTrainerState();
}

class _RollenspielTrainerState extends State<RollenspielTrainer> {
  final ConversationState _state = ConversationState();
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  
  static const String apiUrl = 'https://api.anthropic.com/v1/messages';
  static const String model = 'claude-sonnet-4-20250514';
  
  // ⚠️ In production: Use environment variables or secure storage!
  static const String apiKey = 'YOUR_ANTHROPIC_API_KEY';

  @override
  void dispose() {
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  String? _getScenarioHint(List<ChatMessage> messages) {
    final content = messages.where((m) => m.role == "assistant").map((m) => m.content).join(" ").toLowerCase();
    
    if (content.contains("nicht angekommen") || content.contains("erhalten")) 
      return "📦 Bestellung nicht angekommen";
    if (content.contains("falsch") || content.contains("falschen")) 
      return "🔄 Falscher Artikel";
    if (content.contains("defekt") || content.contains("funktioniert nicht")) 
      return "🔧 Defekter Artikel";
    if (content.contains("beschädigt") || content.contains("kaputt")) 
      return "💔 Beschädigter Artikel";
    if (content.contains("zahlung") || content.contains("bezahlen")) 
      return "💳 Zahlungsproblem";
    
    return "❓ Szenario läuft...";
  }

  Future<void> _callAnthropic({
    required String system,
    required List<Map<String, String>> messages,
    required Function(String) onSuccess,
    required Function(String) onError,
  }) async {
    try {
      final response = await http.post(
        Uri.parse(apiUrl),
        headers: {
          'Content-Type': 'application/json',
          'x-api-key': apiKey,
          'anthropic-version': '2023-06-01',
        },
        body: jsonEncode({
          'model': model,
          'max_tokens': 1000,
          'system': system,
          'messages': messages,
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final text = data['content']?[0]?['text'] ?? '...';
        onSuccess(text);
      } else {
        onError('⚠️ API Error: ${response.statusCode}');
      }
    } catch (e) {
      onError('⚠️ Connection error: $e');
    }
  }

  Future<void> _startCall() async {
    setState(() {
      _state.started = true;
      _state.loading = true;
    });

    const agentGreeting = "Guten Tag, mein Name ist Ramez von Concentrix. Wie kann ich Ihnen helfen?";
    
    setState(() {
      _state.messages.add(ChatMessage(
        role: "user",
        content: agentGreeting,
        isAgent: true,
      ));
      _state.history.add({"role": "user", "content": agentGreeting});
    });
    _scrollToBottom();

    await _callAnthropic(
      system: systemPrompt,
      messages: _state.history,
      onSuccess: (reply) {
        setState(() {
          _state.messages.add(ChatMessage(
            role: "assistant",
            content: reply,
            isAgent: false,
          ));
          _state.history.add({"role": "assistant", "content": reply});
          _state.scenario = _getScenarioHint(_state.messages);
        });
        _scrollToBottom();
      },
      onError: (error) {
        setState(() {
          _state.messages.add(ChatMessage(
            role: "assistant",
            content: error,
            isAgent: false,
          ));
        });
      },
    );

    setState(() => _state.loading = false);
  }

  Future<void> _sendMessage() async {
    final input = _inputController.text.trim();
    if (input.isEmpty || _state.loading) return;

    _inputController.clear();
    setState(() => _state.loading = true);

    // Add user message
    setState(() {
      _state.messages.add(ChatMessage(
        role: "user",
        content: input,
        isAgent: true,
      ));
      _state.history.add({"role": "user", "content": input});
    });
    _scrollToBottom();

    await _callAnthropic(
      system: systemPrompt,
      messages: _state.history,
      onSuccess: (reply) {
        setState(() {
          _state.messages.add(ChatMessage(
            role: "assistant",
            content: reply,
            isAgent: false,
          ));
          _state.history.add({"role": "assistant", "content": reply});
          _state.scenario = _getScenarioHint(_state.messages);
        });
        _scrollToBottom();

        // Auto-request feedback if conversation ended
        if (reply.contains("Wiederhören") || reply.contains("Auf Wiedersehen")) {
          Future.delayed(const Duration(milliseconds: 500), () => _getFeedback());
        }
      },
      onError: (error) {
        setState(() {
          _state.messages.add(ChatMessage(
            role: "assistant",
            content: error,
            isAgent: false,
          ));
        });
      },
    );

    setState(() => _state.loading = false);
  }

  Future<void> _getFeedback() async {
    setState(() => _state.feedbackLoading = true);

    final transcript = _state.history.asMap().entries.map((entry) {
      final i = entry.key;
      final m = entry.value;
      final role = m['role'] == 'user' ? '🎧 Agent' : '👤 Kunde';
      return '$role: ${m['content']}';
    }).join('\n\n');

    await _callAnthropic(
      system: '', // No system prompt for feedback
      messages: [
        {
          'role': 'user',
          'content': '$feedbackPrompt\n\n---\nالمحادثة:\n$transcript',
        }
      ],
      onSuccess: (reply) {
        setState(() => _state.feedback = reply);
        _scrollToBottom();
      },
      onError: (error) {
        setState(() => _state.feedback = '⚠️ خطأ في جلب التقييم.');
      },
    );

    setState(() => _state.feedbackLoading = false);
  }

  void _reset() {
    setState(() => _state.reset());
    _inputController.clear();
  }

  // ==================== UI BUILDERS ====================
  
  Widget _buildMessageBubble(ChatMessage msg) {
    final isAgent = msg.isAgent;
    return Align(
      alignment: isAgent ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
        padding: const EdgeInsets.all(12),
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
        decoration: BoxDecoration(
          color: isAgent ? const Color(0xFF2d1f5e) : const Color(0xFF1a1a2e),
          border: Border.all(
            color: isAgent ? const Color(0xFF5b3fa8) : const Color(0xFF2a2a4a),
          ),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isAgent ? 16 : 4),
            bottomRight: Radius.circular(isAgent ? 4 : 16),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isAgent ? '🎧 أنت (Agent)' : '👤 Kunde',
              style: TextStyle(
                fontSize: 11,
                color: Colors.white.withOpacity(0.6),
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              msg.content,
              style: const TextStyle(
                fontSize: 14,
                height: 1.6,
                color: Color(0xFFe8e8f0),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScenarioChip(String scenario) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFF1a1a2e),
        border: Border.all(color: const Color(0xFF2d2d50)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        'السيناريو: $scenario',
        style: const TextStyle(
          fontSize: 13,
          color: Color(0xFFc4b5fd),
        ),
      ),
    );
  }

  Widget _buildCallFlowCheatsheet() {
    final steps = [
      ['1', 'تحية', 'Guten Tag...'],
      ['2', 'استيعاب', 'اسمع + Name/Bestellnr'],
      ['3', 'Zusammenfassung', 'لخّص للتأكيد'],
      ['4', 'حل', 'فكّر مكان الكاستمر'],
      ['5', 'تأكيد', 'Bestätigung + E-Mail'],
    ];

    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF111118),
        border: Border.all(color: const Color(0xFF1e1e35)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'CALL FLOW',
            style: TextStyle(
              fontSize: 12,
              color: Color(0xFF4a4a7a),
              fontWeight: FontWeight.w600,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: steps.map((step) {
              return SizedBox(
                width: 120,
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1a1a2e),
                    border: Border.all(color: const Color(0xFF2a2a4a)),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      RichText(
                        text: TextSpan(
                          style: const TextStyle(fontSize: 12),
                          children: [
                            TextSpan(
                              text: '${step[0]}. ',
                              style: const TextStyle(
                                color: Color(0xFFa78bfa),
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            TextSpan(
                              text: step[1],
                              style: const TextStyle(color: Color(0xFFddd6fe)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        step[2],
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF4a4a7a),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0a0a0f),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              // ==================== HEADER ====================
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '🎧 Rollenspiel Trainer',
                        style: GoogleFonts.inter(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFFa78bfa),
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Concentrix B2 — Online Einkaufen',
                        style: TextStyle(
                          fontSize: 13,
                          color: const Color(0xFF6b6b8a),
                        ),
                      ),
                    ],
                  ),
                  if (_state.started)
                    TextButton.icon(
                      onPressed: _reset,
                      icon: const Icon(Icons.refresh, size: 16, color: Color(0xFFa78bfa)),
                      label: const Text(
                        'جلسة جديدة',
                        style: TextStyle(color: Color(0xFFa78bfa), fontSize: 13),
                      ),
                      style: TextButton.styleFrom(
                        side: const BorderSide(color: Color(0xFF3a3a5c)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                ],
              ),
              
              if (_state.scenario != null)
                _buildScenarioChip(_state.scenario!),

              const SizedBox(height: 16),

              // ==================== CHAT AREA ====================
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF111118),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFF1e1e35)),
                  ),
                  child: Column(
                    children: [
                      // Messages List
                      Expanded(
                        child: ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.all(16),
                          itemCount: _state.messages.length + 
                              (_state.loading ? 1 : 0) +
                              (!_state.started && _state.messages.isEmpty ? 1 : 0),
                          itemBuilder: (context, index) {
                            // Empty state
                            if (!_state.started && _state.messages.isEmpty) {
                              return Center(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Text('📞', style: TextStyle(fontSize: 40)),
                                    const SizedBox(height: 12),
                                    Text(
                                      'ابدأ المكالمة — هتسلّم إنت والـ AI هيلعب دور الكاستمر',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: const Color(0xFF4a4a7a),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }
                            
                            // Loading indicator
                            if (index == _state.messages.length && _state.loading) {
                              return Align(
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  margin: const EdgeInsets.symmetric(vertical: 4),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1a1a2e),
                                    border: Border.all(color: const Color(0xFF2a2a4a)),
                                    borderRadius: const BorderRadius.only(
                                      topLeft: Radius.circular(16),
                                      topRight: Radius.circular(16),
                                      bottomLeft: Radius.circular(16),
                                      bottomRight: Radius.circular(4),
                                    ),
                                  ),
                                  child: const Text(
                                    '✍️ يكتب...',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: Color(0xFF6b6b8a),
                                    ),
                                  ),
                                ),
                              );
                            }
                            
                            // Regular message
                            if (index < _state.messages.length) {
                              return _buildMessageBubble(_state.messages[index]);
                            }
                            
                            return const SizedBox.shrink();
                          },
                        ),
                      ),

                      // Input Area
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: const BoxDecoration(
                          border: Border(
                            top: BorderSide(color: Color(0xFF1e1e35)),
                          ),
                        ),
                        child: Row(
                          children: [
                            if (!_state.started)
                              Expanded(
                                child: ElevatedButton.icon(
                                  onPressed: _startCall,
                                  icon: const Icon(Icons.phone, size: 18),
                                  label: const Text(
                                    '📞 ابدأ المكالمة',
                                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF5b21b6),
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                ),
                              )
                            else ...[
                              Expanded(
                                child: TextField(
                                  controller: _inputController,
                                  enabled: !_state.loading && _state.feedback == null,
                                  onSubmitted: (_) => _sendMessage(),
                                  decoration: InputDecoration(
                                    hintText: 'اكتب ردك بالألماني...',
                                    hintStyle: TextStyle(
                                      color: Colors.white.withOpacity(0.5),
                                      fontSize: 14,
                                    ),
                                    filled: true,
                                    fillColor: const Color(0xFF1a1a2e),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: const BorderSide(color: Color(0xFF2a2a4a)),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: const BorderSide(color: Color(0xFF2a2a4a)),
                                    ),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                  ),
                                  style: const TextStyle(
                                    color: Color(0xFFe8e8f0),
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              IconButton(
                                onPressed: (_state.loading || 
                                    _inputController.text.trim().isEmpty || 
                                    _state.feedback != null) 
                                    ? null 
                                    : _sendMessage,
                                icon: const Icon(Icons.arrow_forward, size: 20),
                                style: IconButton.styleFrom(
                                  backgroundColor: (_state.loading || 
                                      _inputController.text.trim().isEmpty) 
                                      ? const Color(0xFF1e1e35) 
                                      : const Color(0xFF5b21b6),
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                              ),
                              if (_state.feedback == null && _state.messages.length > 3)
                                TextButton(
                                  onPressed: _state.feedbackLoading ? null : _getFeedback,
                                  style: TextButton.styleFrom(
                                    backgroundColor: const Color(0xFF1a2a1a),
                                    foregroundColor: const Color(0xFF86efac),
                                    side: const BorderSide(color: Color(0xFF2a5a2a)),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    padding: const EdgeInsets.symmetric(horizontal: 12),
                                  ),
                                  child: Text(
                                    _state.feedbackLoading ? '⏳' : '📊 تقييم',
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // ==================== FEEDBACK SECTION ====================
              if (_state.feedback != null || _state.feedbackLoading)
                Container(
                  margin: const EdgeInsets.only(top: 16),
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0f1f0f),
                    border: Border.all(color: const Color(0xFF1a4a1a)),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '📊 التقييم',
                        style: GoogleFonts.inter(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF86efac),
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (_state.feedbackLoading)
                        Text(
                          '⏳ بيحلل المحادثة...',
                          style: TextStyle(
                            fontSize: 14,
                            color: const Color(0xFF4a7a4a),
                          ),
                        )
                      else
                        Text(
                          _state.feedback ?? '',
                          style: const TextStyle(
                            fontSize: 14,
                            height: 1.8,
                            color: Color(0xFFc8e6c8),
                          ),
                          textAlign: TextAlign.right,
                          textDirection: TextDirection.rtl,
                        ),
                    ],
                  ),
                ),

              // ==================== CALL FLOW ====================
              _buildCallFlowCheatsheet(),
            ],
          ),
        ),
      ),
    );
  }
}