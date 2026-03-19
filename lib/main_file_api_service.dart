


import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:ramotrainer/consts.dart';

class AiService {
  AiService._();
  static bool _serverAvailable = true;

  static Uri get _generateUri => Uri.parse(
    '${AppConfig.baseUrl}/v1beta/models/${AppConfig.modelName}:generateContent',
  );

  static Future<bool> checkServer() async {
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

  static Future<(bool correct, String feedback)> markAnswer({
    required String exerciseType,
    required String correctAnswer,
    required String userAnswer,
    String context = '',
  }) async {
    if (_serverAvailable) {
      try {
        return await _markViaServer(exerciseType, correctAnswer, userAnswer, context);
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
    final prompt =
        'You are a language teacher. Explain the following sentence clearly '
        'to an Arabic-speaking student.\n\n'
        'Sentence: "$sentence"\n\n'
        'Please explain:\n'
        '1. The overall meaning of the sentence in Arabic\n'
        '2. Any difficult or important vocabulary words with their meanings\n'
        '3. Any useful grammar notes if relevant\n\n'
        'Reply entirely in Arabic, using simple and clear language.';
    final text = await _generate(prompt);
    return text.isEmpty ? 'لم يتمكن الذكاء الاصطناعي من توليد شرح.' : text;
  }


  /// Ask AI to rewrite / split text into exactly [count] sentences.
  /// If [count] is null, merge into one single block.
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

  static String _normalize(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), '');

  static Future<String> _generate(String prompt) async {
    final body = jsonEncode({
      'contents': [
        {'parts': [{'text': prompt}]},
      ],
    });
    final res = await http.post(
      _generateUri,
      headers: const {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: body,
    ).timeout(const Duration(seconds: 90));
    if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
    final text = _extractText(jsonDecode(res.body) as Map<String, dynamic>);
    if (text.isEmpty) throw Exception('Empty AI response');
    _serverAvailable = true;
    return text;
  }

  static String _extractText(Map<String, dynamic> data) {
    try {
      final candidates = data['candidates'] as List?;
      if (candidates != null && candidates.isNotEmpty) {
        final parts = candidates[0]['content']['parts'] as List?;
        if (parts != null) {
          return parts.whereType<Map>().map((p) => p['text']?.toString() ?? '').join().trim();
        }
      }
    } catch (_) {}
    return '';
  }

  static Future<(bool, String)> _markViaServer(String exerciseType, String correct, String userAnswer, String context) async {
    final contextLine = context.isNotEmpty ? '\nContext: $context\n' : '';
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
    String norm(String s) => s.toLowerCase().trim().replaceAll(RegExp(r'[.,!?;:]'), '').replaceAll(RegExp(r' +'), ' ');
    final isCorrect = norm(userAnswer) == norm(correct);
    return (isCorrect, isCorrect ? 'Correct! (checked locally)' : 'Not quite — server offline, checked locally.');
  }
static Future<String> ask(String prompt) => _generate(prompt);
  static (bool, String) _parseMarkResult(String response) {
    final isCorrect = response.toUpperCase().contains('RESULT: CORRECT');
    final feedback = _parseLabelledField(response, 'feedback');
    return (isCorrect, feedback.isEmpty ? (isCorrect ? 'Great job!' : 'Not quite right.') : feedback);
  }

  static Future<(int, String)> _scorePhraseViaServer(String original, String attempt) async {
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
    String norm(String s) => s.toLowerCase().trim().replaceAll(RegExp(r'[.,!?;:]'), '').replaceAll(RegExp(r' +'), ' ');
    final origWords = norm(original).split(' ');
    final userWords = norm(attempt).split(' ');
    final matches = userWords.where(origWords.contains).length;
    final ratio = origWords.isEmpty ? 0.0 : matches / origWords.length;
    final score = (ratio * 10).round().clamp(0, 10);
    return (score, 'Score calculated locally (server offline). You matched approximately ${(ratio * 100).round()}% of the words.');
  }

  static (int, String) _parseScoreResult(String response) {
    final scoreMatch = RegExp(r'SCORE:\s*(\d+)').firstMatch(response);
    final score = int.tryParse(scoreMatch?.group(1) ?? '0') ?? 0;
    final feedback = _parseLabelledField(response, 'feedback');
    return (score.clamp(0, 10), feedback.isEmpty ? 'No feedback available.' : feedback);
  }

  static String _parseLabelledField(String response, String label) {
    final lower = response.toLowerCase();
    final key = '$label:';
    if (!lower.contains(key)) return '';
    final idx = lower.indexOf(key) + key.length;
    return response.substring(idx).trim().replaceAll('\n', ' ').trim();
  }
}
