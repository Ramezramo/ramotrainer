import 'dart:async';
import 'package:flutter/material.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/conversation_screen.dart';
import 'package:ramotrainer/daily_lesson_screen.dart';
import 'package:ramotrainer/dictionary_service.dart';
import 'package:ramotrainer/main_file_api_service.dart';
// import 'package:ramotrainer/ai_service.dart';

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
        ? ['the man', 'a woman', 'to go', 'to speak', 'to eat', 'to drink', 'to learn', 'happy']
        : ['der Mann', 'die Frau', 'das Kind', 'gehen', 'sprechen', 'essen', 'trinken', 'lernen'])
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
        arabicHint:
            isArticle ? 'اختر الأرتيكيل الصح' : 'اختر الفعل المناسب في الفراغ',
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
        final wordList = widget.words.take(8).map((w) => w.german).toList();
        final levelHint = _levelEnum.promptHint;

      final isEnglish = AppConfig.learningLang == 'en';
final langLabel = isEnglish ? 'الإنجليزي' : 'الألماني';
final langCode  = isEnglish ? 'English' : 'Deutsch';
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

        if (questions.length >= _targetQuestionCount) {
          break;
        }

        if (_attemptCount < _maxRetries) {
          await Future.delayed(
              Duration(milliseconds: 600 * _attemptCount));
        }
      } catch (e) {
        if (_attemptCount >= _maxRetries) {
          questions = _generateFallbackQuestions(
              _targetQuestionCount,
              widget.words.take(8).map((w) => w.german).toList());
          break;
        }
        await Future.delayed(
            Duration(milliseconds: 800 * _attemptCount));
      }
    }

    if (questions.isEmpty) {
      questions = _generateFallbackQuestions(
          _targetQuestionCount,
          widget.words.take(8).map((w) => w.german).toList());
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

  // ✅ FIX: _showResults now uses Navigator.push (not pushReplacement)
  // so this screen stays alive in the stack. Both callbacks work on the
  // live state of THIS widget.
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
          // ✅ "Try Again" — pop result screen back to THIS quiz, then restart
          onRetry: () {
            Navigator.pop(context); // pop result screen
            setState(() {
              _currentIndex = 0;
              _selectedOption = null;
              _answered = false;
              _correctCount = 0;
              _mistakes.clear();
            });
            _generateQuestions();
          },
          // ✅ "5 More Questions" — pop result screen back to THIS quiz,
          // then load a fresh batch (keeps no score reset — intentional)
          onContinue: () {
            Navigator.pop(context); // pop result screen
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
      body: _loading
          ? _buildLoading()
          : _error != null
              ? _buildError()
              : _buildQuiz(),
    );
  }

  Widget _buildLoading() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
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
          Text('بيجهّز أسئلة على ${widget.grammarTopic}…',
              style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppTokens.textPrimary),
              textDirection: TextDirection.rtl,
              textAlign: TextAlign.center),
          const SizedBox(height: 8),
          if (_attemptCount > 0 && _attemptCount < _maxRetries)
            Text('Attempt $_attemptCount/$_maxRetries...',
                style:
                    const TextStyle(fontSize: 11, color: AppTokens.textMuted)),
          const Text('Generating 5 personalised questions',
              style: TextStyle(fontSize: 12, color: AppTokens.textMuted),
              textAlign: TextAlign.center),
        ]),
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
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
              style:
                  const TextStyle(color: AppTokens.textMuted, fontSize: 12),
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
        ]),
      ),
    );
  }

  Widget _buildQuiz() {
    if (_questions.isEmpty) {
      return _buildError();
    }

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
            padding: const EdgeInsets.all(16),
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
                      ]),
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
                            child: Text(
                              q.explanation,
                              style: const TextStyle(
                                  fontSize: 13,
                                  color: AppTokens.textPrimary,
                                  height: 1.6),
                              textDirection: TextDirection.rtl,
                            ),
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
    final emoji = pct >= 80 ? '🎉' : pct >= 50 ? '💪' : '📖';

    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgCard,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        // ✅ Back arrow pops result screen → returns to live quiz screen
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
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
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
                      fontSize: 13, color: AppTokens.textSecondary)),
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
                          const Divider(height: 1, color: AppTokens.border),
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
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
              ),
              child: const Column(children: [
                Icon(Icons.star_rounded, color: AppTokens.teal, size: 24),
                SizedBox(height: 6),
                Text('Perfect score! No mistakes.',
                    style: TextStyle(
                        color: AppTokens.teal,
                        fontWeight: FontWeight.w600)),
              ]),
            ),
            const SizedBox(height: 8),
          ],

          // ✅ "5 More Questions" button
          if (onContinue != null) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: onContinue,
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('5 More Questions',
                    style: TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w700)),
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

          // ✅ "Try Again" button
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
        ]),
      ),
    );
  }
}

// ── Small helpers ─────────────────────────────────────────────────────────────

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