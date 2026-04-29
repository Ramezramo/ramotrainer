// ═══════════════════════════════════════════════════════
// PROJECT REFERENCE — tokens, AI calls, UI patterns
// ═══════════════════════════════════════════════════════

// ── CONFIG ───────────────────────────────────────────
// AppConfig.learningLang → 'de' | 'en'

// ── DESIGN TOKENS (AppTokens.*) ──────────────────────
// Colors:   bgDeep, bgCard, bgElevated, border
//           textPrimary, textSecondary, textMuted
//           teal, accent, gold, danger
// Radii:    radiusMd, radiusLg
// Usage:    AppTokens.teal.withOpacity(0.12)
//           Border.all(color: AppTokens.border)

// ── AI CALL ──────────────────────────────────────────
// final raw = await AiService.ask(systemPrompt);
// Returns plain text → always parse with:
// Map<String, dynamic> parseJson(String raw) {
//   final cleaned = raw
//       .replaceAll(RegExp(r'```json\s*'), '')
//       .replaceAll(RegExp(r'```\s*'), '')
//       .trim();
//   return jsonDecode(cleaned) as Map<String, dynamic>;
// }
// Pattern: ask → parseJson → fromJson model

// ── PERSISTENCE (SharedPreferences) ──────────────────
// await prefs.setString(key, jsonEncode(data));
// await prefs.getString(key);   // returns null if missing
// Always wrap fromJson in try/catch

// ── PROMPT RULES ─────────────────────────────────────
// • System prompt ends with "Return JSON only, no markdown"
// • Explanations → Egyptian Arabic dialect (عامية مصرية)
// • Always include level hint: level.promptHint
// • Exclude already-covered topics via history list

// ── SCREENS ──────────────────────────────────────────
// Scaffold bg → AppTokens.bgDeep
// AppBar: elevation 0, bg bgDeep, icon size 18-20
// Body states: _loading → loader widget | _error → retry | else content
// Scroll root: SingleChildScrollView(padding: EdgeInsets.fromLTRB(20,4,20,40))

// ── CARD PATTERN ─────────────────────────────────────
// Container(
//   decoration: BoxDecoration(
//     color: AppTokens.bgCard,
//     borderRadius: BorderRadius.circular(AppTokens.radiusLg),
//     border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
//     boxShadow: [BoxShadow(color: AppTokens.teal.withOpacity(0.06), blurRadius: 16)],
//   ), ...
// )

// ── BADGE / CHIP PATTERN ─────────────────────────────
// Container(
//   padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
//   decoration: BoxDecoration(
//     color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(20),
//     border: Border.all(color: color.withOpacity(0.35)),
//   ),
//   child: Text(label, style: TextStyle(fontSize: 11, fontWeight: w700, color: color)),
// )

// ── RTL TEXT ─────────────────────────────────────────
// Text(arabicContent, textDirection: TextDirection.rtl)

// ── BOTTOM SHEET ─────────────────────────────────────
// showModalBottomSheet(backgroundColor: AppTokens.bgCard,
//   shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))))
// DraggableScrollableSheet(initialChildSize:0.6, min:0.4, max:0.93, expand:false)
