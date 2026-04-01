"""
Gemini Free Tier Limit Tester
Sends simple prompts repeatedly until it hits a rate limit or error.
Counts exactly how many successful calls the free token allows.
"""

import requests
import json
import time

# ── Config ──────────────────────────────────────────────────────────────────
API_KEY  = "AIzaSyB8JokgKHEH7GRyjlscSEOYhZ1pfdvH2Rg"
MODEL    = "gemini-2.5-flash"
BASE_URL = f"https://generativelanguage.googleapis.com/v1beta/models/{MODEL}:generateContent"
PARAMS   = {"key": API_KEY}
HEADERS  = {"Content-Type": "application/json"}

# Simple prompt — small, fast, uses minimal tokens
PROMPT = "Say just the number {} and nothing else."

# Delay between calls in seconds (0 = no delay, try fast first)
DELAY_BETWEEN_CALLS = 1

# Max attempts before stopping (safety cap)
MAX_ATTEMPTS = 50

# ── Stats tracking ───────────────────────────────────────────────────────────
results = []

def print_separator():
    print("─" * 55)

def call_gemini(attempt_number):
    payload = {
        "contents": [{
            "role": "user",
            "parts": [{"text": PROMPT.format(attempt_number)}]
        }],
        "generationConfig": {
            "temperature": 0,
            "maxOutputTokens": 10   # tiny — just to count calls
        }
    }

    start = time.time()
    try:
        resp = requests.post(BASE_URL, headers=HEADERS, params=PARAMS,
                             json=payload, timeout=30)
        elapsed = round(time.time() - start, 2)
        data    = resp.json()

        if resp.status_code == 200:
            text  = data["candidates"][0]["content"]["parts"][0]["text"].strip()
            usage = data.get("usageMetadata", {})
            return {
                "status":  "OK",
                "code":    200,
                "text":    text,
                "elapsed": elapsed,
                "input_tokens":  usage.get("promptTokenCount", "?"),
                "output_tokens": usage.get("candidatesTokenCount", "?"),
            }
        else:
            error_msg = data.get("error", {}).get("message", "Unknown error")
            error_code = data.get("error", {}).get("code", resp.status_code)
            return {
                "status":  "ERROR",
                "code":    error_code,
                "text":    error_msg,
                "elapsed": elapsed,
            }

    except requests.exceptions.Timeout:
        return {"status": "TIMEOUT", "code": 0, "text": "Request timed out", "elapsed": 30}
    except Exception as e:
        return {"status": "EXCEPTION", "code": 0, "text": str(e), "elapsed": 0}


# ── Main loop ─────────────────────────────────────────────────────────────────
print("=" * 55)
print("  GEMINI FREE TIER LIMIT TESTER")
print(f"  Model  : {MODEL}")
print(f"  Prompt : '{PROMPT.format('N')}'")
print(f"  Delay  : {DELAY_BETWEEN_CALLS}s between calls")
print(f"  Cap    : {MAX_ATTEMPTS} max attempts")
print("=" * 55)
print(f"\n{'#':<5} {'Status':<10} {'Code':<7} {'Time':<8} {'Tokens':<12} Response")
print_separator()

success_count = 0
first_error   = None

for i in range(1, MAX_ATTEMPTS + 1):
    result = call_gemini(i)
    results.append(result)

    tokens_str = (f"{result.get('input_tokens','?')}in/{result.get('output_tokens','?')}out"
                  if result["status"] == "OK" else "—")

    print(f"{i:<5} {result['status']:<10} {result['code']:<7} "
          f"{result['elapsed']:<8} {tokens_str:<14} {result['text'][:40]}")

    if result["status"] == "OK":
        success_count += 1
    else:
        first_error = result
        print(f"\n  ⛔ STOPPED at attempt {i} — hit limit or error")
        break

    if DELAY_BETWEEN_CALLS > 0:
        time.sleep(DELAY_BETWEEN_CALLS)


# ── Summary ───────────────────────────────────────────────────────────────────
print("\n" + "=" * 55)
print("  RESULTS SUMMARY")
print("=" * 55)
print(f"  ✅ Successful calls   : {success_count}")
print(f"  ❌ Failed on attempt  : {success_count + 1 if first_error else 'Never (hit cap)'}")

if first_error:
    print(f"  Error code          : {first_error['code']}")
    print(f"  Error message       : {first_error['text'][:80]}")
    if first_error['code'] == 429:
        print("\n  ℹ️  Code 429 = RATE LIMIT hit")
        print("     Free tier quota exhausted for today/minute/hour")
    elif first_error['code'] == 403:
        print("\n  ℹ️  Code 403 = FORBIDDEN")
        print("     Token may be invalid or quota permanently exceeded")
    elif first_error['code'] == 400:
        print("\n  ℹ️  Code 400 = BAD REQUEST")
        print("     Something wrong with the request format")
else:
    print(f"\n  ℹ️  Reached the {MAX_ATTEMPTS} attempt cap with no errors!")
    print("     The free tier may allow more — increase MAX_ATTEMPTS to keep going")

if results:
    ok_times = [r["elapsed"] for r in results if r["status"] == "OK"]
    if ok_times:
        avg_time = round(sum(ok_times) / len(ok_times), 2)
        print(f"\n  ⏱  Avg response time  : {avg_time}s")
        print(f"  ⏱  Total time elapsed : {round(sum(r['elapsed'] for r in results), 2)}s")

print()