import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:ramotrainer/main.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Grammar data — per language, per CEFR level
// Each level contains ONLY new structures introduced at that level.
// The AI prompt will include all levels up to and including the selected one.
// ─────────────────────────────────────────────────────────────────────────────

const Map<String, Map<String, List<String>>> _kGrammarData = {
  'German': {
    'A1': [
      'Sein & haben (present)',
      'Regular verb conjugation',
      'Definite & indefinite articles (der/die/das)',
      'Nominative case',
      'Accusative case (basic)',
      'Personal pronouns (ich/du/er/sie)',
      'Negation with nicht & kein',
      'W-questions (was, wer, wo, wann)',
      'Ja/Nein questions',
      'Plural forms (basic)',
      'Separable verbs (basic: aufmachen)',
      'Modal: koennen & muessen',
      'Imperative (informal)',
      'Possessive articles (mein/dein)',
      'Numbers & time expressions',
    ],
    'A2': [
      'Dative case',
      'Prepositions with accusative (durch, fuer, gegen)',
      'Prepositions with dative (mit, aus, bei, nach)',
      'Two-way prepositions (an, auf, in)',
      'Perfect tense (Perfekt) with haben & sein',
      'Simple past of sein & haben (war/hatte)',
      'Reflexive verbs',
      'Comparative & superlative',
      'Coordinating conjunctions (und, aber, oder, denn)',
      'Modal verbs full set (wollen, sollen, duerfen)',
      'Subordinating conjunction: weil, dass, wenn',
      'Word order: verb-second rule',
      'Genitive case (basic)',
      'Demonstrative pronouns (dieser/diese/dieses)',
      'Imperative (formal: Sie)',
    ],
    'B1': [
      'Simple past (Praeteritum) - regular & irregular',
      'Pluperfect (Plusquamperfekt)',
      'Future tense (Futur I with werden)',
      'Passive voice (Praesens Passiv)',
      'Infinitive constructions with zu',
      'Relative clauses (nominative & accusative)',
      'Indirect speech (Konjunktiv I basic)',
      'Subordinating conjunctions: obwohl, waehrend, bevor, nachdem',
      'Two-way prepositions (movement vs. location)',
      'Adjective declension (all cases)',
      'Genitive case (full)',
      'Temporal adverbs & connectors',
      'Nominalisations (das Lesen, das Kochen)',
      'Da- and wo-compounds (damit, worueber)',
      'Negation nuances (gar nicht, ueberhaupt nicht)',
    ],
    'B2': [
      'Konjunktiv II (wuerden + infinitive)',
      'Konjunktiv II of modal verbs',
      'Passive with modal verbs',
      'Passive voice (Praeteritum & Perfekt)',
      'Extended participial phrases',
      'Relative clauses with genitive & dative',
      'Indirect speech (Konjunktiv I full)',
      'Infinitive clauses (um...zu, ohne...zu, anstatt...zu)',
      'Double infinitive constructions',
      'Verb + preposition collocations',
      'Adjective as noun (das Schoene)',
      'Concessive conjunctions (obgleich, wenngleich)',
      'Causal & consecutive connectors (deshalb, sodass)',
      'Focus particles (sogar, zwar...aber)',
      'Complex sentence connectors (einerseits...andererseits)',
    ],
    'C1': [
      'Konjunktiv II (past: haette/waere + Partizip II)',
      'Advanced passive constructions (sein-Passiv)',
      'Attribute participial clauses',
      'Subjunctive in formal/academic writing',
      'Nominalisations in complex noun phrases',
      'Modal particles (doch, ja, halt, eben, eigentlich)',
      'Advanced relative clauses (was, wer as relative)',
      'Complex subordinate clause chains',
      'Reported speech in press & academic style',
      'Rhetorical structures (chiasmus, parallelism)',
      'Abstract noun collocations',
      'Functional passive alternatives (lassen + sich)',
      'Prepositional adverbs in formal text',
      'Register shifts (formal vs. colloquial)',
      'Nuanced negation & restriction (kaum, lediglich)',
    ],
    'C2': [
      'Full Konjunktiv I/II mastery in all tenses',
      'Highly complex participial constructions',
      'Literary & archaic tenses (narrative Praeteritum)',
      'Intricate modal particle combinations',
      'Irony and implicature in syntax',
      'Ellipsis & pro-drop in formal prose',
      'Stylistic inversion for emphasis',
      'Complex appositive noun phrases',
      'Hypotactic sentence architecture',
      'Academic hedging language',
      'Idiomatic & figurative structures',
      'Contrastive focus constructions',
      'Pragmatic connectors (gleichwohl, indes, nichtsdestotrotz)',
      'Nominalisation chains (die Nichtbeachtung der Regelung)',
      'Discourse organisation markers',
    ],
  },
  'English': {
    'A1': [
      'Present Simple (I am, I have)',
      'Indefinite & definite articles (a/an/the)',
      'Personal pronouns (I/you/he/she/it/we/they)',
      'Possessive adjectives (my/your/his/her)',
      'There is / There are',
      'This/that/these/those',
      'Prepositions of place (in, on, at, under)',
      'Basic question forms (What is? Where is?)',
      'Yes/No questions with to be',
      'Negation with do not / is not',
      'Plural nouns (regular)',
      'Imperatives (Open the door)',
      'Cardinal numbers & time',
      'Common adjectives (big, small, good)',
      'Simple conjunctions (and, but, or)',
    ],
    'A2': [
      'Present Continuous (I am eating)',
      'Past Simple - regular & irregular verbs',
      'Future with going to',
      'Future with will (predictions)',
      'Comparative adjectives (bigger, more interesting)',
      'Superlative adjectives (the biggest)',
      'Countable & uncountable nouns',
      'Some / any / much / many / a lot of',
      'Prepositions of time (in, on, at)',
      'Modal verbs: can / cannot / could / should',
      'Adverbs of frequency (always, usually, never)',
      'Object pronouns (me/you/him/her/us/them)',
      'Past Continuous (I was reading)',
      'Connectors: because, so, although',
      'Question words (How often? How long?)',
    ],
    'B1': [
      'Present Perfect Simple (I have visited)',
      'Present Perfect vs. Past Simple',
      'Present Perfect Continuous (I have been working)',
      'Past Perfect (I had finished)',
      'First Conditional (If I study, I will pass)',
      'Second Conditional (If I had money, I would travel)',
      'Passive Voice (Present & Past)',
      'Reported Speech (statements & questions)',
      'Relative Clauses (who/which/that)',
      'Modal verbs: must/must not/have to/do not have to',
      'Gerund vs. Infinitive',
      'Adverbial clauses (when, while, before, after)',
      'Quantifiers (each, every, both, neither)',
      'Linking words (however, therefore, moreover)',
      'Question tags (You are coming, are not you?)',
    ],
    'B2': [
      'Past Perfect Continuous',
      'Third Conditional (If I had known, I would have gone)',
      'Mixed Conditionals',
      'Passive - all tenses',
      'Causative passive (have/get something done)',
      'Wish & If only (regrets & wishes)',
      'Inversion for emphasis (Never have I seen)',
      'Cleft sentences (It was John who called)',
      'Reporting verbs (suggest, advise, insist)',
      'Noun clauses (I wonder whether)',
      'Non-defining relative clauses',
      'Advanced modal verbs (must have, cannot have)',
      'Participle clauses (Having finished)',
      'Discourse markers (nevertheless, in contrast)',
      'Hedging language (tend to, seem to, appear to)',
    ],
    'C1': [
      'Advanced inversion (Not until, Rarely)',
      'Subjunctive (formal: I suggest that he be)',
      'Complex passive constructions',
      'Nominalisation (the introduction of / a reduction in)',
      'Advanced reported speech (nuanced reporting verbs)',
      'Mixed and inverted conditionals',
      'Ellipsis & substitution (I think so / I hope not)',
      'Advanced participle clauses (reduced relative)',
      'Appositives & comment clauses (which is surprising)',
      'Register & style shifts (formal vs. informal)',
      'Concessive clauses (much as, even though, despite)',
      'Complex prepositional phrases (in the event of)',
      'Stance adverbs (surprisingly, admittedly, arguably)',
      'Fronting for emphasis (What I find interesting is)',
      'Idiomatic collocations & phrasal verbs in context',
    ],
    'C2': [
      'Full mastery of all conditionals & subjunctives',
      'Literary present & narrative distancing',
      'Sophisticated ellipsis & anaphora',
      'Complex hypotaxis (multi-clause nesting)',
      'Irony, understatement & rhetorical questions',
      'Lexical density & nominalisation in academic prose',
      'Parallelism & periodic sentences',
      'Pragmatic implicature in syntax',
      'Advanced discourse cohesion devices',
      'Stylistic inversion & chiasmus',
      'Archaic / formal subjunctive (were to, should)',
      'Register-perfect hedging and boosters',
      'Syntactic ambiguity for stylistic effect',
      'Pronoun reference in complex texts',
      'Contrastive focus (It is X, not Y, that)',
    ],
  },
};

// Returns all grammar rules from A1 up to and including [level]
List<String> _cumulativeGrammar(String language, String level) {
  const order = ['A1', 'A2', 'B1', 'B2', 'C1', 'C2'];
  final maxIndex = order.indexOf(level);
  final result = <String>[];
  for (var i = 0; i <= maxIndex; i++) {
    result.addAll(_kGrammarData[language]?[order[i]] ?? []);
  }
  return result;
}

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
  // ── State ─────────────────────────────────────────────────────────────────
  final _storyCtrl         = TextEditingController();
  final _lineCountCtrl     = TextEditingController(text: '5');
  final _customGrammarCtrl = TextEditingController();

  String _language = 'German';
  String _level    = 'B1';

  // Only the selected level's rules (+ custom)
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

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _rebuildGrammarList();

    _pulseCtrl = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
    _pulseAnim = Tween(begin: 0.6, end: 1.0).animate(
      CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut),
    );

    _resultCtrl = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 500),
    );
    _resultAnim = CurvedAnimation(
      parent: _resultCtrl, curve: Curves.easeOutCubic,
    );

    _topicsCtrl = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 400),
    );
    _topicsAnim = CurvedAnimation(
      parent: _topicsCtrl, curve: Curves.easeOutCubic,
    );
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

  /// Rebuilds grammar list showing ONLY the currently selected level's rules.
  /// Custom rules are preserved across rebuilds.
  void _rebuildGrammarList() {
    final prevActive = {
      for (final g in _grammarList) g.label: g.active,
    };

    // Keep existing custom rules
    final customRules = _grammarList.where((g) => g.id.startsWith('custom_')).toList();

    final rules = _kGrammarData[_language]?[_level] ?? [];
    final newList = rules.map((rule) {
      final wasActive = prevActive[rule];
      return _GrammarFocus(
        id: '${_language}_${_level}_$rule',
        label: rule,
        level: _level,
        // Default: activate all rules of the selected level
        active: wasActive ?? true,
      );
    }).toList();

    _grammarList = [...newList, ...customRules];
  }

  void _setLanguage(String lang) {
    setState(() {
      _language = lang;
      _topicSuggestions = null;
      _rebuildGrammarList();
    });
  }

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
    final active = _grammarList
        .where((g) => g.active)
        .map((g) => g.label)
        .toList();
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
          ? ' The topics should naturally lend themselves to using: ${activeRules.take(4).join(", ")}.'
          : '';

      final prompt =
          'Generate exactly 6 short, creative, varied story topics or scenarios '
          'for a $_level level $_language language learner.$grammarHint '
          'Each topic should be 5-12 words, engaging, and practical. '
          'Return ONLY a valid JSON array of 6 strings, nothing else. '
          'Example: ["topic one", "topic two", "topic three", "topic four", "topic five", "topic six"]';

      final raw     = await AiService.ask(prompt);
      final cleaned = raw
          .trim()
          .replaceAll(RegExp(r'```json|```', multiLine: true), '')
          .trim();
      final decoded = jsonDecode(cleaned) as List;
      final topics  = decoded.map((e) => e.toString()).toList();

      if (!mounted) return;
      setState(() => _topicSuggestions = topics);
      _topicsCtrl.forward();
    } catch (_) {
      if (mounted) {
        _snack('Could not generate topics - try again');
        setState(() => _topicSuggestions = null);
      }
    } finally {
      if (mounted) setState(() => _loadingTopics = false);
    }
  }

  void _pickTopic(String topic) {
    setState(() {
      _storyCtrl.text   = topic;
      _topicSuggestions = null;
    });
  }

  // ── Phrase Generation ─────────────────────────────────────────────────────

  Future<void> _generate() async {
    if (_generating) return;
    final topic = _storyCtrl.text.trim();
    if (topic.isEmpty) {
      _snack('Please enter a topic or tap the sparkle button to get AI ideas.');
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
      final result = await AiService.ask(_buildPrompt(
        language:     _language,
        level:        _level,
        topic:        topic,
        lineCount:    lineCount,
        grammarFocus: grammarFocus,
      ));

      if (!mounted) return;
      setState(() => _generatedText = result.trim());
      _resultCtrl.forward();
    } catch (_) {
      if (mounted) _snack('Generation failed - try again');
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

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
    buf.writeln('Topic / story objective: $topic.');
    if (grammarFocus != null) {
      buf.writeln(
        'The text MUST organically demonstrate these grammar structures '
        '(do not make it mechanical - weave them in naturally): '
        '${grammarFocus.join("; ")}.',
      );
    }
    buf.writeln(
      'The text must contain exactly $lineCount '
      'sentence${lineCount == 1 ? "" : "s"}.',
    );
    buf.writeln(
      'Output ONLY the practice text. No titles, labels, translations, '
      'explanations, or markdown. Just the sentences.',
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
    await SavedTextsService.save(
      _generatedText,
      label: 'AI - $_language $_level',
    );
    _snack('Saved to Saved Texts');
  }

  void _copyToClipboard() {
    if (_generatedText.isEmpty) return;
    Clipboard.setData(ClipboardData(text: _generatedText));
    _snack('Copied to clipboard');
  }

  void _snack(String msg) => ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
      );

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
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
                  color: AppTokens.teal.withOpacity(0.35),
                  blurRadius: 12, offset: const Offset(0, 4),
                )],
              ),
              child: const Icon(Icons.auto_awesome_rounded,
                  color: Colors.white, size: 18),
            ),
            const SizedBox(width: 10),
            const Text(
              'AI Phrase Generator',
              style: TextStyle(color: AppTokens.textPrimary,
                  fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [

              // ── Language ──────────────────────────────────────────────
              _SectionCard(
                icon: Icons.language_rounded,
                iconColor: AppTokens.accent,
                title: 'Language',
                child: Row(
                  children: ['German', 'English'].map((lang) {
                    final sel = _language == lang;
                    return GestureDetector(
                      onTap: () => _setLanguage(lang),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        margin: const EdgeInsets.only(right: 10),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 28, vertical: 11),
                        decoration: BoxDecoration(
                          color: sel
                              ? AppTokens.accent.withOpacity(0.15)
                              : AppTokens.bgElevated,
                          borderRadius:
                              BorderRadius.circular(AppTokens.radiusMd),
                          border: Border.all(
                            color: sel
                                ? AppTokens.accent.withOpacity(0.5)
                                : AppTokens.border,
                            width: sel ? 1.5 : 1,
                          ),
                        ),
                        child: Text(lang,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight:
                                sel ? FontWeight.w700 : FontWeight.w500,
                            color: sel
                                ? AppTokens.accent
                                : AppTokens.textSecondary,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 16),

              // ── CEFR Level ────────────────────────────────────────────
              _SectionCard(
                icon: Icons.bar_chart_rounded,
                iconColor: AppTokens.teal,
                title: 'CEFR Level',
                child: Row(
                  children: ['A1', 'A2', 'B1', 'B2', 'C1', 'C2']
                      .map((lvl) {
                    final sel = _level == lvl;
                    final lc = _levelColor(lvl);
                    return Expanded(
                      child: GestureDetector(
                        onTap: () => _setLevel(lvl),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          margin: const EdgeInsets.only(right: 6),
                          height: 44,
                          decoration: BoxDecoration(
                            color: sel
                                ? lc.withOpacity(0.18)
                                : AppTokens.bgElevated,
                            borderRadius:
                                BorderRadius.circular(AppTokens.radiusSm),
                            border: Border.all(
                              color: sel
                                  ? lc.withOpacity(0.6)
                                  : AppTokens.border,
                              width: sel ? 1.5 : 1,
                            ),
                          ),
                          child: Center(
                            child: Text(lvl,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: sel
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                                color: sel ? lc : AppTokens.textMuted,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 16),

              // ── Topic ─────────────────────────────────────────────────
              _SectionCard(
                icon: Icons.auto_stories_rounded,
                iconColor: AppTokens.gold,
                title: 'Topic / Story Objective',
                subtitle:
                    'Describe the theme, or tap the sparkle button to get AI topic ideas.',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _AppTextArea(
                            controller: _storyCtrl,
                            hintText:
                                'e.g. "A job interview at a tech company"',
                            minLines: 3,
                            maxLines: 6,
                          ),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: _loadingTopics ? null : _generateTopics,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            width: 44, height: 44,
                            decoration: BoxDecoration(
                              color: AppTokens.gold.withOpacity(
                                  _loadingTopics ? 0.06 : 0.13),
                              borderRadius: BorderRadius.circular(
                                  AppTokens.radiusSm),
                              border: Border.all(color: AppTokens.gold
                                  .withOpacity(_loadingTopics ? 0.2 : 0.4)),
                            ),
                            child: _loadingTopics
                                ? const Center(
                                    child: SizedBox(
                                      width: 16, height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: AppTokens.gold),
                                    ),
                                  )
                                : const Icon(Icons.auto_awesome_rounded,
                                    color: AppTokens.gold, size: 18),
                          ),
                        ),
                      ],
                    ),

                    if (_topicSuggestions != null) ...[
                      const SizedBox(height: 12),
                      FadeTransition(
                        opacity: _topicsAnim,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, -0.06),
                            end: Offset.zero,
                          ).animate(_topicsAnim),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Text('AI TOPIC IDEAS',
                                    style: TextStyle(
                                      fontSize: 9, fontWeight: FontWeight.w700,
                                      color: AppTokens.gold, letterSpacing: 1.2,
                                    ),
                                  ),
                                  const Spacer(),
                                  GestureDetector(
                                    onTap: () => setState(
                                        () => _topicSuggestions = null),
                                    child: const Icon(Icons.close_rounded,
                                        size: 14, color: AppTokens.textMuted),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              ..._topicSuggestions!.map((t) =>
                                GestureDetector(
                                  onTap: () => _pickTopic(t),
                                  child: Container(
                                    margin: const EdgeInsets.only(bottom: 6),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 9),
                                    decoration: BoxDecoration(
                                      color: AppTokens.gold.withOpacity(0.07),
                                      borderRadius: BorderRadius.circular(
                                          AppTokens.radiusSm),
                                      border: Border.all(color: AppTokens.gold
                                          .withOpacity(0.22)),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.lightbulb_outline_rounded,
                                          size: 13, color: AppTokens.gold,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(t,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              color: AppTokens.textPrimary,
                                              height: 1.4,
                                            ),
                                          ),
                                        ),
                                        const Icon(Icons.north_west_rounded,
                                            size: 12, color: AppTokens.gold),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              GestureDetector(
                                onTap: _generateTopics,
                                child: Container(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 7),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.refresh_rounded,
                                          size: 13,
                                          color: AppTokens.gold.withOpacity(0.7)),
                                      const SizedBox(width: 5),
                                      Text('Regenerate ideas',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: AppTokens.gold.withOpacity(0.7),
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // ── Grammar Focus ─────────────────────────────────────────
              _SectionCard(
                icon: Icons.rule_rounded,
                iconColor: AppTokens.orange,
                title: 'Grammar Focus',
                subtitle: _activeGrammar == null
                    ? 'None selected - AI chooses freely. Tap rules to focus.'
                    : '${_activeGrammar!.length} rule${_activeGrammar!.length == 1 ? "" : "s"} selected - AI will weave these in naturally.',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [

                    // Quick action row
                    Row(
                      children: [
                        _TinyBtn(
                          label: 'Clear all',
                          onTap: () => setState(() {
                            for (final g in _grammarList) g.active = false;
                          }),
                        ),
                        const SizedBox(width: 8),
                        _TinyBtn(
                          label: 'Select all',
                          onTap: () => setState(() {
                            for (final g in _grammarList) g.active = true;
                          }),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Level badge
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: _levelColor(_level).withOpacity(0.15),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                                color: _levelColor(_level).withOpacity(0.35)),
                          ),
                          child: Text(_level,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: _levelColor(_level),
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: _levelColor(_level).withOpacity(0.08),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text('current level',
                            style: TextStyle(
                              fontSize: 9,
                              color: _levelColor(_level).withOpacity(0.8),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    // Grammar chips — only current level
                    Wrap(
                      spacing: 7, runSpacing: 7,
                      children: _grammarList.map((g) {
                        final isCustom = g.id.startsWith('custom_');
                        return _GrammarChip(
                          label: g.label,
                          active: g.active,
                          levelColor: _levelColor(g.level),
                          isCustom: isCustom,
                          onToggle: () =>
                              setState(() => g.active = !g.active),
                          onDelete: isCustom
                              ? () => _removeGrammar(g)
                              : null,
                        );
                      }).toList(),
                    ),

                    const SizedBox(height: 12),
                    // Add custom rule
                    Row(
                      children: [
                        Expanded(
                          child: _CompactInput(
                            controller: _customGrammarCtrl,
                            hint: 'Add custom grammar rule',
                            onSubmitted: (_) => _addCustomGrammar(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: _addCustomGrammar,
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppTokens.orange.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(
                                  AppTokens.radiusSm),
                              border: Border.all(
                                  color: AppTokens.orange.withOpacity(0.3)),
                            ),
                            child: const Icon(Icons.add_rounded,
                                color: AppTokens.orange, size: 18),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // ── Sentence count ────────────────────────────────────────
              _SectionCard(
                icon: Icons.format_list_numbered_rounded,
                iconColor: AppTokens.blue,
                title: 'Number of Sentences',
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'How many sentences should the AI generate?',
                        style: TextStyle(fontSize: 13,
                            color: AppTokens.textSecondary),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 72,
                      child: _CompactInput(
                        controller: _lineCountCtrl,
                        hint: '5',
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 28),

              // ── Generate button ───────────────────────────────────────
              SizedBox(
                width: double.infinity, height: 52,
                child: AnimatedBuilder(
                  animation: _pulseAnim,
                  builder: (context, _) => ElevatedButton.icon(
                    onPressed: _generating ? null : _generate,
                    icon: _generating
                        ? const SizedBox(width: 18, height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.auto_awesome_rounded, size: 20),
                    label: Text(
                      _generating ? 'Generating...' : 'Generate Phrase',
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTokens.teal,
                      foregroundColor: Colors.white,
                      elevation: _generating ? 0 : 4,
                      shadowColor: AppTokens.teal.withOpacity(
                          _generating ? 0 : _pulseAnim.value * 0.5),
                      shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(AppTokens.radiusMd),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),

              // ── Result card ───────────────────────────────────────────
              if (_generatedText.isNotEmpty)
                FadeTransition(
                  opacity: _resultAnim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.08), end: Offset.zero,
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
                ),
            ],
          ),
        ),
      ),
    );
  }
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
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: AppTokens.teal.withOpacity(0.4), width: 1.5),
        boxShadow: [BoxShadow(color: AppTokens.teal.withOpacity(0.12),
            blurRadius: 24, offset: const Offset(0, 6))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 0),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppTokens.teal.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.auto_awesome_rounded,
                      color: AppTokens.teal, size: 14),
                ),
                const SizedBox(width: 8),
                const Text('GENERATED PHRASE',
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700,
                      color: AppTokens.teal, letterSpacing: 1.2)),
                const Spacer(),
                _SmallIconBtn(icon: Icons.copy_rounded,
                    color: AppTokens.textSecondary,
                    tooltip: 'Copy', onTap: onCopy),
                _SmallIconBtn(icon: Icons.refresh_rounded,
                    color: AppTokens.textSecondary,
                    tooltip: 'Regenerate', onTap: onRegenerate),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: SelectableText(text,
              style: const TextStyle(color: AppTokens.textPrimary,
                  fontSize: 15, height: 1.7)),
          ),
          Container(height: 1, color: AppTokens.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Row(
              children: [
                Expanded(child: _ActionBtn(
                    icon: Icons.star_outline_rounded,
                    label: 'Save', color: AppTokens.gold, onTap: onSave)),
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
}

// ─────────────────────────────────────────────────────────────────────────────
// Grammar Chip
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
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onToggle,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: EdgeInsets.fromLTRB(9, 4, onDelete != null ? 2 : 9, 4),
        decoration: BoxDecoration(
          color: active
              ? levelColor.withOpacity(0.14)
              : AppTokens.bgElevated,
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
                padding: const EdgeInsets.only(right: 4),
                child: Icon(Icons.check_rounded, size: 11, color: levelColor),
              ),
            Text(label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                color: active ? levelColor : AppTokens.textMuted,
              ),
            ),
            if (onDelete != null)
              GestureDetector(
                onTap: onDelete,
                child: Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Icon(Icons.close_rounded, size: 12,
                      color: levelColor.withOpacity(0.7)),
                ),
              ),
          ],
        ),
      ),
    );
  }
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
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: AppTokens.border),
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: iconColor.withOpacity(0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, color: iconColor, size: 15),
            ),
            const SizedBox(width: 8),
            Text(title, style: const TextStyle(fontSize: 13,
                fontWeight: FontWeight.w700, color: AppTokens.textPrimary)),
          ]),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            Text(subtitle!, style: const TextStyle(fontSize: 11,
                color: AppTokens.textSecondary, height: 1.4)),
          ],
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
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
      style: const TextStyle(color: AppTokens.textPrimary,
          fontSize: 14, height: 1.55),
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
      textAlign: keyboardType == TextInputType.number
          ? TextAlign.center : TextAlign.start,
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
      icon: Icon(icon, color: color, size: 18),
      onPressed: onTap, splashRadius: 18,
      padding: const EdgeInsets.all(6),
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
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
          Icon(icon, color: color, size: 15),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(fontSize: 13,
              fontWeight: FontWeight.w700, color: color)),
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
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: AppTokens.bgElevated,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTokens.border),
      ),
      child: Text(label, style: const TextStyle(fontSize: 11,
          color: AppTokens.textSecondary, fontWeight: FontWeight.w600)),
    ),
  );
}