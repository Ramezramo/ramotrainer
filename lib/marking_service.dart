import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main.dart';
import 'package:ramotrainer/main_file_api_service.dart';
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
    return (prefs.getString(_kKey) == 'ai')
        ? MarkingMode.ai
        : MarkingMode.local;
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
  final String
  arabicExplanation; // why wrong, in Egyptian Arabic (empty if correct)
  final List<DiffWord> diff; // word-by-word comparison (empty for local)
  final String correctedSentence;
  const MarkingResult({
    required this.correct,
    required this.scorePercent,
    required this.feedback,
    this.arabicExplanation = '',
    this.diff = const [],
    this.correctedSentence = '',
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
    final nExpected = _normalize(correctAnswer);
    final nUser = _normalize(userAnswer);

    if (nExpected == nUser) {
      return const MarkingResult(
        correct: true,
        scorePercent: 100,
        feedback: 'Perfect!',
      );
    }

    final eWords = nExpected.split(' ').where((w) => w.isNotEmpty).toList();
    final uWords = nUser.split(' ').where((w) => w.isNotEmpty).toList();

    final isFillBlank = exerciseType.toLowerCase().contains('fill');

    int score;
    List<DiffWord> diff;

    if (isFillBlank) {
      // Order-insensitive: check which expected words are present,
      // and penalise extra words the user typed.
      final matched = eWords.where((w) => uWords.contains(w)).length;
      final total = max(eWords.length, uWords.length);
      score = total == 0 ? 0 : (matched / total * 100).round();
      diff = _buildDiffUnordered(correctAnswer, userAnswer);
    } else {
      // Order-sensitive: LCS-based (Scramble, Recall, Read, etc.)
      final lcsLen = _lcs(eWords, uWords);
      final total = eWords.length + uWords.length;
      score = total == 0 ? 0 : ((2 * lcsLen) / total * 100).round();
      diff = _buildDiff(correctAnswer, userAnswer);
    }

    final correct = score >= 80;

    return MarkingResult(
      correct: correct,
      scorePercent: score,
      feedback: correct
          ? 'Good enough! ($score%)'
          : 'Not quite. ($score% match)',
      diff: diff,
    );
  }

  // ── AI marker ─────────────────────────────────────────────────────────────
static int _parseScore(dynamic raw) {
  if (raw is num) return raw.toInt().clamp(0, 100);
  if (raw is String) {
    final n = int.tryParse(raw.trim());
    if (n != null) return n.clamp(0, 100);
    const words = {
      'zero': 0, 'ten': 10, 'twenty': 20, 'thirty': 30,
      'forty': 40, 'fifty': 50, 'sixty': 60, 'seventy': 70,
      'eighty': 80, 'ninety': 90, 'hundred': 100,
    };
    return words[raw.trim().toLowerCase()] ?? 0;
  }
  return 0;
}
static Future<MarkingResult> markWithAi({
  required String correctAnswer,
  required String userAnswer,
  required String exerciseType,
  required String sentenceContext,
}) async {
  final langName = AppConfig.learningLang == 'de' ? 'ألماني' : 'إنجليزي';
  final isGrammarOnly = sentenceContext == 'grammar_only';

  final prompt = isGrammarOnly
      ? '''
أنت مدرس $langName بتصحح النحو بس — مش بتحكم على المعنى أو المحتوى.

الجملة: "$userAnswer"

افحص النحو فقط (Grammatik): ترتيب الكلام، تصريف الأفعال، حالات الإعراب، المطابقة.
تجاهل تماماً أي غلط في الحروف الكبيرة والصغيرة (capitalization) — مش مهم خالص.
لو الجملة صح نحوياً، اعتبرها correct حتى لو المعنى مختلف.

رد بـ JSON بالشكل ده بالظبط، من غير أي كلام تاني أو backticks:
{
  "correct": true أو false,
  "score": عدد صحيح من 0 لـ 100 (أرقام فقط مش كلام),
  "feedback": "جملة قصيرة بالإنجليزي بتوضح الأداء",
  "arabic_explanation": "لو في غلط نحوي: اشرح الغلط بالعامية المصرية في جملة أو اتنين. لو صح: اكتب string فاضي.",
  "corrected_sentence": "الجملة بعد تصحيح النحو — لو صح نحوياً اكتب نفس جملة الطالب",
  "wrong_words": ["الكلمات الغلطانة نحوياً في جملة الطالب — اكتبهم بحروف صغيرة lowercase دايماً"]
}
'''
      : '''
أنت مدرس $langName بتصحح إجابة طالب في تمرين "$exerciseType".
تجاهل تماماً أي غلط في الحروف الكبيرة والصغيرة (capitalization) — مش مهم خالص.

الإجابة الصح: "$correctAnswer"
إجابة الطالب: "$userAnswer"
سياق الجملة: "$sentenceContext"

رد بـ JSON بالشكل ده بالظبط، من غير أي كلام تاني أو backticks:
{
  "correct": true أو false,
  "score": عدد صحيح من 0 لـ 100 (أرقام فقط مش كلام),
  "feedback": "جملة قصيرة بالإنجليزي بتوضح الأداء",
  "arabic_explanation": "لو في غلط نحوي: اشرح الغلط بالعامية المصرية في جملة أو اتنين. لو صح: اكتب string فاضي.",
  "corrected_sentence": "الجملة بعد تصحيح النحو — لو صح اكتب نفس الجملة",
  "wrong_words": ["الكلمات الغلطانة نحوياً في جملة الطالب — اكتبهم بحروف صغيرة lowercase دايماً"]
}
''';

  try {
    final raw = await AiService.ask(prompt);
    if (raw.isEmpty) throw Exception('empty response');

    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'^```json\s*', multiLine: true), '')
        .replaceAll(RegExp(r'^```\s*', multiLine: true), '')
        .trim();

    final json = jsonDecode(cleaned) as Map<String, dynamic>;

    final wrongWords = (json['wrong_words'] as List? ?? [])
        .map((e) => e.toString().toLowerCase().replaceAll(RegExp(r'[.,!?;:]'), ''))
        .toList();

    final diff = _buildDiffWithWrongWords(userAnswer, wrongWords);

    return MarkingResult(
      correct: json['correct'] as bool? ?? false,
      scorePercent: _parseScore(json['score']),
      feedback: json['feedback'] as String? ?? '',
      arabicExplanation: json['arabic_explanation'] as String? ?? '',
      correctedSentence: json['corrected_sentence'] as String? ?? '',
      diff: diff,
    );
  } catch (e) {
    return MarkingResult(
      correct: false,
      scorePercent: 0,
      feedback: 'AI check failed, try again.',
      arabicExplanation: 'مش قدرت أتحقق من الإجابة دلوقتي، حاول تاني.',
      diff: _buildDiffWithWrongWords(userAnswer, []),
    );
  }
}
  // ── Helpers ───────────────────────────────────────────────────────────────

  static String _normalize(String s) => s
      .toLowerCase()
      .trim()
      .replaceAll(RegExp(r'[.,!?;:]'), '')
      .replaceAll(RegExp(r' +'), ' ');

  /// LCS length (word-level), for ordered scoring.
  static int _lcs(List<String> a, List<String> b) {
    final m = a.length, n = b.length;
    var prev = List<int>.filled(n + 1, 0);
    var curr = List<int>.filled(n + 1, 0);
    for (int i = 1; i <= m; i++) {
      for (int j = 1; j <= n; j++) {
        curr[j] = a[i - 1] == b[j - 1]
            ? prev[j - 1] + 1
            : (prev[j] > curr[j - 1] ? prev[j] : curr[j - 1]);
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[n];
  }

  /// Ordered diff via LCS backtrack (Scramble, Recall, Read, etc.)
  static List<DiffWord> _buildDiff(String correct, String user) {
    final eWords = correct.split(' ').where((w) => w.isNotEmpty).toList();
    final uWords = user.split(' ').where((w) => w.isNotEmpty).toList();
    final eNorm = eWords.map(_normalize).toList();
    final uNorm = uWords.map(_normalize).toList();

    final m = eNorm.length, n = uNorm.length;
    final dp = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));
    for (int i = 1; i <= m; i++) {
      for (int j = 1; j <= n; j++) {
        dp[i][j] = eNorm[i - 1] == uNorm[j - 1]
            ? dp[i - 1][j - 1] + 1
            : (dp[i - 1][j] > dp[i][j - 1] ? dp[i - 1][j] : dp[i][j - 1]);
      }
    }

    final result = <DiffWord>[];
    int i = m, j = n;
    while (i > 0 || j > 0) {
      if (i > 0 && j > 0 && eNorm[i - 1] == uNorm[j - 1]) {
        result.add(DiffWord(uWords[j - 1], DiffStatus.correct));
        i--;
        j--;
      } else if (j > 0 && (i == 0 || dp[i][j - 1] >= dp[i - 1][j])) {
        result.add(DiffWord(uWords[j - 1], DiffStatus.wrong)); // extra word
        j--;
      } else {
        result.add(DiffWord(eWords[i - 1], DiffStatus.missing)); // missing word
        i--;
      }
    }
    return result.reversed.toList();
  }

  /// Unordered diff (Fill-the-Blank): green if present in expected, red if extra, orange if missing.
  static List<DiffWord> _buildDiffUnordered(String correct, String user) {
    final eNorms = correct
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map(_normalize)
        .toSet();
    final uWords = user.split(' ').where((w) => w.isNotEmpty).toList();

    // User words: green if found in expected set, red if extra
    final result = uWords
        .map(
          (w) => DiffWord(
            w,
            eNorms.contains(_normalize(w))
                ? DiffStatus.correct
                : DiffStatus.wrong,
          ),
        )
        .toList();

    // Append missing expected words in orange
    final uNorms = uWords.map(_normalize).toSet();
    for (final ew in correct.split(' ').where((w) => w.isNotEmpty)) {
      if (!uNorms.contains(_normalize(ew))) {
        result.add(DiffWord(ew, DiffStatus.missing));
      }
    }

    return result;
  }

static List<DiffWord> _buildDiffWithWrongWords(
  String user,
  List<String> wrongWords,
) {
  return user.split(' ').where((w) => w.isNotEmpty).map((w) {
    final clean = w.toLowerCase().replaceAll(RegExp(r'[.,!?;:]'), '');
    return DiffWord(
      w,
      wrongWords.contains(clean) ? DiffStatus.wrong : DiffStatus.correct,
    );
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
          color: isAi ? AppTokens.teal.withOpacity(0.15) : AppTokens.bgElevated,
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
    final color = isCorrect ? AppTokens.teal : AppTokens.danger;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: color.withOpacity(0.4), width: 1.5),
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
                      color: color,
                      fontSize: 14,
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
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTokens.textMuted,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
              child: Text(
                correctAnswer,
                style: const TextStyle(
                  color: AppTokens.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  height: 1.5,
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
        color: color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.4)),
      ),
      child: Text(
        '$score%',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: color,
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
        color: AppTokens.teal.withOpacity(0.12),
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
              fontSize: 9,
              fontWeight: FontWeight.w700,
              color: AppTokens.teal,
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
            color: bg,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            dw.word,
            style: TextStyle(
              color: fg,
              fontSize: 13,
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
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppTokens.gold,
                ),
              ),
              const SizedBox(width: 6),
              const Icon(
                Icons.lightbulb_rounded,
                size: 13,
                color: AppTokens.gold,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTokens.gold.withOpacity(0.07),
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
              border: Border.all(color: AppTokens.gold.withOpacity(0.25)),
            ),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Text(
                text,
                style: const TextStyle(
                  color: AppTokens.textPrimary,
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
