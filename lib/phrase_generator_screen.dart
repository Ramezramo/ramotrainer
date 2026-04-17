import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:ramotrainer/main.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Grammar data — per language, per CEFR level
// ─────────────────────────────────────────────────────────────────────────────

const Map<String, Map<String, List<String>>> _kGrammarData = {
  'German': {
    'A1': [
      'Sein & haben (present)',
      'Regular verb conjugation',
      'Definite & indefinite articles',
      'Nominative case',
      'Accusative case (basic)',
      'Personal pronouns',
      'Negation: nicht & kein',
      'W-questions',
      'Ja/Nein questions',
      'Plural forms (basic)',
      'Separable verbs (basic)',
      'Modal: können & müssen',
      'Imperative (informal)',
      'Possessive articles',
      'Numbers & time',
    ],
    'A2': [
      'Dative case',
      'Prepositions + accusative',
      'Prepositions + dative',
      'Two-way prepositions',
      'Perfekt (haben & sein)',
      'Simple past: sein/haben',
      'Reflexive verbs',
      'Comparative & superlative',
      'Coordinating conjunctions',
      'Modal verbs (full set)',
      'Subordinating: weil/dass/wenn',
      'Verb-second word order',
      'Genitive case (basic)',
      'Demonstrative pronouns',
      'Imperative (formal: Sie)',
    ],
    'B1': [
      'Präteritum (regular & irregular)',
      'Plusquamperfekt',
      'Futur I (werden)',
      'Präsens Passiv',
      'Infinitive + zu',
      'Relative clauses (nom/acc)',
      'Konjunktiv I (basic)',
      'Conjunctions: obwohl/während',
      'Two-way preps (move vs. loc.)',
      'Adjective declension (all cases)',
      'Genitive case (full)',
      'Temporal adverbs',
      'Nominalisations',
      'Da-/wo-compounds',
      'Negation nuances',
    ],
    'B2': [
      'Konjunktiv II (würden+inf.)',
      'Konjunktiv II + modals',
      'Passive + modal verbs',
      'Passive (Prät. & Perfekt)',
      'Extended participial phrases',
      'Relative clauses (gen/dat)',
      'Konjunktiv I (full)',
      'um…zu / ohne…zu / anstatt…zu',
      'Double infinitive',
      'Verb + preposition collocations',
      'Adjective as noun',
      'Concessive conjunctions',
      'Causal connectors',
      'Focus particles',
      'Complex connectors',
    ],
    'C1': [
      'Konjunktiv II (past)',
      'Advanced passive (sein-Passiv)',
      'Participial attribute clauses',
      'Subjunctive in formal writing',
      'Complex noun phrases',
      'Modal particles (doch/ja/halt)',
      'Advanced relative clauses',
      'Complex subordinate chains',
      'Reported speech (press style)',
      'Rhetorical structures',
      'Abstract noun collocations',
      'Functional passive (lassen+sich)',
      'Prepositional adverbs',
      'Register shifts',
      'Nuanced negation',
    ],
    'C2': [
      'Full Konjunktiv I/II mastery',
      'Complex participial constructions',
      'Literary tenses',
      'Modal particle combinations',
      'Irony in syntax',
      'Ellipsis & pro-drop',
      'Stylistic inversion',
      'Complex appositive phrases',
      'Hypotactic architecture',
      'Academic hedging',
      'Idiomatic structures',
      'Contrastive focus',
      'Pragmatic connectors',
      'Nominalisation chains',
      'Discourse organisation markers',
    ],
  },
  'English': {
    'A1': [
      'Present Simple (am/have)',
      'Articles (a/an/the)',
      'Personal pronouns',
      'Possessive adjectives',
      'There is / There are',
      'This/that/these/those',
      'Prepositions of place',
      'Basic question forms',
      'Yes/No questions',
      'Negation (do not / is not)',
      'Plural nouns (regular)',
      'Imperatives',
      'Cardinal numbers & time',
      'Common adjectives',
      'Simple conjunctions',
    ],
    'A2': [
      'Present Continuous',
      'Past Simple',
      'Future: going to',
      'Future: will (predictions)',
      'Comparative adjectives',
      'Superlative adjectives',
      'Countable & uncountable',
      'Some/any/much/many',
      'Prepositions of time',
      'Modal verbs: can/could/should',
      'Adverbs of frequency',
      'Object pronouns',
      'Past Continuous',
      'Connectors: because/so',
      'Question words',
    ],
    'B1': [
      'Present Perfect Simple',
      'Present Perfect vs. Past Simple',
      'Present Perfect Continuous',
      'Past Perfect',
      'First Conditional',
      'Second Conditional',
      'Passive Voice (pres. & past)',
      'Reported Speech',
      'Relative Clauses',
      'Modal verbs: must/have to',
      'Gerund vs. Infinitive',
      'Adverbial clauses',
      'Quantifiers',
      'Linking words',
      'Question tags',
    ],
    'B2': [
      'Past Perfect Continuous',
      'Third Conditional',
      'Mixed Conditionals',
      'Passive - all tenses',
      'Causative passive',
      'Wish & If only',
      'Inversion for emphasis',
      'Cleft sentences',
      'Reporting verbs',
      'Noun clauses',
      'Non-defining relative clauses',
      'Advanced modals',
      'Participle clauses',
      'Discourse markers',
      'Hedging language',
    ],
    'C1': [
      'Advanced inversion',
      'Subjunctive (formal)',
      'Complex passive',
      'Nominalisation',
      'Advanced reported speech',
      'Mixed/inverted conditionals',
      'Ellipsis & substitution',
      'Advanced participle clauses',
      'Appositives & comment clauses',
      'Register & style shifts',
      'Concessive clauses',
      'Complex prepositional phrases',
      'Stance adverbs',
      'Fronting for emphasis',
      'Idiomatic collocations',
    ],
    'C2': [
      'All conditionals & subjunctives',
      'Literary present',
      'Sophisticated ellipsis',
      'Complex hypotaxis',
      'Irony & understatement',
      'Lexical density',
      'Parallelism & periodic sentences',
      'Pragmatic implicature',
      'Discourse cohesion devices',
      'Stylistic inversion',
      'Archaic subjunctive',
      'Register hedging',
      'Syntactic ambiguity',
      'Pronoun reference (complex)',
      'Contrastive focus',
    ],
  },
};

Color _levelColor(String lvl) {
  if (lvl == 'A1' || lvl == 'A2') return const Color(0xFF4CAF87);
  if (lvl == 'B1' || lvl == 'B2') return AppTokens.gold;
  return AppTokens.orange;
}

// ─────────────────────────────────────────────────────────────────────────────
// Grammar focus model
// ─────────────────────────────────────────────────────────────────────────────

class _GrammarFocus {
  final String id;
  final String label;
  final String level;
  bool active;

  _GrammarFocus({
    required this.id,
    required this.label,
    required this.level,
    this.active = false,
  });
}

// ─────────────────────────────────────────────────────────────────────────────
// PhraseGeneratorScreen
// ─────────────────────────────────────────────────────────────────────────────

class PhraseGeneratorScreen extends StatefulWidget {
  final ValueChanged<String> onImport;
  const PhraseGeneratorScreen({super.key, required this.onImport});

  @override
  State<PhraseGeneratorScreen> createState() => _PhraseGeneratorScreenState();
}

class _PhraseGeneratorScreenState extends State<PhraseGeneratorScreen>
    with TickerProviderStateMixin {
  final _storyCtrl         = TextEditingController();
  final _lineCountCtrl     = TextEditingController(text: '5');
  final _customGrammarCtrl = TextEditingController();

String get _language =>
    AppConfig.learningLang == 'en' ? 'English' : 'German';

String _level = 'B1';

  List<_GrammarFocus> _grammarList = [];

  List<String>? _topicSuggestions;
  bool _loadingTopics = false;

  String _generatedText        = '';
  bool   _generating           = false;
  bool   _importedSuccessfully = false;

  late final AnimationController _pulseCtrl;
  late final Animation<double>   _pulseAnim;
  late final AnimationController _resultCtrl;
  late final Animation<double>   _resultAnim;
  late final AnimationController _topicsCtrl;
  late final Animation<double>   _topicsAnim;

  @override
  void initState() {
    super.initState();
    _rebuildGrammarList();

    _pulseCtrl = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _pulseAnim = Tween(begin: 0.5, end: 1.0).animate(
      CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut),
    );

    _resultCtrl = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 500),
    );
    _resultAnim = CurvedAnimation(parent: _resultCtrl, curve: Curves.easeOutCubic);

    _topicsCtrl = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 400),
    );
    _topicsAnim = CurvedAnimation(parent: _topicsCtrl, curve: Curves.easeOutCubic);
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _resultCtrl.dispose();
    _topicsCtrl.dispose();
    _storyCtrl.dispose();
    _lineCountCtrl.dispose();
    _customGrammarCtrl.dispose();
    super.dispose();
  }

  // ── Grammar helpers ───────────────────────────────────────────────────────

  void _rebuildGrammarList() {
    final prevActive = {for (final g in _grammarList) g.label: g.active};
    final customRules = _grammarList.where((g) => g.id.startsWith('custom_')).toList();
    final rules = _kGrammarData[_language]?[_level] ?? [];
    final newList = rules.map((rule) => _GrammarFocus(
      id: '${_language}_${_level}_$rule',
      label: rule,
      level: _level,
      active: prevActive[rule] ?? false,
    )).toList();
    _grammarList = [...newList, ...customRules];
  }

  // void _setLanguage(String lang) {
  //   setState(() {
  //     _language = lang;
  //     _topicSuggestions = null;
  //     _rebuildGrammarList();
  //   });
  // }

  void _setLevel(String level) {
    setState(() {
      _level = level;
      _topicSuggestions = null;
      _rebuildGrammarList();
    });
  }

  void _addCustomGrammar() {
    final label = _customGrammarCtrl.text.trim();
    if (label.isEmpty) return;
    setState(() {
      _grammarList.add(_GrammarFocus(
        id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
        label: label,
        level: _level,
        active: true,
      ));
      _customGrammarCtrl.clear();
    });
  }

  void _removeGrammar(_GrammarFocus g) =>
      setState(() => _grammarList.removeWhere((r) => r.id == g.id));

  List<String>? get _activeGrammar {
    final active = _grammarList.where((g) => g.active).map((g) => g.label).toList();
    return active.isEmpty ? null : active;
  }

  // ── AI Topic Generation ───────────────────────────────────────────────────

  Future<void> _generateTopics() async {
    setState(() {
      _loadingTopics    = true;
      _topicSuggestions = null;
    });
    _topicsCtrl.reset();

    try {
      final activeRules = _activeGrammar;
      final grammarHint = activeRules != null
          ? ' Topics should naturally use: ${activeRules.take(3).join(", ")}.'
          : '';

      final prompt =
          'Generate exactly 6 short, creative, varied story topics for a '
          '$_level $_language language learner.$grammarHint '
          'Each topic: 5-12 words, engaging, practical. '
          'Return ONLY a valid JSON array of 6 strings, no markdown, no explanation. '
          'Example: ["topic one","topic two","topic three","topic four","topic five","topic six"]';

      final raw     = await AiService.ask(prompt);
      final cleaned = raw.trim().replaceAll(RegExp(r'```json|```', multiLine: true), '').trim();
      final decoded = jsonDecode(cleaned) as List;
      final topics  = decoded.map((e) => e.toString()).toList();

      if (!mounted) return;
      setState(() => _topicSuggestions = topics);
      _topicsCtrl.forward();
    } catch (_) {
      if (mounted) {
        _snack('Could not generate topics — try again');
        setState(() => _topicSuggestions = null);
      }
    } finally {
      if (mounted) setState(() => _loadingTopics = false);
    }
  }

  void _pickTopic(String topic) => setState(() {
    _storyCtrl.text   = topic;
    _topicSuggestions = null;
  });

  // ── Phrase Generation ─────────────────────────────────────────────────────

  Future<void> _generate() async {
    if (_generating) return;
    final topic = _storyCtrl.text.trim();
    if (topic.isEmpty) {
      _snack('Please enter a topic first.');
      return;
    }

    final lineCount    = int.tryParse(_lineCountCtrl.text.trim()) ?? 5;
    final grammarFocus = _activeGrammar;

    setState(() {
      _generating           = true;
      _generatedText        = '';
      _importedSuccessfully = false;
    });
    _resultCtrl.reset();

    try {
      final result = await AiService.ask(
        _buildPrompt(
          language:     _language,
          level:        _level,
          topic:        topic,
          lineCount:    lineCount,
          grammarFocus: grammarFocus,
        ),
      );

      if (!mounted) return;
      setState(() => _generatedText = result.trim());
      _resultCtrl.forward();
    } catch (_) {
      if (mounted) _snack('Generation failed — try again');
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  /// Fixed: explicit numbered format + post-instruction guarantees exact count.
  String _buildPrompt({
    required String language,
    required String level,
    required String topic,
    required int lineCount,
    required List<String>? grammarFocus,
  }) {
    final buf = StringBuffer();

    buf.writeln(
      'You are an expert language-learning content generator. '
      'Write a natural, engaging practice text in $language at CEFR level $level.',
    );
    buf.writeln('Topic / story objective: "$topic".');

    if (grammarFocus != null) {
      buf.writeln(
        'The text MUST organically demonstrate these grammar structures '
        '(weave them in naturally, do NOT make it mechanical): '
        '${grammarFocus.join("; ")}.',
      );
    }

    buf.writeln(
      '\n⚠️ CRITICAL SENTENCE COUNT RULE — YOU MUST FOLLOW THIS EXACTLY:\n'
      '• The output must contain EXACTLY $lineCount sentence${lineCount == 1 ? "" : "s"}.\n'
      '• Count carefully before responding. If you have more or fewer, fix it.\n'
      '• A sentence ends with a period, exclamation mark, or question mark.\n'
      '• Do NOT number the sentences.\n'
      '• Do NOT include bullet points, line breaks between sentences, or any formatting.\n'
      '• Write the sentences as a continuous flowing paragraph.\n',
    );

    buf.writeln(
      'Output ONLY the practice text. '
      'No titles, labels, translations, explanations, or markdown. '
      'Just the $lineCount sentence${lineCount == 1 ? "" : "s"} as flowing prose.',
    );

    return buf.toString();
  }

  // ── Result actions ────────────────────────────────────────────────────────

  void _importToMain() {
    if (_generatedText.isEmpty) return;
    widget.onImport(_generatedText);
    setState(() => _importedSuccessfully = true);
    _snack('Imported to main text bar');
    Future.delayed(
      const Duration(milliseconds: 600),
      () { if (mounted) Navigator.pop(context); },
    );
  }

  Future<void> _saveToSaved() async {
    if (_generatedText.isEmpty) return;
    await SavedTextsService.save(_generatedText, label: 'AI - $_language $_level');
    _snack('Saved to Saved Texts');
  }

  void _copyToClipboard() {
    if (_generatedText.isEmpty) return;
    Clipboard.setData(ClipboardData(text: _generatedText));
    _snack('Copied to clipboard');
  }

  void _snack(String msg) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(msg),
      duration: const Duration(seconds: 2),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
  );

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: _buildAppBar(),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 48),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // _buildLanguageSection(),
              const SizedBox(height: 14),
              _buildLevelSection(),
              const SizedBox(height: 14),
              _buildTopicSection(),
              const SizedBox(height: 14),
              _buildGrammarSection(),
              const SizedBox(height: 14),
              _buildSentenceCountSection(),
              const SizedBox(height: 24),
              _buildGenerateButton(),
              const SizedBox(height: 20),
              if (_generatedText.isNotEmpty) _buildResultCard(),
            ],
          ),
        ),
      ),
    );
  }

  AppBar _buildAppBar() => AppBar(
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
          width: 34, height: 34,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppTokens.teal, Color(0xFF00C8A0)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(10),
            boxShadow: [BoxShadow(
              color: AppTokens.teal.withOpacity(0.3),
              blurRadius: 10, offset: const Offset(0, 3),
            )],
          ),
          child: const Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 17),
        ),
        const SizedBox(width: 10),
        const Flexible(
          child: Text('AI Phrase Generator',
            style: TextStyle(color: AppTokens.textPrimary,
                fontSize: 16, fontWeight: FontWeight.w700),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    ),
  );

  // ── Language ──────────────────────────────────────────────────────────────

  // Widget _buildLanguageSection() => _SectionCard(
  //   icon: Icons.language_rounded,
  //   iconColor: AppTokens.accent,
  //   title: 'Language',
  //   child: Row(
  //     children: ['German', 'English'].map((lang) {
  //       final sel = _language == lang;
  //       final isLast = lang == 'English';
  //       return Expanded(
  //         child: GestureDetector(
  //           onTap: () => _setLanguage(lang),
  //           child: AnimatedContainer(
  //             duration: const Duration(milliseconds: 180),
  //             margin: EdgeInsets.only(right: isLast ? 0 : 8),
  //             padding: const EdgeInsets.symmetric(vertical: 11),
  //             decoration: BoxDecoration(
  //               color: sel ? AppTokens.accent.withOpacity(0.15) : AppTokens.bgElevated,
  //               borderRadius: BorderRadius.circular(AppTokens.radiusMd),
  //               border: Border.all(
  //                 color: sel ? AppTokens.accent.withOpacity(0.5) : AppTokens.border,
  //                 width: sel ? 1.5 : 1,
  //               ),
  //             ),
  //             child: Center(
  //               child: Text(lang,
  //                 style: TextStyle(
  //                   fontSize: 14,
  //                   fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
  //                   color: sel ? AppTokens.accent : AppTokens.textSecondary,
  //                 ),
  //               ),
  //             ),
  //           ),
  //         ),
        // );
      // }).toList(),
    // ),
  // );

  // ── CEFR Level ────────────────────────────────────────────────────────────

  Widget _buildLevelSection() => _SectionCard(
    icon: Icons.bar_chart_rounded,
    iconColor: AppTokens.teal,
    title: 'CEFR Level',
    child: Row(
      children: ['A1', 'A2', 'B1', 'B2', 'C1', 'C2'].map((lvl) {
        final sel = _level == lvl;
        final lc  = _levelColor(lvl);
        // last item has no right margin
        final isLast = lvl == 'C2';
        return Expanded(
          child: GestureDetector(
            onTap: () => _setLevel(lvl),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              margin: EdgeInsets.only(right: isLast ? 0 : 5),
              height: 42,
              decoration: BoxDecoration(
                color: sel ? lc.withOpacity(0.18) : AppTokens.bgElevated,
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                border: Border.all(
                  color: sel ? lc.withOpacity(0.6) : AppTokens.border,
                  width: sel ? 1.5 : 1,
                ),
              ),
              child: Center(
                child: Text(lvl,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: sel ? FontWeight.w800 : FontWeight.w500,
                    color: sel ? lc : AppTokens.textMuted,
                  ),
                ),
              ),
            ),
          ),
        );
      }).toList(),
    ),
  );

  // ── Topic ─────────────────────────────────────────────────────────────────

  Widget _buildTopicSection() => _SectionCard(
    icon: Icons.auto_stories_rounded,
    iconColor: AppTokens.gold,
    title: 'Topic / Story Objective',
    subtitle: 'Describe the theme, or tap ✦ for AI topic ideas.',
    child: Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _AppTextArea(
                controller: _storyCtrl,
                hintText: 'e.g. "A job interview at a tech company"',
                minLines: 3,
                maxLines: 6,
              ),
            ),
            const SizedBox(width: 8),
            _SparkleButton(loading: _loadingTopics, onTap: _generateTopics),
          ],
        ),
        if (_topicSuggestions != null) ...[
          const SizedBox(height: 12),
          FadeTransition(
            opacity: _topicsAnim,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, -0.05), end: Offset.zero,
              ).animate(_topicsAnim),
              child: _TopicSuggestions(
                topics: _topicSuggestions!,
                onPick: _pickTopic,
                onClose: () => setState(() => _topicSuggestions = null),
                onRegenerate: _generateTopics,
              ),
            ),
          ),
        ],
      ],
    ),
  );

  // ── Grammar Focus ─────────────────────────────────────────────────────────

  Widget _buildGrammarSection() {
    final active = _activeGrammar;
    final subtitle = active == null
        ? 'None selected — AI chooses freely.'
        : '${active.length} rule${active.length == 1 ? "" : "s"} active';

    return _SectionCard(
      icon: Icons.rule_rounded,
      iconColor: AppTokens.orange,
      title: 'Grammar Focus',
      subtitle: subtitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Quick actions
          Row(
            children: [
              _TinyBtn(label: 'Select all',
                  onTap: () => setState(() { for (final g in _grammarList) g.active = true; })),
              const SizedBox(width: 8),
              _TinyBtn(label: 'Clear all',
                  onTap: () => setState(() { for (final g in _grammarList) g.active = false; })),
              const Spacer(),
              // Level badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _levelColor(_level).withOpacity(0.15),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: _levelColor(_level).withOpacity(0.35)),
                ),
                child: Text(_level,
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800,
                      color: _levelColor(_level), letterSpacing: 0.5)),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // ── Chips: use LayoutBuilder to constrain width safely ──────────
          // Each chip is constrained so text never overflows on narrow screens.
          LayoutBuilder(
            builder: (context, constraints) {
              // Target: ~2 chips per row min, fill space naturally
              const chipHPad = 10.0;
              const chipVPad = 5.0;
              const chipSpacing = 6.0;
              const iconWidth = 15.0;
              const closeIconWidth = 18.0;
              const checkIconWidth = 15.0;

              return Wrap(
                spacing: chipSpacing,
                runSpacing: chipSpacing,
                children: _grammarList.map((g) {
                  final isCustom = g.id.startsWith('custom_');
                  // Calculate max width: fit ~2.3 chips in available space
                  final maxW = (constraints.maxWidth - chipSpacing) / 2.2;
                  return ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxW),
                    child: _GrammarChip(
                      label: g.label,
                      active: g.active,
                      levelColor: _levelColor(g.level),
                      isCustom: isCustom,
                      onToggle: () => setState(() => g.active = !g.active),
                      onDelete: isCustom ? () => _removeGrammar(g) : null,
                    ),
                  );
                }).toList(),
              );
            },
          ),

          const SizedBox(height: 12),
          // Add custom rule
          Row(
            children: [
              Expanded(
                child: _CompactInput(
                  controller: _customGrammarCtrl,
                  hint: 'Add custom grammar rule…',
                  onSubmitted: (_) => _addCustomGrammar(),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: _addCustomGrammar,
                child: Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: AppTokens.orange.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    border: Border.all(color: AppTokens.orange.withOpacity(0.3)),
                  ),
                  child: const Icon(Icons.add_rounded, color: AppTokens.orange, size: 18),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Sentence count ────────────────────────────────────────────────────────

  Widget _buildSentenceCountSection() => _SectionCard(
    icon: Icons.format_list_numbered_rounded,
    iconColor: AppTokens.blue,
    title: 'Number of Sentences',
    child: Row(
      children: [
        const Expanded(
          child: Text('How many sentences should the AI generate?',
            style: TextStyle(fontSize: 13, color: AppTokens.textSecondary, height: 1.4)),
        ),
        const SizedBox(width: 12),
        _StepperInput(controller: _lineCountCtrl),
      ],
    ),
  );

  // ── Generate button ───────────────────────────────────────────────────────

  Widget _buildGenerateButton() => SizedBox(
    width: double.infinity, height: 52,
    child: AnimatedBuilder(
      animation: _pulseAnim,
      builder: (context, _) => ElevatedButton.icon(
        onPressed: _generating ? null : _generate,
        icon: _generating
            ? const SizedBox(width: 18, height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : const Icon(Icons.auto_awesome_rounded, size: 19),
        label: Text(
          _generating ? 'Generating…' : 'Generate Phrase',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTokens.teal,
          foregroundColor: Colors.white,
          elevation: _generating ? 0 : 6,
          shadowColor: AppTokens.teal.withOpacity(_generating ? 0 : _pulseAnim.value * 0.45),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          ),
        ),
      ),
    ),
  );

  // ── Result card ───────────────────────────────────────────────────────────

  Widget _buildResultCard() => FadeTransition(
    opacity: _resultAnim,
    child: SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0, 0.06), end: Offset.zero,
      ).animate(_resultAnim),
      child: _ResultCard(
        text: _generatedText,
        importedSuccessfully: _importedSuccessfully,
        onRegenerate: _generate,
        onImport: _importToMain,
        onSave: _saveToSaved,
        onCopy: _copyToClipboard,
      ),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Stepper input (replaces bare text field for sentence count)
// ─────────────────────────────────────────────────────────────────────────────

class _StepperInput extends StatefulWidget {
  const _StepperInput({required this.controller});
  final TextEditingController controller;

  @override
  State<_StepperInput> createState() => _StepperInputState();
}

class _StepperInputState extends State<_StepperInput> {
  int get _value => int.tryParse(widget.controller.text) ?? 5;

  void _change(int delta) {
    final next = (_value + delta).clamp(1, 20);
    setState(() => widget.controller.text = '$next');
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: AppTokens.bgElevated,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppTokens.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Minus
          _StepBtn(icon: Icons.remove_rounded, onTap: () => _change(-1)),
          // Divider
          Container(width: 1, height: 24, color: AppTokens.border),
          // Value
          SizedBox(
            width: 52,
            child: TextField(
              controller: widget.controller,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTokens.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
              decoration: const InputDecoration(
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                isCollapsed: true,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          // Divider
          Container(width: 1, height: 24, color: AppTokens.border),
          // Plus
          _StepBtn(icon: Icons.add_rounded, onTap: () => _change(1)),
        ],
      ),
    );
  }
}

class _StepBtn extends StatelessWidget {
  const _StepBtn({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: SizedBox(
      width: 44, height: 44,
      child: Icon(icon, color: AppTokens.teal, size: 18),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Sparkle button
// ─────────────────────────────────────────────────────────────────────────────

class _SparkleButton extends StatelessWidget {
  const _SparkleButton({required this.loading, required this.onTap});
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: loading ? null : onTap,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: 44, height: 44,
      decoration: BoxDecoration(
        color: AppTokens.gold.withOpacity(loading ? 0.06 : 0.13),
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: AppTokens.gold.withOpacity(loading ? 0.2 : 0.4)),
      ),
      child: loading
          ? const Center(
              child: SizedBox(width: 16, height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: AppTokens.gold)),
            )
          : const Icon(Icons.auto_awesome_rounded, color: AppTokens.gold, size: 18),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Topic suggestions widget
// ─────────────────────────────────────────────────────────────────────────────

class _TopicSuggestions extends StatelessWidget {
  const _TopicSuggestions({
    required this.topics,
    required this.onPick,
    required this.onClose,
    required this.onRegenerate,
  });
  final List<String> topics;
  final ValueChanged<String> onPick;
  final VoidCallback onClose;
  final VoidCallback onRegenerate;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          const Text('AI TOPIC IDEAS',
            style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700,
                color: AppTokens.gold, letterSpacing: 1.2)),
          const Spacer(),
          GestureDetector(
            onTap: onClose,
            child: const Icon(Icons.close_rounded, size: 14, color: AppTokens.textMuted),
          ),
        ],
      ),
      const SizedBox(height: 8),
      ...topics.map((t) => GestureDetector(
        onTap: () => onPick(t),
        child: Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: AppTokens.gold.withOpacity(0.07),
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            border: Border.all(color: AppTokens.gold.withOpacity(0.22)),
          ),
          child: Row(
            children: [
              const Icon(Icons.lightbulb_outline_rounded, size: 13, color: AppTokens.gold),
              const SizedBox(width: 8),
              Expanded(
                child: Text(t,
                  style: const TextStyle(fontSize: 13, color: AppTokens.textPrimary, height: 1.4)),
              ),
              const Icon(Icons.north_west_rounded, size: 12, color: AppTokens.gold),
            ],
          ),
        ),
      )),
      GestureDetector(
        onTap: onRegenerate,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.refresh_rounded, size: 13, color: AppTokens.gold.withOpacity(0.7)),
              const SizedBox(width: 5),
              Text('Regenerate ideas',
                style: TextStyle(fontSize: 12, color: AppTokens.gold.withOpacity(0.7),
                    fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    ],
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Result Card
// ─────────────────────────────────────────────────────────────────────────────

class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.text,
    required this.importedSuccessfully,
    required this.onRegenerate,
    required this.onImport,
    required this.onSave,
    required this.onCopy,
  });

  final String text;
  final bool importedSuccessfully;
  final VoidCallback onRegenerate;
  final VoidCallback onImport;
  final VoidCallback onSave;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: AppTokens.bgCard,
      borderRadius: BorderRadius.circular(AppTokens.radiusLg),
      border: Border.all(color: AppTokens.teal.withOpacity(0.4), width: 1.5),
      boxShadow: [BoxShadow(
        color: AppTokens.teal.withOpacity(0.10),
        blurRadius: 20, offset: const Offset(0, 5),
      )],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 0),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: AppTokens.teal.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: const Icon(Icons.auto_awesome_rounded, color: AppTokens.teal, size: 13),
              ),
              const SizedBox(width: 8),
              const Text('GENERATED PHRASE',
                style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700,
                    color: AppTokens.teal, letterSpacing: 1.2)),
              const Spacer(),
              _SmallIconBtn(icon: Icons.copy_rounded, color: AppTokens.textSecondary,
                  tooltip: 'Copy', onTap: onCopy),
              _SmallIconBtn(icon: Icons.refresh_rounded, color: AppTokens.textSecondary,
                  tooltip: 'Regenerate', onTap: onRegenerate),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
          child: SelectableText(text,
            style: const TextStyle(color: AppTokens.textPrimary, fontSize: 15, height: 1.75)),
        ),
        Container(height: 1, color: AppTokens.border),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Row(
            children: [
              Expanded(child: _ActionBtn(
                  icon: Icons.star_outline_rounded, label: 'Save',
                  color: AppTokens.gold, onTap: onSave)),
              const SizedBox(width: 10),
              Expanded(flex: 2, child: _ActionBtn(
                icon: importedSuccessfully
                    ? Icons.check_circle_rounded : Icons.input_rounded,
                label: importedSuccessfully ? 'Imported!' : 'Import to Main',
                color: importedSuccessfully ? AppTokens.teal : AppTokens.accent,
                filled: true, onTap: onImport,
              )),
            ],
          ),
        ),
      ],
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Grammar Chip — overflow-safe with ellipsis
// ─────────────────────────────────────────────────────────────────────────────

class _GrammarChip extends StatelessWidget {
  const _GrammarChip({
    required this.label,
    required this.active,
    required this.levelColor,
    required this.isCustom,
    required this.onToggle,
    this.onDelete,
  });

  final String label;
  final bool active;
  final Color levelColor;
  final bool isCustom;
  final VoidCallback onToggle;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onToggle,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: EdgeInsets.fromLTRB(8, 5, onDelete != null ? 3 : 8, 5),
      decoration: BoxDecoration(
        color: active ? levelColor.withOpacity(0.14) : AppTokens.bgElevated,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: active ? levelColor.withOpacity(0.45) : AppTokens.border,
          width: active ? 1.5 : 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (active)
            Padding(
              padding: const EdgeInsets.only(right: 3),
              child: Icon(Icons.check_rounded, size: 10, color: levelColor),
            ),
          // Flexible so text truncates instead of overflowing
          Flexible(
            child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                color: active ? levelColor : AppTokens.textMuted,
              ),
            ),
          ),
          if (onDelete != null)
            GestureDetector(
              onTap: onDelete,
              child: Padding(
                padding: const EdgeInsets.only(left: 3),
                child: Icon(Icons.close_rounded, size: 11, color: levelColor.withOpacity(0.7)),
              ),
            ),
        ],
      ),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Section Card
// ─────────────────────────────────────────────────────────────────────────────

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.child,
    this.subtitle,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: AppTokens.bgCard,
      borderRadius: BorderRadius.circular(AppTokens.radiusLg),
      border: Border.all(color: AppTokens.border),
    ),
    padding: const EdgeInsets.fromLTRB(14, 13, 14, 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: iconColor.withOpacity(0.1),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Icon(icon, color: iconColor, size: 14),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(title,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                    color: AppTokens.textPrimary),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 5),
          Text(subtitle!,
            style: const TextStyle(fontSize: 11, color: AppTokens.textSecondary, height: 1.4)),
        ],
        const SizedBox(height: 12),
        child,
      ],
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Small reusable widgets
// ─────────────────────────────────────────────────────────────────────────────

class _AppTextArea extends StatelessWidget {
  const _AppTextArea({
    required this.controller, required this.hintText,
    this.minLines = 2, this.maxLines = 5,
  });
  final TextEditingController controller;
  final String hintText;
  final int minLines;
  final int maxLines;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: AppTokens.bgElevated,
      borderRadius: BorderRadius.circular(AppTokens.radiusSm),
      border: Border.all(color: AppTokens.border),
    ),
    child: TextField(
      controller: controller, minLines: minLines, maxLines: maxLines,
      style: const TextStyle(color: AppTokens.textPrimary, fontSize: 14, height: 1.55),
      decoration: InputDecoration(
        contentPadding: const EdgeInsets.all(12),
        border: InputBorder.none,
        hintText: hintText,
        hintStyle: const TextStyle(color: AppTokens.textMuted, fontSize: 13),
      ),
    ),
  );
}

class _CompactInput extends StatelessWidget {
  const _CompactInput({
    required this.controller, required this.hint,
    this.keyboardType, this.inputFormatters, this.onSubmitted,
  });
  final TextEditingController controller;
  final String hint;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) => Container(
    height: 38,
    decoration: BoxDecoration(
      color: AppTokens.bgElevated,
      borderRadius: BorderRadius.circular(AppTokens.radiusSm),
      border: Border.all(color: AppTokens.border),
    ),
    child: TextField(
      controller: controller,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      onSubmitted: onSubmitted,
      textAlign: keyboardType == TextInputType.number ? TextAlign.center : TextAlign.start,
      style: const TextStyle(color: AppTokens.textPrimary,
          fontSize: 13, fontWeight: FontWeight.w500),
      decoration: InputDecoration(
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        border: InputBorder.none,
        hintText: hint,
        hintStyle: const TextStyle(color: AppTokens.textMuted, fontSize: 13),
      ),
    ),
  );
}

class _SmallIconBtn extends StatelessWidget {
  const _SmallIconBtn({
    required this.icon, required this.color,
    required this.tooltip, required this.onTap,
  });
  final IconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: IconButton(
      icon: Icon(icon, color: color, size: 17),
      onPressed: onTap, splashRadius: 16,
      padding: const EdgeInsets.all(6),
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
    ),
  );
}

class _ActionBtn extends StatelessWidget {
  const _ActionBtn({
    required this.icon, required this.label,
    required this.color, required this.onTap, this.filled = false,
  });
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        color: filled ? color.withOpacity(0.15) : AppTokens.bgElevated,
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(
          color: filled ? color.withOpacity(0.4) : AppTokens.border,
          width: filled ? 1.5 : 1,
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: color, size: 14),
          const SizedBox(width: 5),
          Flexible(
            child: Text(label,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    ),
  );
}

class _TinyBtn extends StatelessWidget {
  const _TinyBtn({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: AppTokens.bgElevated,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTokens.border),
      ),
      child: Text(label,
        style: const TextStyle(fontSize: 11, color: AppTokens.textSecondary,
            fontWeight: FontWeight.w600)),
    ),
  );
}