import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Marking preference (global setting + per-session override)
// ─────────────────────────────────────────────────────────────────────────────

enum MarkingMode { local, ai }

class MarkingPreference {
  MarkingPreference._();
  static const _kKey = 'marking_mode';

  static Future<MarkingMode> load() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getString(_kKey) == 'ai') ? MarkingMode.ai : MarkingMode.local;
  }

  static Future<void> save(MarkingMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKey, mode == MarkingMode.ai ? 'ai' : 'local');
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Result model
// ─────────────────────────────────────────────────────────────────────────────

class MarkingResult {
  final bool correct;
  final int scorePercent; // 0–100
  final String feedback; // short English feedback line
  final String arabicExplanation; // why wrong, in Egyptian Arabic (empty if correct)
  final List<DiffWord> diff; // word-by-word comparison (empty for local)

  const MarkingResult({
    required this.correct,
    required this.scorePercent,
    required this.feedback,
    this.arabicExplanation = '',
    this.diff = const [],
  });
}

/// One word in the user's answer, annotated for display.
class DiffWord {
  final String word;
  final DiffStatus status;
  const DiffWord(this.word, this.status);
}

enum DiffStatus { correct, wrong, missing }

// ─────────────────────────────────────────────────────────────────────────────
// Marking Service
// ─────────────────────────────────────────────────────────────────────────────

class MarkingService {
  MarkingService._();

  static const _kModel = 'gemini-pro';

  // ── Local marker ──────────────────────────────────────────────────────────

  static MarkingResult markLocal({
    required String correctAnswer,
    required String userAnswer,
    required String exerciseType, // ExerciseType.name
  }) {
    final norm = _normalize;
    final expectedWords = norm(correctAnswer).split(' ').where((w) => w.isNotEmpty).toList();
    final userWords    = norm(userAnswer).split(' ').where((w) => w.isNotEmpty).toList();

    if (norm(userAnswer) == norm(correctAnswer)) {
      return const MarkingResult(correct: true, scorePercent: 100, feedback: 'Perfect!');
    }

    // Score = ratio of expected words found in user answer (order-insensitive for fill-blank)
    final matched = expectedWords.where((w) => userWords.contains(w)).length;
    final score   = expectedWords.isEmpty ? 0 : (matched / expectedWords.length * 100).round();
    final correct = score >= 80;

    // Build simple diff for word-type exercises
    final diff = _buildDiff(correctAnswer, userAnswer);

    return MarkingResult(
      correct: correct,
      scorePercent: score,
      feedback: correct ? 'Good enough! ($score%)' : 'Not quite. ($score% match)',
      diff: diff,
    );
  }

  // ── AI marker ─────────────────────────────────────────────────────────────

  static Future<MarkingResult> markWithAi({
    required String correctAnswer,
    required String userAnswer,
    required String exerciseType,
    required String sentenceContext,
  }) async {
    final prompt = '''
أنت مدرس لغات بتصحح إجابة طالب في تمرين "$exerciseType".

الإجابة الصح: "$correctAnswer"
إجابة الطالب: "$userAnswer"
سياق الجملة: "$sentenceContext"

رد بـ JSON بالشكل ده بالظبط، من غير أي كلام تاني أو backticks:
{
  "correct": true أو false,
  "score": رقم من 0 لـ 100,
  "feedback": "جملة قصيرة بالإنجليزي بتوضح الأداء",
  "arabic_explanation": "لو الإجابة غلط: اشرح الغلط بالعامية المصرية في جملة واحدة أو اتنين، زي ما بتكلم صاحبك. لو صح: اكتب string فاضي.",
  "wrong_words": ["الكلمات", "الغلطانة", "في إجابة الطالب"]
}
''';

    try {
      final url  = Uri.parse('${AppConfig.baseUrl}/v1beta/models/$_kModel:generateContent');
      final body = jsonEncode({
        'contents': [{'role': 'user', 'parts': [{'text': prompt}]}],
      });
      final res = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: body,
      ).timeout(const Duration(seconds: 25));

      if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final raw  = _extractText(data);
      if (raw.isEmpty) throw Exception('empty response');

      final json = jsonDecode(raw.trim()) as Map<String, dynamic>;

      final wrongWords = (json['wrong_words'] as List? ?? []).map((e) => e.toString().toLowerCase()).toList();
      final diff = _buildDiffWithWrongWords(userAnswer, wrongWords);

      return MarkingResult(
        correct:           json['correct'] as bool? ?? false,
        scorePercent:      (json['score'] as num?)?.toInt() ?? 0,
        feedback:          json['feedback'] as String? ?? '',
        arabicExplanation: json['arabic_explanation'] as String? ?? '',
        diff:              diff,
      );
    } catch (_) {
      // Fall back to local
      return markLocal(
        correctAnswer: correctAnswer,
        userAnswer:    userAnswer,
        exerciseType:  exerciseType,
      );
    }
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  static String _normalize(String s) =>
      s.toLowerCase().trim().replaceAll(RegExp(r'[.,!?;:]'), '').replaceAll(RegExp(r' +'), ' ');

  static String _extractText(Map<String, dynamic> data) {
    try {
      final c = data['candidates'] as List?;
      if (c != null && c.isNotEmpty) {
        final p = c[0]['content']['parts'] as List?;
        if (p != null) {
          return p.whereType<Map>().map((x) => x['text']?.toString() ?? '').join().trim();
        }
      }
    } catch (_) {}
    return '';
  }

  static List<DiffWord> _buildDiff(String correct, String user) {
    final cWords = correct.split(' ').where((w) => w.isNotEmpty).toList();
    final uWords = user.split(' ').where((w) => w.isNotEmpty).toList();
    final norm   = _normalize;

    final result = <DiffWord>[];
    for (int i = 0; i < uWords.length; i++) {
      final uw = uWords[i];
      final expected = i < cWords.length ? norm(cWords[i]) : '';
      if (norm(uw) == expected) {
        result.add(DiffWord(uw, DiffStatus.correct));
      } else {
        result.add(DiffWord(uw, DiffStatus.wrong));
      }
    }
    // Missing trailing words
    if (uWords.length < cWords.length) {
      for (int i = uWords.length; i < cWords.length; i++) {
        result.add(DiffWord(cWords[i], DiffStatus.missing));
      }
    }
    return result;
  }

  static List<DiffWord> _buildDiffWithWrongWords(String user, List<String> wrongWords) {
    return user.split(' ').where((w) => w.isNotEmpty).map((w) {
      final clean = _normalize(w);
      return DiffWord(w, wrongWords.contains(clean) ? DiffStatus.wrong : DiffStatus.correct);
    }).toList();
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// UI: Marking Mode Toggle (used in TrainingScreen header)
// ─────────────────────────────────────────────────────────────────────────────

class MarkingModeToggle extends StatelessWidget {
  const MarkingModeToggle({
    super.key,
    required this.mode,
    required this.onChanged,
  });

  final MarkingMode mode;
  final ValueChanged<MarkingMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final isAi = mode == MarkingMode.ai;
    return GestureDetector(
      onTap: () => onChanged(isAi ? MarkingMode.local : MarkingMode.ai),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: isAi
              ? AppTokens.teal.withOpacity(0.15)
              : AppTokens.bgElevated,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isAi ? AppTokens.teal.withOpacity(0.5) : AppTokens.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isAi ? Icons.auto_awesome_rounded : Icons.rule_rounded,
              size: 13,
              color: isAi ? AppTokens.teal : AppTokens.textSecondary,
            ),
            const SizedBox(width: 5),
            Text(
              isAi ? 'AI Marking' : 'Local',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: isAi ? AppTokens.teal : AppTokens.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// UI: Rich result banner (replaces the old _buildResultBanner)
// ─────────────────────────────────────────────────────────────────────────────

class RichResultBanner extends StatelessWidget {
  const RichResultBanner({
    super.key,
    required this.result,
    required this.submittedAnswer,
    required this.correctAnswer,
    required this.markingMode,
  });

  final MarkingResult result;
  final String submittedAnswer;
  final String correctAnswer;
  final MarkingMode markingMode;

  @override
  Widget build(BuildContext context) {
    final isCorrect = result.correct;
    final color     = isCorrect ? AppTokens.teal : AppTokens.danger;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      decoration: BoxDecoration(
        color:        color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border:       Border.all(color: color.withOpacity(0.4), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Status row ────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            child: Row(
              children: [
                Icon(
                  isCorrect ? Icons.check_circle_rounded : Icons.cancel_rounded,
                  color: color,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    result.feedback,
                    style: TextStyle(
                      color:      color,
                      fontSize:   14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                // Score pill
                _ScorePill(score: result.scorePercent, color: color),
                if (markingMode == MarkingMode.ai) ...[
                  const SizedBox(width: 6),
                  const _AiBadge(),
                ],
              ],
            ),
          ),

          const Divider(height: 1, color: AppTokens.border),

          // ── Your answer with diff highlighting ────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
            child: Text(
              'Your answer:',
              style: const TextStyle(fontSize: 11, color: AppTokens.textMuted),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
            child: result.diff.isNotEmpty
                ? _DiffDisplay(diff: result.diff)
                : Text(
                    submittedAnswer,
                    style: const TextStyle(
                      color: AppTokens.textSecondary,
                      fontSize: 14,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
          ),

          // ── Correct answer (if wrong) ─────────────────────────────────
          if (!isCorrect) ...[
            const Divider(height: 1, color: AppTokens.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: Text(
                'Correct answer:',
                style: const TextStyle(fontSize: 11, color: AppTokens.textMuted),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
              child: Text(
                correctAnswer,
                style: const TextStyle(
                  color:      AppTokens.textPrimary,
                  fontSize:   14,
                  fontWeight: FontWeight.w600,
                  height:     1.5,
                ),
              ),
            ),
          ],

          // ── Arabic explanation (AI only, wrong answers) ───────────────
          if (!isCorrect && result.arabicExplanation.isNotEmpty) ...[
            const Divider(height: 1, color: AppTokens.border),
            _ArabicExplanationSection(text: result.arabicExplanation),
          ],
        ],
      ),
    );
  }
}

// ── Score pill ────────────────────────────────────────────────────────────────

class _ScorePill extends StatelessWidget {
  const _ScorePill({required this.score, required this.color});
  final int score;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color:        color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(20),
        border:       Border.all(color: color.withOpacity(0.4)),
      ),
      child: Text(
        '$score%',
        style: TextStyle(
          fontSize:   12,
          fontWeight: FontWeight.w700,
          color:      color,
        ),
      ),
    );
  }
}

// ── AI badge ──────────────────────────────────────────────────────────────────

class _AiBadge extends StatelessWidget {
  const _AiBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color:        AppTokens.teal.withOpacity(0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.auto_awesome_rounded, size: 10, color: AppTokens.teal),
          SizedBox(width: 3),
          Text(
            'AI',
            style: TextStyle(
              fontSize: 9, fontWeight: FontWeight.w700, color: AppTokens.teal,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Diff display ──────────────────────────────────────────────────────────────

class _DiffDisplay extends StatelessWidget {
  const _DiffDisplay({required this.diff});
  final List<DiffWord> diff;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: diff.map((dw) {
        Color bg;
        Color fg;
        bool strikethrough = false;

        switch (dw.status) {
          case DiffStatus.correct:
            bg = AppTokens.teal.withOpacity(0.12);
            fg = AppTokens.teal;
          case DiffStatus.wrong:
            bg = AppTokens.danger.withOpacity(0.15);
            fg = AppTokens.danger;
            strikethrough = true;
          case DiffStatus.missing:
            bg = AppTokens.orange.withOpacity(0.15);
            fg = AppTokens.orange;
        }

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color:        bg,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            dw.word,
            style: TextStyle(
              color:     fg,
              fontSize:  13,
              fontWeight: FontWeight.w500,
              decoration: strikethrough ? TextDecoration.lineThrough : null,
              decorationColor: fg,
            ),
          ),
        );
      }).toList(),
    );
  }
}

// ── Arabic explanation section ────────────────────────────────────────────────

class _ArabicExplanationSection extends StatelessWidget {
  const _ArabicExplanationSection({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              const Text(
                'ليه غلط؟',
                style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w700, color: AppTokens.gold,
                ),
              ),
              const SizedBox(width: 6),
              const Icon(Icons.lightbulb_rounded, size: 13, color: AppTokens.gold),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color:        AppTokens.gold.withOpacity(0.07),
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
              border:       Border.all(color: AppTokens.gold.withOpacity(0.25)),
            ),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Text(
                text,
                style: const TextStyle(
                  color:  AppTokens.textPrimary,
                  fontSize: 14,
                  height: 1.6,
                ),
                textAlign: TextAlign.right,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
