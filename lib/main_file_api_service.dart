import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ramotrainer/consts.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Host mode
// ─────────────────────────────────────────────────────────────────────────────

enum AiHostMode { customServer, gemini }

// ─────────────────────────────────────────────────────────────────────────────
// Gemini token manager — stores N keys (+ optional section labels), rotates on
// quota errors. Section labels are non-AIza entries and are skipped during
// rotation / currentToken resolution.
// ─────────────────────────────────────────────────────────────────────────────

class GeminiTokenManager {
  GeminiTokenManager._();

  static const _kTokensKey   = 'gemini_api_tokens';
  static const _kCurrentKey  = 'gemini_token_index';
  static const _kHostModeKey = 'ai_host_mode';

  // ── Key detection ──────────────────────────────────────────────────────────

  static bool _isKey(String t) => t.trimLeft().startsWith('AIza');

  /// Returns the raw indices (into the full stored list) that are real keys.
  static List<int> _keyIndices(List<String> tokens) => [
        for (int i = 0; i < tokens.length; i++)
          if (_isKey(tokens[i])) i,
      ];

  // ── Persisted state ────────────────────────────────────────────────────────

  /// Parse a bulk string separated by >>> into a clean list (keys + labels).
  static List<String> parseBulkTokens(String raw) {
    return raw
        .split('>>>')
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
  }

  static Future<List<String>> loadTokens() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_kTokensKey) ?? [];
  }

  static Future<void> saveTokens(List<String> tokens) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kTokensKey, tokens);
    // If the stored index now points to a label or is out of range, move it
    // to the first real key.
    final idx = await loadIndex();
    final keys = _keyIndices(tokens);
    if (tokens.isEmpty || keys.isEmpty) {
      await _saveIndex(0);
    } else if (idx >= tokens.length || !keys.contains(idx)) {
      await _saveIndex(keys.first);
    }
  }

  static Future<int> loadIndex() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_kCurrentKey) ?? 0;
  }

  static Future<void> _saveIndex(int idx) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kCurrentKey, idx);
  }

  /// Publicly set the active index by **raw** list position.
  /// Silently ignored if the entry at [idx] is a label.
  static Future<void> setIndex(int idx) async {
    final tokens = await loadTokens();
    if (idx < 0 || idx >= tokens.length) return;
    if (!_isKey(tokens[idx])) return; // refuse to point at a label
    await _saveIndex(idx);
  }

  // ── Active token ───────────────────────────────────────────────────────────

  /// Returns the currently active token (skips labels), or null if none.
  static Future<String?> currentToken() async {
    final tokens = await loadTokens();
    final keys = _keyIndices(tokens);
    if (keys.isEmpty) return null;

    final idx = await loadIndex();
    // If stored index is a key, use it; otherwise fall back to first key.
    if (keys.contains(idx)) return tokens[idx];
    await _saveIndex(keys.first);
    return tokens[keys.first];
  }

  /// Rotate to the next real key after the current one.
  /// Returns the new token, or null if all keys are exhausted.
  static Future<String?> rotateToNext() async {
    final tokens = await loadTokens();
    final keys = _keyIndices(tokens);
    if (keys.isEmpty) return null;

    final currentIdx = await loadIndex();
    final pos = keys.indexOf(currentIdx);

    // Find the next key position
    final nextPos = pos + 1;
    if (nextPos >= keys.length) return null; // all exhausted

    final nextRawIdx = keys[nextPos];
    await _saveIndex(nextRawIdx);
    debugPrint(
        '[GeminiTokenManager] Rotated to key position $nextPos (raw index $nextRawIdx)');
    return tokens[nextRawIdx];
  }

  /// Reset to the first real key (call at start of each session / day).
  static Future<void> resetIndex() async {
    final tokens = await loadTokens();
    final keys = _keyIndices(tokens);
    await _saveIndex(keys.isEmpty ? 0 : keys.first);
  }

  // ── Host mode ──────────────────────────────────────────────────────────────

  static Future<AiHostMode> loadHostMode() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kHostModeKey);
    return raw == 'gemini' ? AiHostMode.gemini : AiHostMode.customServer;
  }

  static Future<void> saveHostMode(AiHostMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kHostModeKey,
      mode == AiHostMode.gemini ? 'gemini' : 'customServer',
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// AI Service
// ─────────────────────────────────────────────────────────────────────────────

class AiService {
  AiService._();

  static bool _serverAvailable = true;

  static const _kGeminiBase =
      'https://generativelanguage.googleapis.com/v1beta/models';
  static const String _gimMdelName = 'gemini-2.5-flash';

  // Retry configuration
  static const int _attemptsPerToken = 3;
  static const Duration _baseRetryDelay = Duration(seconds: 2);

  // ── URL builders ───────────────────────────────────────────────────────────

  static Uri get _customServerUri => Uri.parse(
        '${AppConfig.baseUrl}/v1beta/models/${AppConfig.modelName}:generateContent',
      );

  static Uri _geminiUri(String apiKey) => Uri.parse(
        '$_kGeminiBase/$_gimMdelName:generateContent?key=$apiKey',
      );

  // ── Server check ───────────────────────────────────────────────────────────

  static Future<bool> checkServer() async {
    final mode = await GeminiTokenManager.loadHostMode();
    if (mode == AiHostMode.gemini) {
      final token = await GeminiTokenManager.currentToken();
      if (token == null || token.isEmpty) {
        _serverAvailable = false;
        return false;
      }
      try {
        final result = await _generateGemini('ping', maxRotations: 1);
        _serverAvailable = result.isNotEmpty;
      } catch (_) {
        _serverAvailable = false;
      }
      return _serverAvailable;
    }
    try {
      final res = await http
          .get(Uri.parse('${AppConfig.baseUrl}/health'))
          .timeout(const Duration(seconds: 5));
      _serverAvailable = res.statusCode == 200;
    } catch (_) {
      _serverAvailable = false;
    }
    return _serverAvailable;
  }

  // ── Public API ─────────────────────────────────────────────────────────────

  static Future<(bool correct, String feedback)> markAnswer({
    required String exerciseType,
    required String correctAnswer,
    required String userAnswer,
    String context = '',
  }) async {
    if (_serverAvailable) {
      try {
        return await _markViaServer(
            exerciseType, correctAnswer, userAnswer, context);
      } catch (e) {
        debugPrint('AI mark failed: $e');
        _serverAvailable = false;
      }
    }
    return _markLocally(correctAnswer, userAnswer);
  }

  static Future<(int score, String feedback)> scorePhrase({
    required String original,
    required String attempt,
  }) async {
    if (_serverAvailable) {
      try {
        return await _scorePhraseViaServer(original, attempt);
      } catch (e) {
        debugPrint('AI score failed: $e');
        _serverAvailable = false;
      }
    }
    return _scorePhraseLocally(original, attempt);
  }

  static Future<String> explainInArabic(String sentence) async {
    const prompt =
        'You are a language teacher. Explain the following sentence clearly '
        'to an Arabic-speaking student.\n\n';
    final full = '${prompt}Sentence: "$sentence"\n\n'
        'Please explain:\n'
        '1. The overall meaning of the sentence in Arabic\n'
        '2. Any difficult or important vocabulary words with their meanings\n'
        '3. Any useful grammar notes if relevant\n\n'
        'Reply entirely in Arabic, using simple and clear language.';
    final text = await _generate(full);
    return text.isEmpty ? 'لم يتمكن الذكاء الاصطناعي من توليد شرح.' : text;
  }

  static Future<String> reshapeIntoSentences(String text, int? count) async {
    final instruction = count == null
        ? 'Rewrite the following text as a single continuous block with no sentence breaks. '
            'Keep all the original words and meaning. Output ONLY the rewritten text, nothing else.'
        : 'Rewrite the following text so it contains exactly $count sentences. '
            'Adjust punctuation and flow naturally. Keep all the original meaning and words as closely as possible. '
            'Output ONLY the rewritten text, nothing else. Do NOT number the sentences.';
    final prompt = '$instruction\n\nText:\n$text';
    final result = await _generate(prompt);
    return result.isEmpty ? text : result;
  }

  static Future<String> ask(String prompt) => _generate(prompt);

  // ── Core generate (router) ─────────────────────────────────────────────────

  static Future<String> _generate(String prompt) async {
    final mode = await GeminiTokenManager.loadHostMode();
    if (mode == AiHostMode.gemini) {
      return _generateGemini(prompt);
    }
    return _generateCustomServer(prompt);
  }

  // ── Custom-server generate with 503 + network retry ───────────────────────

  static Future<String> _generateCustomServer(String prompt) async {
    final body = jsonEncode({
      'contents': [
        {
          'parts': [
            {'text': prompt}
          ]
        },
      ],
    });

    for (var attempt = 0; attempt < _attemptsPerToken; attempt++) {
      if (attempt > 0) {
        final delay = _baseRetryDelay * (1 << (attempt - 1)); // 2s, 4s
        debugPrint(
            '[AiService] Custom server retry in ${delay.inSeconds}s '
            '(attempt ${attempt + 1}/$_attemptsPerToken)…');
        await Future.delayed(delay);
      }

      try {
        final res = await http
            .post(
              _customServerUri,
              headers: const {
                'Content-Type': 'application/json',
                'Accept': 'application/json',
              },
              body: body,
            )
            .timeout(const Duration(seconds: 90));

        // 503 = server overloaded — retry same server
        if (res.statusCode == 503) {
          debugPrint(
              '[AiService] Custom server 503 (attempt ${attempt + 1}/$_attemptsPerToken), retrying…');
          continue;
        }

        if (res.statusCode != 200) {
          throw Exception('HTTP ${res.statusCode}');
        }

        final text =
            _extractText(jsonDecode(res.body) as Map<String, dynamic>);
        if (text.isEmpty) throw Exception('Empty AI response');
        _serverAvailable = true;
        return text;
      } on Exception catch (e) {
        // Network / timeout error
        if (attempt == _attemptsPerToken - 1) {
          // Last attempt — propagate
          rethrow;
        }
        debugPrint(
            '[AiService] Custom server network error (attempt ${attempt + 1}): $e, retrying…');
      }
    }

    throw Exception(
        'Custom server unreachable after $_attemptsPerToken attempts');
  }

  // ── Gemini generate with per-token 503 retry + token rotation ─────────────

  static Future<String> _generateGemini(
    String prompt, {
    int maxRotations = 10,
  }) async {
    final body = jsonEncode({
      'contents': [
        {
          'parts': [
            {'text': prompt}
          ]
        },
      ],
    });

    for (var rotation = 0; rotation < maxRotations; rotation++) {
      final token = await GeminiTokenManager.currentToken();
      if (token == null || token.isEmpty) {
        throw Exception('No Gemini API tokens configured');
      }

      // ── Per-token retry loop: handles 503 and transient network errors ──
      http.Response? res;
      Exception? lastNetworkError;

      for (var tokenAttempt = 0;
          tokenAttempt < _attemptsPerToken;
          tokenAttempt++) {
        if (tokenAttempt > 0) {
          final delay =
              _baseRetryDelay * (1 << (tokenAttempt - 1)); // 2s, 4s
          debugPrint(
              '[AiService] Retrying same token in ${delay.inSeconds}s '
              '(token attempt ${tokenAttempt + 1}/$_attemptsPerToken)…');
          await Future.delayed(delay);
        }

        try {
          res = await http
              .post(
                _geminiUri(token),
                headers: const {
                  'Content-Type': 'application/json',
                  'Accept': 'application/json',
                },
                body: body,
              )
              .timeout(const Duration(seconds: 90));
          lastNetworkError = null;
        } on Exception catch (e) {
          // Socket / timeout — retry same token
          lastNetworkError = e;
          res = null;
          debugPrint(
              '[AiService] Network error on token attempt '
              '${tokenAttempt + 1}/$_attemptsPerToken: $e');
          continue;
        }

        if (res!.statusCode == 200) {
          // Success — break inner loop
          break;
        }

        if (res.statusCode == 503) {
          // Server overloaded — retry same token
          debugPrint(
              '[AiService] Gemini 503 (token attempt '
              '${tokenAttempt + 1}/$_attemptsPerToken), retrying same token…');
          res = null;
          continue;
        }

        // Any other non-200 (quota, auth, etc.) — exit inner loop immediately
        break;
      }

      // ── Evaluate result after per-token retries ────────────────────────

      // All retries exhausted due to network errors — rethrow
      if (res == null && lastNetworkError != null) {
        throw Exception(
            'Network error after $_attemptsPerToken attempts: $lastNetworkError');
      }

      // All retries exhausted due to repeated 503 — rotate to next token
      if (res == null) {
        debugPrint(
            '[AiService] Token failed $_attemptsPerToken times with 503, rotating to next token…');
        final next = await GeminiTokenManager.rotateToNext();
        if (next == null) {
          throw Exception(
              'All Gemini API tokens exhausted (repeated 503). Try again later.');
        }
        continue; // outer loop: try next token
      }

      // 200 → parse and return
      if (res.statusCode == 200) {
        final text =
            _extractText(jsonDecode(res.body) as Map<String, dynamic>);
        if (text.isEmpty) throw Exception('Empty AI response');
        _serverAvailable = true;
        return text;
      }

      // 429 or 403-quota → rotate immediately (no retries needed)
      final isQuota = res.statusCode == 429 ||
          (res.statusCode == 403 &&
              res.body.toLowerCase().contains('quota'));

      if (isQuota) {
        debugPrint(
            '[AiService] Quota hit on current token '
            '(HTTP ${res.statusCode}), rotating immediately…');
        final next = await GeminiTokenManager.rotateToNext();
        if (next == null) {
          throw Exception(
              'All Gemini API tokens exhausted. Add more keys in Settings.');
        }
        continue;
      }

      // Unrecoverable error
      throw Exception('Gemini HTTP ${res.statusCode}: ${res.body}');
    }

    throw Exception('Gemini: exceeded max token rotations ($maxRotations)');
  }

  // ── Shared helpers ─────────────────────────────────────────────────────────

  static String _normalize(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), '');

  static String _extractText(Map<String, dynamic> data) {
    try {
      final candidates = data['candidates'] as List?;
      if (candidates != null && candidates.isNotEmpty) {
        final parts = candidates[0]['content']['parts'] as List?;
        if (parts != null) {
          return parts
              .whereType<Map>()
              .map((p) => p['text']?.toString() ?? '')
              .join()
              .trim();
        }
      }
    } catch (_) {}
    return '';
  }

  static Future<(bool, String)> _markViaServer(
    String exerciseType,
    String correct,
    String userAnswer,
    String context,
  ) async {
    final contextLine =
        context.isNotEmpty ? '\nContext: $context\n' : '';
    final prompt =
        'You are a strict but fair language trainer marking an exercise.\n\n'
        'Exercise type: $exerciseType\n'
        'Correct answer (already cleaned): ${_normalize(correct)}\n'
        'Student answer (already cleaned): ${_normalize(userAnswer)}$contextLine\n\n'
        'Both answers have been lowercased and stripped of punctuation. Do NOT penalize capitalization or punctuation.\n\n'
        'Rules:\n'
        '- fill_blank: check ONLY the missing words; spelling and order must match\n'
        '- scramble: all words present and in correct order\n'
        '- recall: all key words present and correctly spelled\n'
        '- first_letters: full sentence reconstructed with correct spelling\n\n'
        'Respond ONLY in this exact format:\n'
        'RESULT: CORRECT\nFEEDBACK: [one short encouraging line]\n\nor\n\nRESULT: WRONG\nFEEDBACK: [one short line naming exactly what was wrong]';
    final text = await _generate(prompt);
    return _parseMarkResult(text);
  }

  static (bool, String) _markLocally(String correct, String userAnswer) {
    String norm(String s) => s
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'[.,!?;:]'), '')
        .replaceAll(RegExp(r' +'), ' ');
    final isCorrect = norm(userAnswer) == norm(correct);
    return (
      isCorrect,
      isCorrect
          ? 'Correct! (checked locally)'
          : 'Not quite — server offline, checked locally.',
    );
  }

  static (bool, String) _parseMarkResult(String response) {
    final isCorrect = response.toUpperCase().contains('RESULT: CORRECT');
    final feedback = _parseLabelledField(response, 'feedback');
    return (
      isCorrect,
      feedback.isEmpty
          ? (isCorrect ? 'Great job!' : 'Not quite right.')
          : feedback,
    );
  }

  static Future<(int, String)> _scorePhraseViaServer(
      String original, String attempt) async {
    final prompt =
        'You are a language trainer grading a student\'s recall of a full phrase.\n\n'
        'Original phrase (cleaned):\n${_normalize(original)}\n\n'
        'Student\'s attempt (cleaned):\n${_normalize(attempt)}\n\n'
        'Do NOT penalize capitalization or punctuation.\n\n'
        'Grade 0-10 based on: completeness, accuracy, and word order.\n\n'
        'Respond ONLY in this exact format:\n'
        'SCORE: [0-10]\nFEEDBACK: [2-3 sentences explaining what was good and what was missing]';
    final text = await _generate(prompt);
    return _parseScoreResult(text);
  }

  static (int, String) _scorePhraseLocally(String original, String attempt) {
    String norm(String s) => s
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'[.,!?;:]'), '')
        .replaceAll(RegExp(r' +'), ' ');
    final origWords = norm(original).split(' ');
    final userWords = norm(attempt).split(' ');
    final matches = userWords.where(origWords.contains).length;
    final ratio =
        origWords.isEmpty ? 0.0 : matches / origWords.length;
    final score = (ratio * 10).round().clamp(0, 10);
    return (
      score,
      'Score calculated locally (server offline). You matched approximately ${(ratio * 100).round()}% of the words.',
    );
  }

  static (int, String) _parseScoreResult(String response) {
    final scoreMatch = RegExp(r'SCORE:\s*(\d+)').firstMatch(response);
    final score = int.tryParse(scoreMatch?.group(1) ?? '0') ?? 0;
    final feedback = _parseLabelledField(response, 'feedback');
    return (
      score.clamp(0, 10),
      feedback.isEmpty ? 'No feedback available.' : feedback,
    );
  }

  static String _parseLabelledField(String response, String label) {
    final lower = response.toLowerCase();
    final key = '$label:';
    if (!lower.contains(key)) return '';
    final idx = lower.indexOf(key) + key.length;
    return response.substring(idx).trim().replaceAll('\n', ' ').trim();
  }
}