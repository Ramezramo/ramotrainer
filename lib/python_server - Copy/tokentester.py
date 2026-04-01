"""
Gemini 2.5 API Tester
Tests: 1) Google Search grounding  2) YouTube video summarization
API Key: AIzaSyCKs5iv6sbwEY2u4whMY1Wl01Rje5cbt60
Budget: ~4 tries total — uses 2 (one per test)
"""

import requests
import json
import time

# ── Config ─────────────────────────────────────────────────────────────────────
API_KEY  = "AIzaSyCKs5iv6sbwEY2u4whMY1Wl01Rje5cbt60"
MODEL    = "gemini-2.5-flash"
BASE_URL = f"https://generativelanguage.googleapis.com/v1beta/models/{MODEL}:generateContent"

HEADERS  = {"Content-Type": "application/json"}
PARAMS   = {"key": API_KEY}

trial = 0  # counter

def print_separator(title):
    print("\n" + "═" * 60)
    print(f"  {title}")
    print("═" * 60)

def call_gemini(payload, test_name):
    global trial
    trial += 1
    print(f"\n[Trial {trial}/4] Calling Gemini API for: {test_name}")
    print(f"  Model : {MODEL}")
    start = time.time()

    try:
        resp = requests.post(BASE_URL, headers=HEADERS, params=PARAMS,
                             json=payload, timeout=60)
        elapsed = round(time.time() - start, 2)
        print(f"  Status: {resp.status_code}  |  Time: {elapsed}s")

        data = resp.json()

        if resp.status_code != 200:
            print(f"\n  ❌ ERROR: {data.get('error', {}).get('message', 'Unknown error')}")
            return None

        candidate = data.get("candidates", [{}])[0]
        parts      = candidate.get("content", {}).get("parts", [])
        text       = "".join(p.get("text", "") for p in parts)
        usage      = data.get("usageMetadata", {})
        grounding  = candidate.get("groundingMetadata", {})

        print(f"  ✅ SUCCESS")
        print(f"  Tokens → Input: {usage.get('promptTokenCount', '?')}  "
              f"Output: {usage.get('candidatesTokenCount', '?')}")

        return {"text": text, "grounding": grounding, "usage": usage}

    except requests.exceptions.Timeout:
        print("  ❌ TIMEOUT — request took longer than 60 seconds")
        return None
    except Exception as e:
        print(f"  ❌ EXCEPTION: {e}")
        return None


# ══════════════════════════════════════════════════════════════════════════════
# TEST 1 — Google Search Grounding
# ══════════════════════════════════════════════════════════════════════════════
print_separator("TEST 1: Google Search Grounding")
print("  Query: Latest AI news in 2026")

search_payload = {
    "contents": [{
        "role": "user",
        "parts": [{"text": "What are the most important AI developments in early 2026? Give me 3 key points."}]
    }],
    "tools": [{"google_search": {}}],
    "generationConfig": {
        "temperature": 1,
        "maxOutputTokens": 1024
    }
}

result1 = call_gemini(search_payload, "Google Search")

if result1:
    print("\n─── RESPONSE ─────────────────────────────────────────")
    print(result1["text"])

    grounding = result1["grounding"]
    chunks    = grounding.get("groundingChunks", [])

    print(f"\n─── GROUNDING SOURCES ({len(chunks)}) ─────────────────────────")
    if chunks:
        for i, chunk in enumerate(chunks[:5], 1):
            web = chunk.get("web", {})
            print(f"  [{i}] {web.get('title', 'No title')}")
            print(f"      {web.get('uri', '')}")
        print(f"\n  ✅ GOOGLE SEARCH: WORKS — {len(chunks)} sources used")
    else:
        print("  ⚠️  No grounding sources returned — search may not have fired")
        print("  ℹ️  Check if the free tier supports google_search tool")


# ══════════════════════════════════════════════════════════════════════════════
# TEST 2 — YouTube Video Summarization
# ══════════════════════════════════════════════════════════════════════════════
print_separator("TEST 2: YouTube Video Summarization")

YT_URL = "https://www.youtube.com/watch?v=aircAruvnKk"  # 3Blue1Brown — Neural Networks
print(f"  Video: {YT_URL}")
print("  (3Blue1Brown — But what is a neural network?)")

yt_payload = {
    "contents": [{
        "role": "user",
        "parts": [
            {
                "file_data": {
                    "mime_type": "video/*",
                    "file_uri": YT_URL
                }
            },
            {"text": "Summarize this YouTube video in 5 bullet points. What is the main topic and key takeaways?"}
        ]
    }],
    "generationConfig": {
        "temperature": 1,
        "maxOutputTokens": 1024
    }
}

result2 = call_gemini(yt_payload, "YouTube Summary")

if result2:
    print("\n─── RESPONSE ─────────────────────────────────────────")
    print(result2["text"])
    print("\n  ✅ YOUTUBE SUMMARIZATION: WORKS")
else:
    print("\n  ❌ YouTube summarization failed")
    print("  ℹ️  The free tier may not support file_data with YouTube URLs")
    print("  ℹ️  Try: passing the URL as plain text instead")


# ══════════════════════════════════════════════════════════════════════════════
# SUMMARY
# ══════════════════════════════════════════════════════════════════════════════
print_separator("FINAL SUMMARY")
print(f"  Trials used : {trial} / 4")
print(f"  Remaining   : {4 - trial}")
print(f"  Model tested: {MODEL}")
s1 = "✅ PASSED" if result1 else "❌ FAILED"
s2 = "✅ PASSED" if result2 else "❌ FAILED"
print(f"\n  [1] Google Search Grounding  →  {s1}")
print(f"  [2] YouTube Summarization    →  {s2}")
print()