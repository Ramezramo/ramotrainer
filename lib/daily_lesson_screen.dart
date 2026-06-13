import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:ramotrainer/daily_grammer_questions.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'consts.dart';
import 'dictionary_service.dart';
import 'main_file_api_service.dart';
import 'mainpagewidgetssection2.dart';
import 'dart:async' show unawaited;
import 'package:ramotrainer/study_tracker_screen.dart';
// import 'app_config.dart'; // ← import your AppConfig

// ─────────────────────────────────────────────────────────────────────────────
// Helpers
// ─────────────────────────────────────────────────────────────────────────────

bool get _isGerman => AppConfig.learningLang == 'de';
bool get _isEnglish => AppConfig.learningLang == 'en';

String get _langName => _isGerman ? 'German' : 'English';
String get _langCode => AppConfig.learningLang;

// ─────────────────────────────────────────────────────────────────────────────
// User level
// ─────────────────────────────────────────────────────────────────────────────

enum GermanLevel { a1, a2, b1, b2 }

extension GermanLevelX on GermanLevel {
  String get label {
    switch (this) {
      case GermanLevel.a1:
        return 'A1';
      case GermanLevel.a2:
        return 'A2';
      case GermanLevel.b1:
        return 'B1';
      case GermanLevel.b2:
        return 'B2';
    }
  }

  String get description {
    switch (this) {
      case GermanLevel.a1:
        return 'Complete beginner';
      case GermanLevel.a2:
        return 'Basic knowledge';
      case GermanLevel.b1:
        return 'Intermediate';
      case GermanLevel.b2:
        return 'Upper intermediate';
    }
  }

  Color get color {
    switch (this) {
      case GermanLevel.a1:
        return const Color(0xFF4CAF50);
      case GermanLevel.a2:
        return const Color(0xFF2196F3);
      case GermanLevel.b1:
        return AppTokens.gold;
      case GermanLevel.b2:
        return AppTokens.accent;
    }
  }

  String get promptHint {
    if (_isGerman) {
      switch (this) {
        case GermanLevel.a1:
          return 'A1 (complete beginner — very simple vocabulary, present tense only, short sentences)';
        case GermanLevel.a2:
          return 'A2 (basic — simple past, common everyday vocabulary, short sentences)';
        case GermanLevel.b1:
          return 'B1 (intermediate — varied tenses, richer vocabulary, natural sentence length)';
        case GermanLevel.b2:
          return 'B2 (upper intermediate — complex grammar, nuanced vocabulary, longer sentences)';
      }
    } else {
      // English
      switch (this) {
        case GermanLevel.a1:
          return 'A1 (complete beginner — basic verbs to be/have, simple present, very short sentences)';
        case GermanLevel.a2:
          return 'A2 (basic — simple past, common everyday vocabulary, short sentences)';
        case GermanLevel.b1:
          return 'B1 (intermediate — varied tenses, conditionals, richer vocabulary, natural sentence length)';
        case GermanLevel.b2:
          return 'B2 (upper intermediate — complex grammar, nuanced vocabulary, longer sentences)';
      }
    }
  }

  String get exampleTopics {
    if (_isGerman) {
      switch (this) {
        case GermanLevel.a1:
          return 'e.g. Artikel, sein/haben, basic sentences';
        case GermanLevel.a2:
          return 'e.g. Perfekt, Possessivpronomen, simple past';
        case GermanLevel.b1:
          return 'e.g. Konjunktiv II, Relativsätze, Passiv';
        case GermanLevel.b2:
          return 'e.g. Konjunktiv I, advanced Passiv, Partizipialkonstruktionen';
      }
    } else {
      // English
      switch (this) {
        case GermanLevel.a1:
          return 'e.g. to be/have, simple present, articles';
        case GermanLevel.a2:
          return 'e.g. simple past, possessives, common tenses';
        case GermanLevel.b1:
          return 'e.g. conditionals, relative clauses, passive voice';
        case GermanLevel.b2:
          return 'e.g. subjunctive, advanced passive, participle clauses';
      }
    }
  }
}

class UserLevelService {
  UserLevelService._();
  static const _kKey = 'user_german_level';
  static const _kSetKey = 'user_level_set';

  static Future<bool> isLevelSet() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kSetKey) ?? false;
  }

  static Future<GermanLevel> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kKey);
    switch (raw) {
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

  static Future<void> save(GermanLevel level) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKey, level.name);
    await prefs.setBool(_kSetKey, true);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Data models
// ─────────────────────────────────────────────────────────────────────────────

class DailyWord {
  final String german;
  final String arabic;
  final String example;

  const DailyWord({
    required this.german,
    required this.arabic,
    required this.example,
  });

  factory DailyWord.fromJson(Map<String, dynamic> j) {
    final article = j['article'] as String?;
    final german = j['german'] as String? ?? '';
    return DailyWord(
      german: (article != null && article != 'null')
          ? '$article $german'
          : german,
      arabic: j['arabic'] as String? ?? '',
      example: j['example'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'german': german,
    'arabic': arabic,
    'example': example,
  };
}

class DailyLesson {
  final String grammarTopic;
  final String grammarExplanation;
  final String phrase;
  final String phraseTranslation;
  final List<DailyWord> words;
  final String date;
  final String level;

  const DailyLesson({
    required this.grammarTopic,
    required this.grammarExplanation,
    required this.phrase,
    required this.phraseTranslation,
    required this.words,
    required this.date,
    required this.level,
  });

  factory DailyLesson.fromJson(Map<String, dynamic> j) => DailyLesson(
    grammarTopic: j['grammarTopic'] as String? ?? '',
    grammarExplanation: j['grammarExplanation'] as String? ?? '',
    phrase: j['phrase'] as String? ?? '',
    phraseTranslation: j['phraseTranslation'] as String? ?? '',
    words: (j['words'] as List<dynamic>? ?? [])
        .map((e) => DailyWord.fromJson(e as Map<String, dynamic>))
        .toList(),
    date: j['date'] as String? ?? '',
    level: j['level'] as String? ?? 'a1',
  );

  Map<String, dynamic> toJson() => {
    'grammarTopic': grammarTopic,
    'grammarExplanation': grammarExplanation,
    'phrase': phrase,
    'phraseTranslation': phraseTranslation,
    'words': words.map((w) => w.toJson()).toList(),
    'date': date,
    'level': level,
  };
}

// ─────────────────────────────────────────────────────────────────────────────
// Grammar history
// ─────────────────────────────────────────────────────────────────────────────

class GrammarHistoryEntry {
  final String topic;
  final String explanation;
  final List<DailyWord> words;
  final String date;
  final String level;

  const GrammarHistoryEntry({
    required this.topic,
    required this.explanation,
    required this.words,
    required this.date,
    required this.level,
  });

  factory GrammarHistoryEntry.fromJson(Map<String, dynamic> j) =>
      GrammarHistoryEntry(
        topic: j['topic'] as String? ?? '',
        explanation: j['explanation'] as String? ?? '',
        words: (j['words'] as List<dynamic>? ?? [])
            .map((e) => DailyWord.fromJson(e as Map<String, dynamic>))
            .toList(),
        date: j['date'] as String? ?? '',
        level: j['level'] as String? ?? 'a1',
      );

  Map<String, dynamic> toJson() => {
    'topic': topic,
    'explanation': explanation,
    'words': words.map((w) => w.toJson()).toList(),
    'date': date,
    'level': level,
  };
}

class GrammarHistoryService {
  GrammarHistoryService._();
  static const _kKey = 'grammar_history_v2';

  static Future<List<GrammarHistoryEntry>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kKey);
    if (raw == null) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => GrammarHistoryEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> add(DailyLesson lesson) async {
    if (lesson.grammarTopic.trim().isEmpty) return;
    final history = await load();
    if (history.any(
      (e) => e.topic.toLowerCase() == lesson.grammarTopic.toLowerCase(),
    ))
      return;
    history.add(
      GrammarHistoryEntry(
        topic: lesson.grammarTopic,
        explanation: lesson.grammarExplanation,
        words: lesson.words,
        date: lesson.date,
        level: lesson.level,
      ),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kKey,
      jsonEncode(history.map((e) => e.toJson()).toList()),
    );
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kKey);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Cache
// ─────────────────────────────────────────────────────────────────────────────

class DailyLessonCache {
  DailyLessonCache._();
  static const _kKey = 'daily_lesson_cache';

  static String _todayStr() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  static Future<DailyLesson?> load(GermanLevel level) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kKey);
    if (raw == null) return null;
    try {
      final lesson = DailyLesson.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      if (lesson.date == _todayStr() && lesson.level == level.name)
        return lesson;
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(DailyLesson lesson) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKey, jsonEncode(lesson.toJson()));
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kKey);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// AI fetch helper
// ─────────────────────────────────────────────────────────────────────────────

Map<String, dynamic> parseJson(String raw) {
  final cleaned = raw
      .replaceAll(RegExp(r'```json\s*'), '')
      .replaceAll(RegExp(r'```\s*'), '')
      .trim();
  return jsonDecode(cleaned) as Map<String, dynamic>;
}

// ─────────────────────────────────────────────────────────────────────────────
// Prompt builders — centralised so every AI call respects learningLang
// ─────────────────────────────────────────────────────────────────────────────

String _explainSystemPrompt(String levelHint, String topic) {
  if (_isGerman) {
    return '''
أنت مدرس ألماني بتشرح قواعد اللغة الألمانية لطالب مصري بيتعلم.

أسلوبك في الشرح:
- بتكلم بالعامية المصرية الكاملة، زي ما بتكلم صاحبك في الكافيه
- استخدم تشبيهات من الحياة المصرية اليومية (فلوس، مواصلات، شغل، إلخ)
- حط دايماً الجملة الألمانية جنب ترجمتها العامية المصرية
- المستوى: $levelHint

القاعدة اللي هتشرحها: "$topic"

ارجع JSON فقط، من غير markdown أو نص زيادة:
{
  "topic": "اسم القاعدة",
  "opening": "جملة افتتاحية عامية مصرية ممتعة تشرح فكرة القاعدة بتشبيه بسيط",
  "sections": [
    {
      "title": "١. إيه ده؟",
      "content": "شرح الفكرة الأساسية بالعامية المصرية مع تشبيه من الحياة اليومية"
    },
    {
      "title": "٢. بنستخدمه إمتى؟",
      "content": "اشرح المواقف اللي بنستخدم فيها القاعدة دي، مع أمثلة ألمانية وترجمتها العامية"
    },
    {
      "title": "٣. إزاي بنكونه؟",
      "content": "اشرح طريقة تكوين الجملة بالقاعدة دي، مع جدول تصريف لو لازم (استخدم | للفصل بين الخانات)، ومثال واضح"
    },
    {
      "title": "٤. أمثلة جنب بعض",
      "content": "اعمل مقارنة بين الجملة العادية والجملة بالقاعدة دي، صف زي جدول باستخدام | للفصل"
    },
    {
      "title": "٥. أخطاء شائعة",
      "content": "اذكر 2-3 أخطاء شائعة بيعملها المتعلمين مع الشرح العامي"
    }
  ],
  "quickRecap": "ملخص سريع: 4-5 نقط قصيرة بالعامية المصرية تلخص كل حاجة، كل نقطة في سطر واحد مبدوءة بـ •"
}
''';
  } else {
    // English
    return '''
أنت مدرس إنجليزي بتشرح قواعد اللغة الإنجليزية لطالب مصري بيتعلم.

أسلوبك في الشرح:
- بتكلم بالعامية المصرية الكاملة، زي ما بتكلم صاحبك في الكافيه
- استخدم تشبيهات من الحياة المصرية اليومية (فلوس، مواصلات، شغل، إلخ)
- حط دايماً الجملة الإنجليزية جنب ترجمتها العامية المصرية
- المستوى: $levelHint

القاعدة اللي هتشرحها: "$topic"

ارجع JSON فقط، من غير markdown أو نص زيادة:
{
  "topic": "اسم القاعدة",
  "opening": "جملة افتتاحية عامية مصرية ممتعة تشرح فكرة القاعدة بتشبيه بسيط",
  "sections": [
    {
      "title": "١. إيه ده؟",
      "content": "شرح الفكرة الأساسية بالعامية المصرية مع تشبيه من الحياة اليومية"
    },
    {
      "title": "٢. بنستخدمه إمتى؟",
      "content": "اشرح المواقف اللي بنستخدم فيها القاعدة دي، مع أمثلة إنجليزية وترجمتها العامية"
    },
    {
      "title": "٣. إزاي بنكونه؟",
      "content": "اشرح طريقة تكوين الجملة بالقاعدة دي، مع جدول تصريف لو لازم (استخدم | للفصل بين الخانات)، ومثال واضح"
    },
    {
      "title": "٤. أمثلة جنب بعض",
      "content": "اعمل مقارنة بين الجملة العادية والجملة بالقاعدة دي، صف زي جدول باستخدام | للفصل"
    },
    {
      "title": "٥. أخطاء شائعة",
      "content": "اذكر 2-3 أخطاء شائعة بيعملها المتعلمين مع الشرح العامي"
    }
  ],
  "quickRecap": "ملخص سريع: 4-5 نقط قصيرة بالعامية المصرية تلخص كل حاجة، كل نقطة في سطر واحد مبدوءة بـ •"
}
''';
  }
}

String _grammarTopicPrompt({
  required String levelHint,
  required String excludeBlock,
  String? customTopic,
}) {
  if (customTopic != null && customTopic.trim().isNotEmpty) {
    return '''
You are a $_langName language teacher. Your student is at level $levelHint.
The student has specifically requested to practise this grammar topic: "${customTopic.trim()}".
Write a 2-3 sentence explanation in Egyptian Arabic dialect (عامية مصرية), conversational tone, simple language.
Return JSON only, no markdown, no extra text:
{
  "grammarTopic": "${customTopic.trim()}",
  "grammarExplanation": "..."
}
''';
  }
  return '''
You are a $_langName language teacher. Your student is at level $levelHint.
$excludeBlock
Choose ONE grammar topic appropriate for this level and explain it.
Return JSON only, no markdown, no extra text:
{
  "grammarTopic": "Topic name in English (e.g. ${_isGerman ? 'Perfekt, Akkusativ, Modalverben' : 'Present Perfect, Conditionals, Passive Voice'})",
  "grammarExplanation": "2-3 sentence explanation in Egyptian Arabic dialect (عامية مصرية), conversational tone, simple language"
}
''';
}

String _storyPrompt({required String levelHint, required String grammarTopic}) {
  return '''
You are a $_langName language teacher. Your student is at level $levelHint.
Write a short 4-sentence story in $_langName that clearly demonstrates the grammar topic: "$grammarTopic".
The story must be natural, engaging, and easy to follow for this level.
Also provide an Arabic translation of the full story.
Return JSON only, no markdown, no extra text:
{
  "phrase": "Sentence 1.\\nSentence 2.\\nSentence 3.\\nSentence 4.",
  "phraseTranslation": "Full Arabic translation of the story"
}
''';
}

String _vocabularyPrompt({
  required String levelHint,
  required String phrase,
}) {
  if (_isGerman) {
    return '''
You are a German language teacher. Your student is at level $levelHint.
Here is a short German story:
"$phrase"

Extract exactly 10 vocabulary words from this story, focusing on:
- Hard or uncommon words the student is unlikely to know
- Verbs with irregular conjugations or separable prefixes
- Nouns with non-obvious gender (der/die/das)
- Adjectives or adverbs that are level-specific or tricky
- Avoid simple, basic words like "ich", "ist", "und", "haben"

Each word must come directly from or be closely related to the story above.

IMPORTANT rules for the "german" and "article" fields:
- If the word is a noun, "german" must be the noun alone (e.g. "Hund"), and "article" must be its correct article: "der", "die", or "das"
- If the word is a verb, adjective, or adverb, set "article" to null

Return JSON only, no markdown, no extra text:
{
  "words": [
    {
      "german": "German word only, no article",
      "article": "der" | "die" | "das" | null,
      "arabic": "Arabic meaning",
      "example": "One short natural German sentence using this word"
    }
  ]
}
''';
  } else {
    // English — no gendered articles, simpler rules
    return '''
You are an English language teacher. Your student is at level $levelHint.
Here is a short English story:
"$phrase"

Extract exactly 10 vocabulary words from this story, focusing on:
- Hard or uncommon words the student is unlikely to know
- Verbs with irregular past tense forms or tricky usage
- Adjectives or adverbs that are level-specific or nuanced
- Phrasal verbs or collocations worth highlighting
- Avoid simple, basic words like "I", "is", "and", "have"

Each word must come directly from or be closely related to the story above.

IMPORTANT rules for the "german" and "article" fields:
- "german" holds the English word or phrase (keep the field name as-is for compatibility)
- Set "article" to null always (English nouns have no grammatical gender)

Return JSON only, no markdown, no extra text:
{
  "words": [
    {
      "german": "English word or phrase",
      "article": null,
      "arabic": "Arabic meaning",
      "example": "One short natural English sentence using this word"
    }
  ]
}
''';
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Grammar Deep Explain Model
// ─────────────────────────────────────────────────────────────────────────────

class GrammarExplainSection {
  final String title;
  final String content;

  const GrammarExplainSection({required this.title, required this.content});

  factory GrammarExplainSection.fromJson(Map<String, dynamic> j) =>
      GrammarExplainSection(
        title: j['title'] as String? ?? '',
        content: j['content'] as String? ?? '',
      );
}

class GrammarExplainData {
  final String topic;
  final String opening;
  final List<GrammarExplainSection> sections;
  final String quickRecap;

  const GrammarExplainData({
    required this.topic,
    required this.opening,
    required this.sections,
    required this.quickRecap,
  });

  factory GrammarExplainData.fromJson(Map<String, dynamic> j) =>
      GrammarExplainData(
        topic: j['topic'] as String? ?? '',
        opening: j['opening'] as String? ?? '',
        sections: (j['sections'] as List<dynamic>? ?? [])
            .map(
              (e) => GrammarExplainSection.fromJson(e as Map<String, dynamic>),
            )
            .toList(),
        quickRecap: j['quickRecap'] as String? ?? '',
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Grammar Explain Screen
// ─────────────────────────────────────────────────────────────────────────────

class GrammarExplainScreen extends StatefulWidget {
  final String topic;
  final String level;

  const GrammarExplainScreen({
    super.key,
    required this.topic,
    required this.level,
  });

  @override
  State<GrammarExplainScreen> createState() => _GrammarExplainScreenState();
}

class _GrammarExplainScreenState extends State<GrammarExplainScreen> {
  GrammarExplainData? _data;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetchExplanation();
  }

  GermanLevel get _level {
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

  Future<void> _fetchExplanation() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await AiService.ask(
        _explainSystemPrompt(_level.promptHint, widget.topic),
      );
      final json = parseJson(raw);
      if (mounted) {
        setState(() {
          _data = GrammarExplainData.fromJson(json);
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted)
        setState(() {
          _error = e.toString();
          _loading = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgDeep,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_rounded,
            color: AppTokens.textPrimary,
            size: 18,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Grammar Explained',
              style: TextStyle(
                color: AppTokens.textPrimary,
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
            Text(
              widget.topic,
              style: const TextStyle(
                color: AppTokens.teal,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        actions: [
          if (!_loading)
            IconButton(
              icon: const Icon(
                Icons.refresh_rounded,
                color: AppTokens.textSecondary,
                size: 20,
              ),
              tooltip: 'Regenerate explanation',
              onPressed: _fetchExplanation,
            ),
        ],
      ),
      body: _loading
          ? _buildLoading()
          : _error != null
          ? _buildError()
          : _buildContent(),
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
                color: AppTokens.teal,
                strokeWidth: 2.5,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'بيشرحلك ${widget.topic}…',
              style: const TextStyle(
                color: AppTokens.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
              textDirection: TextDirection.rtl,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Generating your Egyptian Arabic explanation',
              style: const TextStyle(color: AppTokens.textMuted, fontSize: 12),
              textAlign: TextAlign.center,
            ),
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
            const Icon(
              Icons.wifi_off_rounded,
              color: AppTokens.danger,
              size: 48,
            ),
            const SizedBox(height: 16),
            const Text(
              'Could not load explanation',
              style: TextStyle(
                color: AppTokens.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _error ?? '',
              style: const TextStyle(color: AppTokens.textMuted, fontSize: 12),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: _fetchExplanation,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try Again'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTokens.teal,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    final data = _data!;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 48),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Level badge ──────────────────────────────────────────────────
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: _level.color.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _level.color.withOpacity(0.35)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.school_rounded, size: 12, color: _level.color),
                    const SizedBox(width: 5),
                    Text(
                      _level.label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _level.color,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: AppTokens.teal.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppTokens.teal.withOpacity(0.25)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.translate_rounded,
                      size: 12,
                      color: AppTokens.teal,
                    ),
                    SizedBox(width: 5),
                    Text(
                      'Egyptian Arabic',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppTokens.teal,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // ── Opening card ─────────────────────────────────────────────────
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  AppTokens.teal.withOpacity(0.15),
                  AppTokens.accent.withOpacity(0.08),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(AppTokens.radiusLg),
              border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: AppTokens.teal.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text('💡', style: TextStyle(fontSize: 16)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        data.topic,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: AppTokens.teal,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  data.opening,
                  style: const TextStyle(
                    fontSize: 15,
                    color: AppTokens.textPrimary,
                    height: 1.7,
                  ),
                  textDirection: TextDirection.rtl,
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // ── Sections ─────────────────────────────────────────────────────
          ...data.sections.map((section) => _SectionCard(section: section)),
          const SizedBox(height: 8),

          // ── Quick recap ──────────────────────────────────────────────────
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppTokens.bgCard,
              borderRadius: BorderRadius.circular(AppTokens.radiusLg),
              border: Border.all(color: AppTokens.gold.withOpacity(0.4)),
              boxShadow: [
                BoxShadow(
                  color: AppTokens.gold.withOpacity(0.07),
                  blurRadius: 16,
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: AppTokens.gold.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.flash_on_rounded,
                        size: 16,
                        color: AppTokens.gold,
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Text(
                      'ملخص سريع',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppTokens.gold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  data.quickRecap,
                  style: const TextStyle(
                    fontSize: 14,
                    color: AppTokens.textPrimary,
                    height: 1.9,
                  ),
                  textDirection: TextDirection.rtl,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Single section card ──────────────────────────────────────────────────────

class _SectionCard extends StatefulWidget {
  const _SectionCard({required this.section});
  final GrammarExplainSection section;

  @override
  State<_SectionCard> createState() => _SectionCardState();
}

class _SectionCardState extends State<_SectionCard> {
  bool _expanded = true;

  Color get _color {
    final t = widget.section.title;
    if (t.startsWith('١')) return AppTokens.teal;
    if (t.startsWith('٢')) return AppTokens.accent;
    if (t.startsWith('٣')) return const Color(0xFF9C64A6);
    if (t.startsWith('٤')) return const Color(0xFF2196F3);
    if (t.startsWith('٥')) return AppTokens.gold;
    return AppTokens.teal;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        decoration: BoxDecoration(
          color: AppTokens.bgCard,
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
          border: Border.all(
            color: _expanded ? _color.withOpacity(0.35) : AppTokens.border,
            width: _expanded ? 1.5 : 1,
          ),
          boxShadow: [
            BoxShadow(color: _color.withOpacity(0.05), blurRadius: 12),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              borderRadius: BorderRadius.circular(AppTokens.radiusLg),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 13, 10, 13),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: _color.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        _sectionIcon(widget.section.title),
                        size: 15,
                        color: _color,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.section.title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: _expanded ? _color : AppTokens.textPrimary,
                        ),
                        textDirection: TextDirection.rtl,
                      ),
                    ),
                    Icon(
                      _expanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 18,
                      color: _color,
                    ),
                  ],
                ),
              ),
            ),
            if (_expanded) ...[
              Container(height: 1, color: _color.withOpacity(0.15)),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Text(
                  widget.section.content,
                  style: const TextStyle(
                    fontSize: 14,
                    color: AppTokens.textPrimary,
                    height: 1.75,
                  ),
                  textDirection: TextDirection.rtl,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  IconData _sectionIcon(String title) {
    if (title.startsWith('١')) return Icons.lightbulb_outline_rounded;
    if (title.startsWith('٢')) return Icons.access_time_rounded;
    if (title.startsWith('٣')) return Icons.build_outlined;
    if (title.startsWith('٤')) return Icons.compare_arrows_rounded;
    if (title.startsWith('٥')) return Icons.warning_amber_rounded;
    return Icons.info_outline_rounded;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Grammar topic lists by level
// ─────────────────────────────────────────────────────────────────────────────

const _kGermanTopicsByLevel = <String, List<String>>{
  'a1': [
    'Artikel (der/die/das)',
    'sein & haben',
    'Personalpronomen',
    'Verben im Präsens',
    'Ja/Nein-Fragen',
    'W-Fragen',
    'Negation mit nicht/kein',
    'Zahlen & Uhrzeit',
    'Possessivpronomen',
    'Akkusativ (einfach)',
  ],
  'a2': [
    'Perfekt',
    'Präteritum (sein/haben)',
    'Modalverben',
    'Dativ',
    'Possessivpronomen im Dativ',
    'Trennbare Verben',
    'Komparation (gut/besser/am besten)',
    'Imperativ',
    'Temporale Konjunktionen (als/wenn)',
    'Wechselpräpositionen',
  ],
  'b1': [
    'Konjunktiv II (Gegenwart)',
    'Relativsätze',
    'Passiv (Präsens)',
    'Indirekte Fragen',
    'Kausale Konjunktionen (weil/da)',
    'Konzessive Konjunktionen (obwohl)',
    'Reflexive Verben',
    'Zweiteilige Konnektoren (nicht nur … sondern auch)',
    'Infinitivkonstruktionen (um … zu)',
    'Zukunft mit werden',
  ],
  'b2': [
    'Konjunktiv I (Indirekte Rede)',
    'Partizipialkonstruktionen',
    'Passiv (alle Zeiten)',
    'Modalpartikeln (doch/ja/eigentlich)',
    'Erweiterte Infinitivgruppen',
    'Nominalisierung',
    'Präpositionen mit Genitiv',
    'Adversative Konjunktionen (während/wohingegen)',
    'Kausale Präpositionen (wegen/aufgrund)',
    'Konzessive Präpositionen (trotz/ungeachtet)',
  ],
};

const _kEnglishTopicsByLevel = <String, List<String>>{
  'a1': [
    'To be & To have',
    'Personal Pronouns',
    'Simple Present',
    'Yes/No Questions',
    'Wh- Questions',
    'Negation (not / don\'t)',
    'Articles (a / an / the)',
    'Plural Nouns',
    'Possessives (my / your / his)',
    'There is / There are',
  ],
  'a2': [
    'Simple Past',
    'Past of to be (was / were)',
    'Present Continuous',
    'Modal Verbs (can / must / should)',
    'Comparative & Superlative',
    'Prepositions of Time & Place',
    'Imperatives',
    'Conjunctions (and / but / because)',
    'How much / How many',
    'Future with going to',
  ],
  'b1': [
    'Present Perfect',
    'Past Continuous',
    'First Conditional',
    'Second Conditional',
    'Relative Clauses (who / which / that)',
    'Passive Voice (Present & Past)',
    'Reported Speech',
    'Gerunds & Infinitives',
    'Linking Words (however / although)',
    'Future with will',
  ],
  'b2': [
    'Third Conditional',
    'Mixed Conditionals',
    'Advanced Passive (all tenses)',
    'Subjunctive Mood',
    'Cleft Sentences',
    'Inversion for Emphasis',
    'Participle Clauses',
    'Nominalization',
    'Advanced Reported Speech',
    'Discourse Markers',
  ],
};

List<String> _topicsForLevel(String levelName) {
  if (_isGerman) {
    return _kGermanTopicsByLevel[levelName] ?? _kGermanTopicsByLevel['a1']!;
  } else {
    return _kEnglishTopicsByLevel[levelName] ?? _kEnglishTopicsByLevel['a1']!;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Screen
// ─────────────────────────────────────────────────────────────────────────────

class DailyLessonScreen extends StatefulWidget {
  final ValueChanged<String>? onLoadPhrase;
  const DailyLessonScreen({super.key, this.onLoadPhrase});

  @override
  State<DailyLessonScreen> createState() => _DailyLessonScreenState();
}

class _DailyLessonScreenState extends State<DailyLessonScreen> {
  DailyLesson? _lesson;
  bool _loading = true;
  String? _error;
  GermanLevel? _level;
  bool _showOnboarding = false;
  int _loadStep = 0;

  String? _customTopic;

  final Set<int> _addedIndexes = {};
  bool _allAdded = false;

  @override
  void initState() {
    super.initState();
    _init();
    StudyLog.start(type: SessionType.dailyLesson);
  }
  @override
  void dispose() {
    unawaited(StudyLog.end());
    super.dispose();
  }

  Future<void> _init() async {
    final isSet = await UserLevelService.isLevelSet();
    if (!isSet) {
      if (mounted)
        setState(() {
          _showOnboarding = true;
          _loading = false;
        });
    } else {
      final level = await UserLevelService.load();
      if (mounted) setState(() => _level = level);
      await _load();
    }
  }

  Future<void> _load({
    bool forceRefresh = false,
    bool showPicker = false,
  }) async {
    final level = _level;
    if (level == null) return;

    if (showPicker || (!forceRefresh && _lesson == null)) {
      final cached = await DailyLessonCache.load(level);
      if (cached == null) {
        final picked = await _openTopicPicker();
        if (picked != null && picked.isNotEmpty) {
          _customTopic = picked;
        }
      }
    }

    if (forceRefresh) {
      await DailyLessonCache.clear();
      _customTopic = null;
    }

    setState(() {
      _loading = true;
      _error = null;
      _loadStep = 0;
    });

    try {
      final lesson = await _fetchWithSteps(level);
      if (mounted)
        setState(() {
          _lesson = lesson;
          _loading = false;
          _loadStep = 0;
          _addedIndexes.clear();
          _allAdded = false;
        });
    } catch (e) {
      if (mounted)
        setState(() {
          _error = e.toString();
          _loading = false;
          _loadStep = 0;
        });
    }
  }

  Future<DailyLesson> _fetchWithSteps(GermanLevel level) async {
    if (_customTopic == null) {
      final cached = await DailyLessonCache.load(level);
      if (cached != null) return cached;
    }

    final history = await GrammarHistoryService.load();
    final excludeBlock = history.isEmpty
        ? ''
        : 'Do NOT use any of these already-covered grammar topics:\n'
              '${history.map((e) => '- ${e.topic}').join('\n')}\n';
    final levelHint = level.promptHint;

    // ── Step 1: grammar topic + explanation ──────────────────────────────
    if (mounted) setState(() => _loadStep = 1);

    final raw1 = await AiService.ask(
      _grammarTopicPrompt(
        levelHint: levelHint,
        excludeBlock: excludeBlock,
        customTopic: _customTopic,
      ),
    );

    final json1 = parseJson(raw1);
    final grammarTopic = json1['grammarTopic'] as String? ?? '';
    final grammarExplanation = json1['grammarExplanation'] as String? ?? '';

    // ── Step 2: story ────────────────────────────────────────────────────
    if (mounted) setState(() => _loadStep = 2);
    final raw2 = await AiService.ask(
      _storyPrompt(levelHint: levelHint, grammarTopic: grammarTopic),
    );
    final json2 = parseJson(raw2);
    final phrase = json2['phrase'] as String? ?? '';

    // ── Step 3: vocabulary from the story ────────────────────────────────
    if (mounted) setState(() => _loadStep = 3);
    final raw3 = await AiService.ask(
      _vocabularyPrompt(levelHint: levelHint, phrase: phrase),
    );
    final json3 = parseJson(raw3);

    final now = DateTime.now();
    final today =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    final lesson = DailyLesson(
      grammarTopic: grammarTopic,
      grammarExplanation: grammarExplanation,
      phrase: phrase,
      phraseTranslation: json2['phraseTranslation'] as String? ?? '',
      words: (json3['words'] as List<dynamic>? ?? [])
          .map((e) => DailyWord.fromJson(e as Map<String, dynamic>))
          .toList(),
      date: today,
      level: level.name,
    );

    await GrammarHistoryService.add(lesson);
    if (_customTopic == null) await DailyLessonCache.save(lesson);
    return lesson;
  }

  // ── FIX: added useSafeArea: true ─────────────────────────────────────────
  Future<String?> _openTopicPicker() {
    return showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppTokens.bgCard,
      isScrollControlled: true,
      isDismissible: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _GrammarPickerSheet(level: _level ?? GermanLevel.a1),
    );
  }

  Future<void> _onLevelSelected(GermanLevel level) async {
    await UserLevelService.save(level);
    setState(() {
      _level = level;
      _showOnboarding = false;
      _loading = true;
    });
    await _load();
  }

  Future<void> _changeLevel() async {
    final level = await showModalBottomSheet<GermanLevel>(
      context: context,
      backgroundColor: AppTokens.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _LevelPickerSheet(current: _level),
    );
    if (level != null && level != _level) {
      await UserLevelService.save(level);
      setState(() => _level = level);
      await _load(forceRefresh: true);
    }
  }

  Future<void> _addWordToDictionary(int index) async {
    final word = _lesson!.words[index];
    await DictionaryService.saveEntry(
      TranslationResult(
        word: word.german,
        arabicTranslation: word.arabic,
        article: null,
        exampleSentence: word.example,
        exampleSentenceArabic: '',
      ),
    );
    setState(() => _addedIndexes.add(index));
    _showSnack('Added "${word.german}" to Dictionary ✓');
  }

  Future<void> _addAllToDictionary() async {
    if (_lesson == null) return;
    for (int i = 0; i < _lesson!.words.length; i++) {
      if (!_addedIndexes.contains(i)) {
        final word = _lesson!.words[i];
        await DictionaryService.saveEntry(
          TranslationResult(
            word: word.german,
            arabicTranslation: word.arabic,
            article: null,
            exampleSentence: word.example,
            exampleSentenceArabic: '',
          ),
        );
        _addedIndexes.add(i);
      }
    }
    setState(() => _allAdded = true);
    _showSnack('All ${_lesson!.words.length} words added to Dictionary ✓');
  }

  void _loadPhraseIntoEditor() {
    if (_lesson == null) return;
    widget.onLoadPhrase?.call(_lesson!.phrase);
    Navigator.pop(context);
  }

  void _openGrammarExplain() {
    if (_lesson == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GrammarExplainScreen(
          topic: _lesson!.grammarTopic,
          level: _lesson!.level,
        ),
      ),
    );
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _showGrammarHistory() async {
    final history = await GrammarHistoryService.load();
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTokens.bgCard,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _GrammarHistorySheet(
        history: history,
        onClear: () async {
          await GrammarHistoryService.clear();
          if (mounted) Navigator.pop(ctx);
          _showSnack('Grammar history cleared');
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_showOnboarding) {
      return _LevelOnboardingScreen(onSelect: _onLevelSelected);
    }

    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgDeep,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_rounded,
            color: AppTokens.textPrimary,
            size: 18,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Row(
          children: [
            Text(
              'Daily $_langName Lesson',
              style: const TextStyle(
                color: AppTokens.textPrimary,
                fontWeight: FontWeight.w700,
                fontSize: 17,
              ),
            ),
            if (_level != null) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _level!.color.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _level!.color.withOpacity(0.4)),
                ),
                child: Text(
                  _level!.label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: _level!.color,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (!_loading) ...[
            IconButton(
              icon: const Icon(
                Icons.edit_note_rounded,
                color: AppTokens.textSecondary,
                size: 22,
              ),
              tooltip: 'Choose grammar topic',
              onPressed: () async {
                final picked = await _openTopicPicker();
                if (picked == null) return;
                if (picked.isEmpty) {
                  setState(() => _customTopic = null);
                } else {
                  setState(() => _customTopic = picked);
                }
                await _load(forceRefresh: true);
              },
            ),
            IconButton(
              icon: const Icon(
                Icons.tune_rounded,
                color: AppTokens.textSecondary,
                size: 20,
              ),
              tooltip: 'Change level',
              onPressed: _changeLevel,
            ),
            IconButton(
              icon: const Icon(
                Icons.history_edu_rounded,
                color: AppTokens.textSecondary,
                size: 20,
              ),
              tooltip: 'Grammar history',
              onPressed: _showGrammarHistory,
            ),
            IconButton(
              icon: const Icon(
                Icons.refresh_rounded,
                color: AppTokens.textSecondary,
                size: 20,
              ),
              tooltip: 'Generate new lesson',
              onPressed: () => _load(forceRefresh: true),
            ),
          ],
        ],
      ),
      body: _loading
          ? _buildLoading()
          : _error != null
          ? _buildError()
          : _buildContent(),
    );
  }

  Widget _buildLoading() {
    final steps = [
      (1, 'Choosing grammar topic…'),
      (2, 'Writing story…'),
      (3, 'Extracting vocabulary…'),
    ];
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(
              color: AppTokens.accent,
              strokeWidth: 2,
            ),
            const SizedBox(height: 28),
            ...steps.map((s) {
              final done = _loadStep > s.$1;
              final active = _loadStep == s.$1;
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: done
                            ? AppTokens.teal.withOpacity(0.2)
                            : active
                            ? AppTokens.accent.withOpacity(0.15)
                            : AppTokens.bgElevated,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: done
                              ? AppTokens.teal.withOpacity(0.5)
                              : active
                              ? AppTokens.accent.withOpacity(0.4)
                              : AppTokens.border,
                        ),
                      ),
                      child: Icon(
                        done ? Icons.check_rounded : Icons.circle_outlined,
                        size: 13,
                        color: done
                            ? AppTokens.teal
                            : active
                            ? AppTokens.accent
                            : AppTokens.textMuted,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      s.$2,
                      style: TextStyle(
                        fontSize: 13,
                        color: done
                            ? AppTokens.textMuted
                            : active
                            ? AppTokens.textPrimary
                            : AppTokens.textMuted,
                        fontWeight: active
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
                  ],
                ),
              );
            }),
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
            const Icon(
              Icons.wifi_off_rounded,
              color: AppTokens.danger,
              size: 48,
            ),
            const SizedBox(height: 16),
            const Text(
              'Could not load lesson',
              style: TextStyle(
                color: AppTokens.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _error ?? '',
              style: const TextStyle(color: AppTokens.textMuted, fontSize: 12),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try Again'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTokens.accent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    final lesson = _lesson!;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _DateBadge(level: _level, customTopic: _customTopic),
          const SizedBox(height: 20),
          _SectionHeader(
            icon: Icons.school_rounded,
            iconColor: AppTokens.teal,
            label: "Today's Grammar",
          ),
          const SizedBox(height: 10),
          _GrammarCard(lesson: lesson, onExplain: _openGrammarExplain),
          const SizedBox(height: 24),
          _SectionHeader(
            icon: Icons.auto_stories_rounded,
            iconColor: AppTokens.accent,
            label: 'Story Phrase',
          ),
          const SizedBox(height: 10),
          _PhraseCard(lesson: lesson, onLoad: _loadPhraseIntoEditor),
          const SizedBox(height: 24),
          Row(
            children: [
              const _SectionHeader(
                icon: Icons.menu_book_rounded,
                iconColor: AppTokens.gold,
                label: '10 New Words',
              ),
              const Spacer(),
              if (!_allAdded)
                GestureDetector(
                  onTap: _addAllToDictionary,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppTokens.gold.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: AppTokens.gold.withOpacity(0.3),
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.add_rounded,
                          size: 13,
                          color: AppTokens.gold,
                        ),
                        SizedBox(width: 4),
                        Text(
                          'Add all',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppTokens.gold,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: AppTokens.teal.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.check_rounded,
                        size: 13,
                        color: AppTokens.teal,
                      ),
                      SizedBox(width: 4),
                      Text(
                        'All added',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppTokens.teal,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          ...List.generate(lesson.words.length, (i) {
            final word = lesson.words[i];
            final added = _addedIndexes.contains(i);
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _WordCard(
                index: i,
                word: word,
                added: added,
                onAdd: added ? null : () => _addWordToDictionary(i),
              ),
            );
          }),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Onboarding
// ─────────────────────────────────────────────────────────────────────────────

class _LevelOnboardingScreen extends StatelessWidget {
  const _LevelOnboardingScreen({required this.onSelect});
  final ValueChanged<GermanLevel> onSelect;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 48, 28, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [AppTokens.accent, AppTokens.teal],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: AppTokens.accent.withOpacity(0.3),
                      blurRadius: 20,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.school_rounded,
                  color: Colors.white,
                  size: 32,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                "What's your $_langName level?",
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: AppTokens.textPrimary,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                "We'll tailor each daily lesson — grammar, story, and vocabulary — to match your $_langName level.",
                style: const TextStyle(
                  fontSize: 14,
                  color: AppTokens.textSecondary,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 36),
              ...GermanLevel.values.map(
                (level) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _LevelCard(
                    level: level,
                    onTap: () => onSelect(level),
                    selected: false,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LevelCard extends StatelessWidget {
  const _LevelCard({
    required this.level,
    required this.onTap,
    required this.selected,
  });
  final GermanLevel level;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: selected ? level.color.withOpacity(0.08) : AppTokens.bgCard,
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
          border: Border.all(
            color: level.color.withOpacity(selected ? 0.6 : 0.35),
            width: selected ? 1.5 : 1,
          ),
          boxShadow: [
            BoxShadow(color: level.color.withOpacity(0.07), blurRadius: 12),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: level.color.withOpacity(0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: Text(
                level.label,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: level.color,
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    level.description,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppTokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    level.exampleTopics,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (selected)
              Icon(Icons.check_circle_rounded, size: 20, color: level.color)
            else
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 14,
                color: level.color.withOpacity(0.6),
              ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Level picker bottom sheet
// ─────────────────────────────────────────────────────────────────────────────

class _LevelPickerSheet extends StatelessWidget {
  const _LevelPickerSheet({this.current});
  final GermanLevel? current;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: AppTokens.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Change Level',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppTokens.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'A new lesson will be generated for the new level.',
            style: TextStyle(fontSize: 12, color: AppTokens.textSecondary),
          ),
          const SizedBox(height: 16),
          ...GermanLevel.values.map(
            (level) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _LevelCard(
                level: level,
                selected: level == current,
                onTap: () => Navigator.pop(context, level),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sub-widgets
// ─────────────────────────────────────────────────────────────────────────────

class _DateBadge extends StatelessWidget {
  const _DateBadge({this.level, this.customTopic});
  final GermanLevel? level;
  final String? customTopic;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    const months = [
      '',
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ];
    final label = '${now.day} ${months[now.month]} ${now.year}';
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: AppTokens.accent.withOpacity(0.1),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppTokens.accent.withOpacity(0.25)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.calendar_today_rounded,
                size: 12,
                color: AppTokens.accent,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTokens.accent,
                ),
              ),
            ],
          ),
        ),
        if (customTopic != null && customTopic!.isNotEmpty) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: AppTokens.teal.withOpacity(0.1),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.edit_note_rounded,
                  size: 12,
                  color: AppTokens.teal,
                ),
                const SizedBox(width: 5),
                const Text(
                  'Custom topic',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppTokens.teal,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.iconColor,
    required this.label,
  });
  final IconData icon;
  final Color iconColor;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: iconColor.withOpacity(0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 16, color: iconColor),
        ),
        const SizedBox(width: 10),
        Text(
          label,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: AppTokens.textPrimary,
            letterSpacing: -0.2,
          ),
        ),
      ],
    );
  }
}

// ── Grammar card ─────────────────────────────────────────────────────────────

class _GrammarCard extends StatelessWidget {
  const _GrammarCard({required this.lesson, required this.onExplain});
  final DailyLesson lesson;
  final VoidCallback onExplain;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
        boxShadow: [
          BoxShadow(color: AppTokens.teal.withOpacity(0.06), blurRadius: 16),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: AppTokens.teal.withOpacity(0.1),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(AppTokens.radiusLg),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.auto_stories_rounded,
                  size: 16,
                  color: AppTokens.teal,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    lesson.grammarTopic,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppTokens.teal,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Text(
              lesson.grammarExplanation,
              style: const TextStyle(
                fontSize: 14,
                color: AppTokens.textPrimary,
                height: 1.65,
              ),
              textDirection: TextDirection.rtl,
            ),
          ),
          Container(height: 1, color: AppTokens.teal.withOpacity(0.12)),
          InkWell(
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => GrammarQuizScreen(
                  grammarTopic: lesson.grammarTopic,
                  grammarExplanation: lesson.grammarExplanation,
                  level: lesson.level,
                  words: lesson.words,
                ),
              ),
            ),
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(AppTokens.radiusLg),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: AppTokens.accent.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: const Icon(
                      Icons.quiz_rounded,
                      size: 14,
                      color: AppTokens.accent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    'Practice with Quiz',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTokens.accent,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppTokens.accent.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      '5 questions',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: AppTokens.accent,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 11,
                    color: AppTokens.accent.withOpacity(0.5),
                  ),
                ],
              ),
            ),
          ),
          Container(height: 1, color: AppTokens.teal.withOpacity(0.12)),
          InkWell(
            onTap: onExplain,
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(AppTokens.radiusLg),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: AppTokens.teal.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: const Icon(
                      Icons.menu_book_rounded,
                      size: 14,
                      color: AppTokens.teal,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    'Explain this grammar rule',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTokens.teal,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppTokens.teal.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      'عامية مصرية',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: AppTokens.teal,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 11,
                    color: AppTokens.teal.withOpacity(0.5),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PhraseCard extends StatelessWidget {
  const _PhraseCard({required this.lesson, required this.onLoad});
  final DailyLesson lesson;
  final VoidCallback onLoad;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: AppTokens.accent.withOpacity(0.3)),
        boxShadow: [
          BoxShadow(color: AppTokens.accent.withOpacity(0.08), blurRadius: 16),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: TappableWordText(
              text: lesson.phrase,
              alignment: WrapAlignment.start,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: AppTokens.textPrimary,
                height: 1.75,
              ),
            ),
          ),
          Container(height: 1, color: AppTokens.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Text(
              lesson.phraseTranslation,
              style: const TextStyle(
                fontSize: 14,
                color: AppTokens.textSecondary,
                height: 1.55,
              ),
              textDirection: TextDirection.rtl,
            ),
          ),
          Container(height: 1, color: AppTokens.border),
          InkWell(
            onTap: onLoad,
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(AppTokens.radiusLg),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
        ],
      ),
    );
  }
}

class _WordCard extends StatelessWidget {
  const _WordCard({
    required this.index,
    required this.word,
    required this.added,
    this.onAdd,
  });
  final int index;
  final DailyWord word;
  final bool added;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(
          color: added ? AppTokens.teal.withOpacity(0.3) : AppTokens.border,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 26,
              height: 26,
              margin: const EdgeInsets.only(right: 12, top: 1),
              decoration: BoxDecoration(
                color: AppTokens.gold.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              alignment: Alignment.center,
              child: Text(
                '${index + 1}',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppTokens.gold,
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    word.german,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppTokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    word.arabic,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppTokens.textSecondary,
                    ),
                    textDirection: TextDirection.rtl,
                  ),
                  if (word.example.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppTokens.bgElevated,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: AppTokens.border),
                      ),
                      child: TappableWordText(
                        text: word.example,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTokens.textSecondary,
                          fontStyle: FontStyle.italic,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: onAdd,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: added
                      ? AppTokens.teal.withOpacity(0.12)
                      : AppTokens.gold.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: added
                        ? AppTokens.teal.withOpacity(0.3)
                        : AppTokens.gold.withOpacity(0.3),
                  ),
                ),
                child: Icon(
                  added ? Icons.check_rounded : Icons.add_rounded,
                  size: 16,
                  color: added ? AppTokens.teal : AppTokens.gold,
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
// Grammar History Bottom Sheet
// ─────────────────────────────────────────────────────────────────────────────

class _GrammarHistorySheet extends StatefulWidget {
  const _GrammarHistorySheet({required this.history, required this.onClear});
  final List<GrammarHistoryEntry> history;
  final VoidCallback onClear;

  @override
  State<_GrammarHistorySheet> createState() => _GrammarHistorySheetState();
}

class _GrammarHistorySheetState extends State<_GrammarHistorySheet> {
  int? _expandedIndex;

  @override
  Widget build(BuildContext context) {
    final history = widget.history.reversed.toList();
    return DraggableScrollableSheet(
      initialChildSize: 0.6,
      minChildSize: 0.4,
      maxChildSize: 0.93,
      expand: false,
      builder: (_, scrollCtrl) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppTokens.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppTokens.teal.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.history_edu_rounded,
                    size: 16,
                    color: AppTokens.teal,
                  ),
                ),
                const SizedBox(width: 10),
                const Text(
                  'Covered Grammar Topics',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppTokens.textPrimary,
                  ),
                ),
                const Spacer(),
                Text(
                  '${history.length} topics',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTokens.textMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Tap a topic to see its explanation and words.',
              style: TextStyle(fontSize: 12, color: AppTokens.textSecondary),
            ),
            const SizedBox(height: 14),
            Expanded(
              child: history.isEmpty
                  ? Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      decoration: BoxDecoration(
                        color: AppTokens.bgElevated,
                        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                        border: Border.all(color: AppTokens.border),
                      ),
                      child: const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.school_outlined,
                            color: AppTokens.textMuted,
                            size: 32,
                          ),
                          SizedBox(height: 8),
                          Text(
                            'No lessons generated yet.',
                            style: TextStyle(
                              color: AppTokens.textMuted,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      controller: scrollCtrl,
                      itemCount: history.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, i) {
                        final entry = history[i];
                        final isExpanded = _expandedIndex == i;
                        return _HistoryEntryTile(
                          entry: entry,
                          index: history.length - i,
                          isExpanded: isExpanded,
                          onTap: () => setState(
                            () => _expandedIndex = isExpanded ? null : i,
                          ),
                        );
                      },
                    ),
            ),
            if (history.isNotEmpty) ...[
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: widget.onClear,
                  icon: const Icon(Icons.delete_outline_rounded, size: 16),
                  label: const Text('Clear History'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTokens.danger,
                    side: BorderSide(color: AppTokens.danger.withOpacity(0.4)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _HistoryEntryTile extends StatelessWidget {
  const _HistoryEntryTile({
    required this.entry,
    required this.index,
    required this.isExpanded,
    required this.onTap,
  });
  final GrammarHistoryEntry entry;
  final int index;
  final bool isExpanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    GermanLevel? level;
    try {
      level = GermanLevel.values.firstWhere((l) => l.name == entry.level);
    } catch (_) {}
    final levelColor = level?.color ?? AppTokens.teal;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: isExpanded ? AppTokens.bgElevated : AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(
          color: isExpanded
              ? AppTokens.teal.withOpacity(0.35)
              : AppTokens.border,
          width: isExpanded ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppTokens.radiusMd),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: AppTokens.teal.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '$index',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: AppTokens.teal,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.topic,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppTokens.textPrimary,
                          ),
                        ),
                        Row(
                          children: [
                            Text(
                              entry.date,
                              style: const TextStyle(
                                fontSize: 10,
                                color: AppTokens.textMuted,
                              ),
                            ),
                            if (level != null) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: levelColor.withOpacity(0.12),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  level.label,
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                    color: levelColor,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    isExpanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: AppTokens.teal,
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded) ...[
            Container(height: 1, color: AppTokens.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Text(
                entry.explanation,
                style: const TextStyle(
                  fontSize: 13,
                  color: AppTokens.textPrimary,
                  height: 1.6,
                ),
                textDirection: TextDirection.rtl,
              ),
            ),
            if (entry.words.isNotEmpty) ...[
              Container(height: 1, color: AppTokens.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                child: Row(
                  children: [
                    const Icon(
                      Icons.menu_book_rounded,
                      size: 13,
                      color: AppTokens.gold,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${entry.words.length} words',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppTokens.gold,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: entry.words
                      .map(
                        (w) => Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: AppTokens.bgDeep,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppTokens.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                w.german,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppTokens.textPrimary,
                                ),
                              ),
                              Text(
                                w.arabic,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTokens.textSecondary,
                                ),
                                textDirection: TextDirection.rtl,
                              ),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Grammar Picker Bottom Sheet  ← KEYBOARD FIX IS HERE
// ─────────────────────────────────────────────────────────────────────────────
// ─────────────────────────────────────────────────────────────────────────────
// Grammar Picker Bottom Sheet
// ─────────────────────────────────────────────────────────────────────────────

class _GrammarPickerSheet extends StatefulWidget {
  const _GrammarPickerSheet({required this.level});
  final GermanLevel level;

  @override
  State<_GrammarPickerSheet> createState() => _GrammarPickerSheetState();
}

class _GrammarPickerSheetState extends State<_GrammarPickerSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final TextEditingController _textCtrl = TextEditingController();
  final DraggableScrollableController _sheetCtrl =
      DraggableScrollableController();
  final FocusNode _focusNode = FocusNode();
  String? _selected;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);

    // When the TextField gains focus, snap sheet to max so content is visible
    _focusNode.addListener(() {
      if (_focusNode.hasFocus) {
        // Small delay lets the keyboard animation start first
        Future.delayed(const Duration(milliseconds: 100), () {
          if (_sheetCtrl.isAttached) {
            _sheetCtrl.animateTo(
              0.95,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
            );
          }
        });
      }
    });

    // Switch to Custom Input tab automatically when sheet is opened
    // (no-op, just ensuring tab listener is in place)
    _tabs.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabs.dispose();
    _textCtrl.dispose();
    _sheetCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  List<String> get _topics => _topicsForLevel(widget.level.name);

  void _confirm(String topic) => Navigator.pop(context, topic);
  void _letAiDecide() => Navigator.pop(context, '');

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      controller: _sheetCtrl,
      initialChildSize: 0.72,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, scrollCtrl) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Handle + header (never scrolls away) ────────────────────
            const SizedBox(height: 12),
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppTokens.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: AppTokens.accent.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.edit_note_rounded,
                      size: 18,
                      color: AppTokens.accent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Choose a Grammar Topic',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppTokens.textPrimary,
                          ),
                        ),
                        Text(
                          'Or let the AI pick for you',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: widget.level.color.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: widget.level.color.withOpacity(0.4),
                      ),
                    ),
                    child: Text(
                      widget.level.label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: widget.level.color,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                height: 38,
                decoration: BoxDecoration(
                  color: AppTokens.bgElevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTokens.border),
                ),
                child: TabBar(
                  controller: _tabs,
                  indicator: BoxDecoration(
                    color: AppTokens.accent.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: AppTokens.accent.withOpacity(0.4),
                    ),
                  ),
                  indicatorSize: TabBarIndicatorSize.tab,
                  dividerColor: Colors.transparent,
                  labelStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                  unselectedLabelStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                  labelColor: AppTokens.accent,
                  unselectedLabelColor: AppTokens.textSecondary,
                  tabs: const [
                    Tab(text: '📋  Topic List'),
                    Tab(text: '✏️  Custom Input'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // ── Tab content ──────────────────────────────────────────────
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  // ── Tab 1: curated list ────────────────────────────────
                  ListView.separated(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                    itemCount: _topics.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final topic = _topics[i];
                      final isSelected = _selected == topic;
                      return GestureDetector(
                        onTap: () => setState(() => _selected = topic),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 13,
                          ),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? AppTokens.accent.withOpacity(0.1)
                                : AppTokens.bgElevated,
                            borderRadius:
                                BorderRadius.circular(AppTokens.radiusMd),
                            border: Border.all(
                              color: isSelected
                                  ? AppTokens.accent.withOpacity(0.5)
                                  : AppTokens.border,
                              width: isSelected ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? AppTokens.accent.withOpacity(0.15)
                                      : AppTokens.bgCard,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: isSelected
                                        ? AppTokens.accent.withOpacity(0.5)
                                        : AppTokens.border,
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: isSelected
                                    ? const Icon(
                                        Icons.check_rounded,
                                        size: 13,
                                        color: AppTokens.accent,
                                      )
                                    : Text(
                                        '${i + 1}',
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color: AppTokens.textMuted,
                                        ),
                                      ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  topic,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: isSelected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: isSelected
                                        ? AppTokens.textPrimary
                                        : AppTokens.textSecondary,
                                  ),
                                ),
                              ),
                              if (isSelected)
                                const Icon(
                                  Icons.arrow_forward_ios_rounded,
                                  size: 12,
                                  color: AppTokens.accent,
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),

                  // ── Tab 2: custom text input ───────────────────────────
                  // KEY CHANGE: use ListView (not SingleChildScrollView)
                  // so it shares the same scroll controller as the sheet,
                  // allowing the sheet to be dragged up when needed.
                  ListView(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                    children: [
                      Text(
                        'Type any $_langName grammar topic you want to practise:',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTokens.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _textCtrl,
                        // ↓ attach our FocusNode so we can react to focus
                        focusNode: _focusNode,
                        style: const TextStyle(
                          fontSize: 15,
                          color: AppTokens.textPrimary,
                        ),
                        decoration: InputDecoration(
                          hintText: _isGerman
                              ? 'e.g. Konjunktiv II, Passiv, Relativsätze…'
                              : 'e.g. Present Perfect, Conditionals, Passive…',
                          hintStyle: const TextStyle(
                            color: AppTokens.textMuted,
                            fontSize: 14,
                          ),
                          filled: true,
                          fillColor: AppTokens.bgElevated,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          border: OutlineInputBorder(
                            borderRadius:
                                BorderRadius.circular(AppTokens.radiusMd),
                            borderSide:
                                const BorderSide(color: AppTokens.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius:
                                BorderRadius.circular(AppTokens.radiusMd),
                            borderSide:
                                const BorderSide(color: AppTokens.border),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius:
                                BorderRadius.circular(AppTokens.radiusMd),
                            borderSide: const BorderSide(
                              color: AppTokens.accent,
                              width: 1.5,
                            ),
                          ),
                          prefixIcon: const Icon(
                            Icons.edit_rounded,
                            size: 18,
                            color: AppTokens.textMuted,
                          ),
                        ),
                        onChanged: (_) => setState(() {}),
                        textInputAction: TextInputAction.done,
                        onSubmitted: (v) {
                          if (v.trim().isNotEmpty) _confirm(v.trim());
                        },
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Quick ideas:',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTokens.textMuted,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: _topics.take(5).map((t) {
                          return GestureDetector(
                            onTap: () {
                              _textCtrl.text = t;
                              setState(() {});
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: AppTokens.bgElevated,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: AppTokens.border),
                              ),
                              child: Text(
                                t,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTokens.textSecondary,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      // Extra space so content isn't jammed against the
                      // action bar when the keyboard is open
                      const SizedBox(height: 80),
                    ],
                  ),
                ],
              ),
            ),

            // ── Bottom action row ────────────────────────────────────────
            // Wrap in SafeArea so it sits above the nav bar on notched
            // devices; the keyboard itself pushes the whole sheet up
            // because showModalBottomSheet uses isScrollControlled: true
            // together with the Scaffold's resizeToAvoidBottomInset.
            SafeArea(
              top: false,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                decoration: const BoxDecoration(
                  color: AppTokens.bgCard,
                  border: Border(top: BorderSide(color: AppTokens.border)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _letAiDecide,
                        icon: const Icon(
                          Icons.auto_awesome_rounded,
                          size: 15,
                        ),
                        label: const Text('AI decides'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTokens.textSecondary,
                          side: const BorderSide(color: AppTokens.border),
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              AppTokens.radiusMd,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: AnimatedBuilder(
                        animation: Listenable.merge([_tabs, _textCtrl]),
                        builder: (_, __) {
                          final isListTab = _tabs.index == 0;
                          final canConfirm = isListTab
                              ? _selected != null
                              : _textCtrl.text.trim().isNotEmpty;
                          final topic = isListTab
                              ? (_selected ?? '')
                              : _textCtrl.text.trim();

                          return ElevatedButton.icon(
                            onPressed:
                                canConfirm ? () => _confirm(topic) : null,
                            icon: const Icon(
                              Icons.play_arrow_rounded,
                              size: 16,
                            ),
                            label: const Text('Generate Lesson'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTokens.accent,
                              disabledBackgroundColor:
                                  AppTokens.accent.withOpacity(0.25),
                              foregroundColor: Colors.white,
                              disabledForegroundColor:
                                  Colors.white.withOpacity(0.4),
                              padding:
                                  const EdgeInsets.symmetric(vertical: 13),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  AppTokens.radiusMd,
                                ),
                              ),
                              elevation: 0,
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
} 