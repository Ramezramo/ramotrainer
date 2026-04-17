// phrase_pair_service.dart
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// Stores a simple bidirectional pairing between a DE phrase and an EN phrase.
/// Key: the phrase text itself (trimmed). Value: its counterpart in the other lang.
class PhrasePairService {
  PhrasePairService._();

  static const _kKey = 'phrase_pairs';

  // Returns the paired phrase for [text], or null if none exists.
  static Future<String?> getPair(String text) async {
    final map = await _load();
    return map[text.trim()];
  }

  // Links [textA] ↔ [textB] bidirectionally.
  static Future<void> setPair(String textA, String textB) async {
    final map = await _load();
    map[textA.trim()] = textB.trim();
    map[textB.trim()] = textA.trim();
    await _persist(map);
  }

  // Removes all pairs that involve [text].
  static Future<void> removePairsFor(String text) async {
    final map = await _load();
    final pair = map.remove(text.trim());
    if (pair != null) map.remove(pair); // remove reverse too
    await _persist(map);
  }

  static Future<Map<String, String>> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kKey);
    if (raw == null || raw.isEmpty) return {};
    return Map<String, String>.from(jsonDecode(raw) as Map);
  }

  static Future<void> _persist(Map<String, String> map) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKey, jsonEncode(map));
  }
}