"""
Integrated Anthropic Emulator
- Primary: Google Gemini API (with multi-key rotation)
- Fallback: Browser-based Scraping (Duck.ai / ChatGPT)
"""

import json
import time
import threading
import queue
import socket
from itertools import cycle
from pathlib import Path
from typing import Optional, List, Union, Dict, Any

import uvicorn
import psutil
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

# Gemini SDK
from google import genai
from google.genai import types
import google.genai.errors as genai_errors

# ========================= CONFIG =========================

PORT = 8080
KEYS_FILE = r"D:\programming\flutter\ramotrainer\lib\python_server\gemini_keys.json"

GEMINI_MODEL = "gemini-2.5-flash-lite"
USE_SCRAPING_FALLBACK = True   # Set to True to use browser scraping instead of Gemini
SCRAPING_BACKEND = "duckai"    # "chatgpt" or "duckai"
HEADLESS = False               # Set to True for background operation

# Duck.ai session reset triggers (whichever fires first)
DUCKAI_RESET_THRESHOLD = 70   # % conversation limit label (when visible)
DUCKAI_MAX_MESSAGES    = 12   # message count (always tracked)

# URLs
CHATGPT_URL = "https://chatgpt.com"
DUCKAI_URL  = "https://duck.ai"

# Duck.ai selectors
DUCK_RESPONSE_SELECTOR = ".VrBPSncUavA1d7C9kAc5"
DUCK_MODEL_SELECTOR    = "span.C2Yw4Cux1FcFGObGPRc2"
DUCK_LIMIT_SELECTOR    = "text=/Conversation limit/"

# =========================================================


# ─────────────────────────── Browser Worker ───────────────────────────

class BrowserWorker:
    def __init__(self, backend: str):
        assert backend in ("chatgpt", "duckai"), "backend must be 'chatgpt' or 'duckai'"
        self.backend    = backend
        self._job_queue = queue.Queue()
        self._ready     = threading.Event()
        self._thread    = threading.Thread(target=self._run, daemon=True)
        self._thread.start()
        if not self._ready.wait(timeout=60):
            print("⚠️ Browser failed to start within 60 seconds. Scraping fallback will be unavailable.")

    # ── helpers ──────────────────────────────────────────────────────────────

    def _make_context(self, browser):
        """Create a brand-new browser context (fresh cookies + localStorage)."""
        return browser.new_context(
            user_agent=(
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
                "AppleWebKit/537.36 (KHTML, like Gecko) "
                "Chrome/563.0.0.0 Safari/537.36"
            ),
            viewport={"width": 1240, "height": 750},
            locale="en-US",
            timezone_id="Africa/Cairo",
        )

    def _duck_limit_pct(self, page) -> int:
        """
        Return the current Duck.ai conversation limit % (0 if not visible).
        NOTE: This indicator is NOT always shown — use message count as primary guard.
        """
        try:
            el     = page.locator(DUCK_LIMIT_SELECTOR).first
            text   = el.inner_text(timeout=600)   # e.g. "Conversation limit: 72%"
            digits = "".join(c for c in text if c.isdigit())
            return int(digits[-3:]) if digits else 0
        except Exception:
            return 0

    def _should_reset(self, page, msg_count: int) -> tuple[bool, str]:
        """
        Return (True, reason) if the session should be reset, else (False, '').
        Two independent triggers — whichever fires first:
          • message count  — always reliable, never hidden
          • limit % label  — only when Duck.ai decides to show it
        """
        if msg_count >= DUCKAI_MAX_MESSAGES:
            return True, f"message count reached {msg_count}/{DUCKAI_MAX_MESSAGES}"
        pct = self._duck_limit_pct(page)
        if pct >= DUCKAI_RESET_THRESHOLD:
            return True, f"conversation limit label at {pct}%"
        return False, ""

    # ── browser thread ───────────────────────────────────────────────────────

    def _run(self):
        try:
            from playwright.sync_api import sync_playwright
        except ImportError:
            print("❌ Playwright not installed. Scraping fallback disabled.")
            self._ready.set()
            return

        with sync_playwright() as p:
            try:
                browser = p.chromium.launch(headless=HEADLESS)
            except Exception as e:
                print(f"❌ Failed to launch browser: {e}")
                self._ready.set()
                return

            if self.backend == "chatgpt":
                context = self._make_context(browser)
                page    = context.new_page()
                self._init_chatgpt(page)
                self._ready.set()

                while True:
                    job = self._job_queue.get()
                    if job is None:
                        break
                    message, done_event, result_box = job
                    try:
                        result_box["result"] = self._chat_chatgpt(page, message)
                        result_box["error"]  = None
                    except Exception as e:
                        result_box["result"] = None
                        result_box["error"]  = str(e)
                    finally:
                        done_event.set()

            else:  # duckai
                context, page = self._fresh_duckai_session(browser)
                msg_count = 0
                self._ready.set()

                while True:
                    job = self._job_queue.get()
                    if job is None:
                        break
                    message, done_event, result_box = job
                    try:
                        # ── Reset check (count-based + % label) ─────────────
                        reset, reason = self._should_reset(page, msg_count)
                        if reset:
                            print(f"   [Duck.ai] Resetting session — {reason}.")
                            try:
                                context.close()
                            except Exception:
                                pass
                            context, page = self._fresh_duckai_session(browser)
                            msg_count = 0

                        result_box["result"] = self._chat_duckai(page, message)
                        result_box["error"]  = None
                        msg_count += 1
                        print(f"   [Duck.ai] Session message #{msg_count}/{DUCKAI_MAX_MESSAGES}")

                    except Exception as e:
                        result_box["result"] = None
                        result_box["error"]  = str(e)
                        print(f"   [Duck.ai] Error: {e}. Resetting session for next request...")
                        try:
                            context.close()
                        except Exception:
                            pass
                        try:
                            context, page = self._fresh_duckai_session(browser)
                            msg_count = 0
                        except Exception as re:
                            print(f"   [Duck.ai] Session recovery failed: {re}")
                    finally:
                        done_event.set()

            browser.close()

    # ══════════════════════════════════════════════════════════════════════════
    #  Duck.ai – session management
    # ══════════════════════════════════════════════════════════════════════════

    def _fresh_duckai_session(self, browser):
        """Create a completely fresh Duck.ai context + page (resets conversation limit)."""
        context = self._make_context(browser)
        page    = context.new_page()
        self._init_duckai(page)
        return context, page

    def _init_duckai(self, page):
        print("Navigating to duck.ai (fresh session)...")
        page.goto(DUCKAI_URL, wait_until="networkidle", timeout=45000)
        try:
            btn = page.locator("button:has-text('Agree and Continue')")
            btn.wait_for(timeout=8000)
            btn.click()
            print("✓ Consent modal dismissed.")
            page.wait_for_selector("textarea", timeout=10000)
        except Exception:
            print("✓ No consent modal (already accepted).")
        print("Duck.ai browser ready!")

    # ── Duck.ai – chat helpers ────────────────────────────────────────────────

    def _duck_get_response_at(self, page, index: int) -> str:
        try:
            blocks = page.locator(DUCK_RESPONSE_SELECTOR).all()
            if len(blocks) > index:
                return blocks[index].inner_text().strip()
            return ""
        except Exception:
            return ""

    def _duck_wait_stable(self, page, expected_index: int) -> str:
        """Wait for the response block at expected_index to appear and stabilize."""
        start = time.time()
        while time.time() - start < 30:
            blocks = page.locator(DUCK_RESPONSE_SELECTOR).all()
            if len(blocks) > expected_index:
                break
            time.sleep(0.2)
        else:
            raise RuntimeError("Timed out waiting for new Duck.ai response block")

        previous_text = ""
        stable_count  = 0
        start = time.time()
        while time.time() - start < 120:
            current_text = self._duck_get_response_at(page, expected_index)
            if current_text and current_text == previous_text:
                stable_count += 1
                if stable_count >= 3:
                    print("   [Duck.ai] Streaming finished.")
                    break
            else:
                stable_count  = 0
                previous_text = current_text
            time.sleep(0.3)

        return previous_text

    def _chat_duckai(self, page, message: str) -> str:
        textarea = page.locator("textarea").first
        textarea.wait_for(timeout=10000)
        textarea.click()
        textarea.fill(message)

        existing_count = len(page.locator(DUCK_RESPONSE_SELECTOR).all())
        expected_index = existing_count

        textarea.press("Enter")
        print(f"   [Duck.ai] Message sent ({len(message)} chars), waiting for response...")

        text = self._duck_wait_stable(page, expected_index)

        try:
            model     = page.locator(DUCK_MODEL_SELECTOR).last.inner_text().strip()
            pct       = self._duck_limit_pct(page)
            limit_info = f" | limit={pct}%" if pct else " | limit=hidden"
            print(f"   [Duck.ai/{model}] {len(text)} chars extracted{limit_info}.")
        except Exception:
            print(f"   [Duck.ai] {len(text)} chars extracted.")

        return text

    # ══════════════════════════════════════════════════════════════════════════
    #  ChatGPT backend
    # ══════════════════════════════════════════════════════════════════════════

    def _init_chatgpt(self, page):
        print("Navigating to ChatGPT...")
        page.goto(CHATGPT_URL, wait_until="networkidle")
        self._chatgpt_dismiss_popups(page)
        page.wait_for_selector("#prompt-textarea", timeout=20000)
        print("ChatGPT browser ready!")

    def _chatgpt_dismiss_popups(self, page):
        for selector in [
            "a:has-text('Stay logged out')",
            "button:has-text('OK')",
            "button:has-text('Got it')",
            "button:has-text('Accept')",
            "button:has-text('Dismiss')",
            "button:has-text('No thanks')",
            "button[data-testid='close-button']",
        ]:
            try:
                btn = page.locator(selector).first
                btn.wait_for(timeout=2000)
                btn.click()
                time.sleep(0.5)
            except Exception:
                pass

    def _chatgpt_dismiss_stay_logged_out(self, page):
        try:
            link = page.locator("a:has-text('Stay logged out')").first
            link.wait_for(timeout=500)
            link.click()
            time.sleep(0.3)
        except Exception:
            pass

    def _chatgpt_last_reply(self, page) -> str:
        for selector in [
            "[data-message-author-role='assistant'] .markdown.prose",
            "[data-message-author-role='assistant'] .markdown",
            "[data-message-author-role='assistant']",
        ]:
            try:
                blocks = page.locator(selector).all()
                if blocks:
                    text = blocks[-1].inner_text().strip()
                    if text:
                        return text
            except Exception:
                continue
        return ""

    def _chatgpt_wait_completion(self, page):
        # Primary strategy: watch the stop-streaming button appear then disappear
        try:
            page.wait_for_selector(
                "button[aria-label='Stop streaming']",
                timeout=5000, state="visible"
            )
            page.wait_for_selector(
                "button[aria-label='Stop streaming']",
                timeout=120000, state="hidden"
            )
            time.sleep(0.8)
            return
        except Exception:
            pass

        # Fallback: poll until text stabilises
        previous_text = ""
        stable_count  = 0
        start = time.time()
        while time.time() - start < 120:
            self._chatgpt_dismiss_stay_logged_out(page)
            current_text = self._chatgpt_last_reply(page)
            if current_text and current_text == previous_text:
                stable_count += 1
                if stable_count >= 5:
                    break
            else:
                stable_count  = 0
                previous_text = current_text
            time.sleep(0.5)

    def _chat_chatgpt(self, page, message: str) -> str:
        self._chatgpt_dismiss_stay_logged_out(page)

        input_box = page.locator("#prompt-textarea").first
        input_box.wait_for(timeout=10000)
        input_box.click()

        # Primary paste method: ClipboardEvent via JS
        page.evaluate("""(text) => {
            const el = document.getElementById('prompt-textarea');
            const dt = new DataTransfer();
            dt.setData('text/plain', text);
            el.dispatchEvent(new ClipboardEvent('paste', {
                clipboardData: dt, bubbles: true, cancelable: true
            }));
        }""", message)
        time.sleep(0.3)

        # Fallback if JS paste didn't populate the box
        if not input_box.inner_text().strip():
            try:
                import pyperclip
                pyperclip.copy(message)
                input_box.click()
                page.keyboard.press("Control+v")
                time.sleep(0.3)
            except ImportError:
                for i in range(0, len(message), 500):
                    input_box.type(message[i:i + 500], delay=0)

        try:
            page.locator("button[data-testid='send-button']").first.click()
        except Exception:
            page.keyboard.press("Enter")

        print("   [ChatGPT] Message sent, waiting for response...")
        self._chatgpt_dismiss_stay_logged_out(page)
        page.wait_for_selector(
            "[data-message-author-role='assistant']", timeout=30000
        )
        self._chatgpt_wait_completion(page)
        self._chatgpt_dismiss_stay_logged_out(page)

        text = self._chatgpt_last_reply(page)
        print(f"   [ChatGPT] {len(text)} chars extracted.")
        return text

    # ── public API ───────────────────────────────────────────────────────────

    def chat(self, message: str) -> str:
        if not self._ready.is_set():
            raise RuntimeError("Browser worker not ready")
        result_box = {"result": None, "error": None}
        done_event = threading.Event()
        self._job_queue.put((message, done_event, result_box))
        if not done_event.wait(timeout=180):
            raise RuntimeError("Scraping request timed out")
        if result_box["error"]:
            raise RuntimeError(result_box["error"])
        return result_box["result"] or ""

    def shutdown(self):
        self._job_queue.put(None)
        self._thread.join(timeout=10)


# ─────────────────────────── Gemini Logic ───────────────────────────

def load_api_keys() -> list:
    keys_path = Path(KEYS_FILE)
    if not keys_path.exists():
        print(f"⚠️ WARNING: File '{KEYS_FILE}' not found. Using scraping only.")
        return []
    try:
        with open(keys_path, "r", encoding="utf-8") as f:
            data = json.load(f)
        keys = [k.strip() for k in data.get("keys", []) if len(k.strip()) > 30]
        return keys
    except Exception as e:
        print(f"❌ ERROR loading keys: {e}")
        return []


GEMINI_API_KEYS = load_api_keys()
key_cycle = cycle(GEMINI_API_KEYS) if GEMINI_API_KEYS else None
clients: Dict[str, genai.Client] = {}


def get_client(api_key: str) -> genai.Client:
    if api_key not in clients:
        clients[api_key] = genai.Client(api_key=api_key)
    return clients[api_key]


current_key = next(key_cycle) if key_cycle else None

# ─────────────────────────── Pydantic Models ───────────────────────────

class AnthropicMessage(BaseModel):
    role: str
    content: Union[str, List[Dict[str, Any]]]

class AnthropicRequest(BaseModel):
    model: str
    messages: List[AnthropicMessage]
    max_tokens: int = Field(4096, gt=0)
    temperature: Optional[float] = 0.7
    stream: bool = False
    system: Optional[Union[str, List[Dict[str, Any]]]] = None
    model_config = {"extra": "allow"}

class AnthropicContentBlock(BaseModel):
    type: str = "text"
    text: str

# ─────────────────────────── FastAPI App ───────────────────────────

app = FastAPI(title="Integrated Anthropic Emulator (Gemini + Scraping)")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)

browser_worker = None
if USE_SCRAPING_FALLBACK:
    print(f"Starting browser worker (backend={SCRAPING_BACKEND})...")
    browser_worker = BrowserWorker(backend=SCRAPING_BACKEND)


@app.get("/health")
def health():
    return {
        "status": "ok",
        "gemini_keys": len(GEMINI_API_KEYS),
        "scraping_enabled": USE_SCRAPING_FALLBACK,
        "scraping_backend": SCRAPING_BACKEND,
    }


async def handle_anthropic_messages(req: AnthropicRequest) -> JSONResponse:
    global current_key

    # 1. Prepare content
    system_instruction = ""
    if req.system:
        if isinstance(req.system, str):
            system_instruction = req.system
        elif isinstance(req.system, list):
            system_instruction = "\n".join(
                [b.get("text", "") for b in req.system if isinstance(b, dict) and "text" in b]
            )

    last_user_text = ""
    for msg in reversed(req.messages):
        if msg.role == "user":
            if isinstance(msg.content, str):
                last_user_text = msg.content
            elif isinstance(msg.content, list):
                for b in msg.content:
                    if isinstance(b, dict) and b.get("type") == "text":
                        last_user_text = b.get("text", "")
                        break
            break

    if not last_user_text:
        return JSONResponse(status_code=400, content={"error": "No user message found"})

    # 2. Route: scraping OR Gemini API
    if USE_SCRAPING_FALLBACK:
        # ── SCRAPING ONLY ────────────────────────────────────────────────────
        if browser_worker:
            print(f"[Scraping] Attempting request via {SCRAPING_BACKEND}...")
            try:
                prompt        = f"{system_instruction}\n\n{last_user_text}" if system_instruction else last_user_text
                response_text = browser_worker.chat(prompt)
                if response_text:
                    print(f"[Scraping OK] {SCRAPING_BACKEND} responded.")
                    return format_anthropic_response(req.model, response_text)
            except Exception as e:
                print(f"[Scraping Error] {e}")
        return JSONResponse(status_code=503, content={"error": "Scraping backend failed or unavailable."})

    else:
        # ── GEMINI API ONLY ──────────────────────────────────────────────────
        if GEMINI_API_KEYS:
            for _ in range(len(GEMINI_API_KEYS)):
                api_key = current_key
                try:
                    client = get_client(api_key)
                    config = types.GenerateContentConfig(
                        temperature=req.temperature,
                        max_output_tokens=req.max_tokens,
                        system_instruction=system_instruction if system_instruction else None,
                    )
                    contents = [
                        types.Content(
                            role="user",
                            parts=[types.Part.from_text(text=last_user_text)]
                        )
                    ]
                    response = client.models.generate_content(
                        model=GEMINI_MODEL, contents=contents, config=config
                    )
                    response_text = response.text or "Empty response from Gemini."
                    print(f"[Gemini OK] Key: {api_key[:10]}...")
                    return format_anthropic_response(req.model, response_text)

                except genai_errors.ClientError as e:
                    if "429" in str(e) or "resource_exhausted" in str(e).lower():
                        print(f"[Gemini 429] Key {api_key[:10]}... exhausted.")
                        current_key = next(key_cycle)
                        continue
                    print(f"[Gemini Error] {e}")
                    break

            return JSONResponse(status_code=503, content={"error": "All Gemini API keys exhausted or failed."})
        else:
            return JSONResponse(status_code=400, content={"error": "No Gemini API keys found in configuration."})


def format_anthropic_response(model: str, text: str) -> JSONResponse:
    resp = {
        "id": f"msg_{int(time.time() * 1000)}",
        "type": "message",
        "role": "assistant",
        "model": model,
        "content": [{"type": "text", "text": text}],
        "stop_reason": "end_turn",
        "usage": {"input_tokens": 0, "output_tokens": 0},
    }
    return JSONResponse(content=resp)


@app.post("/v1/messages")
async def anthropic_messages(req: AnthropicRequest):
    return await handle_anthropic_messages(req)


def get_local_ips():
    results = []
    for iface, addrs in psutil.net_if_addrs().items():
        for addr in addrs:
            if addr.family == socket.AF_INET and not addr.address.startswith("127."):
                results.append((iface, addr.address))
    return results or [("unknown", "(unavailable)")]


if __name__ == "__main__":
    local_ips = get_local_ips()
    ip_lines  = "\n".join([
        f"|  {iface:<10}: http://{ip}:{PORT:<20}|"
        for iface, ip in local_ips
    ])
    print(f"""
+--------------------------------------------------+
|  Integrated Anthropic Emulator                   |
|  Gemini model : {GEMINI_MODEL:<32}|
|  Scraping     : {'enabled (' + SCRAPING_BACKEND + ')' if USE_SCRAPING_FALLBACK else 'disabled':<33}|
|  Reset after  : {DUCKAI_MAX_MESSAGES} msgs  OR  {DUCKAI_RESET_THRESHOLD}% limit (if visible)  |
+--------------------------------------------------+
|  URL   : http://localhost:{PORT}                    |
|  Health: GET  /health                            |
|  Route : POST /v1/messages                       |
+--------------------------------------------------+
{ip_lines}
+--------------------------------------------------+
""")
    uvicorn.run(app, host="0.0.0.0", port=PORT, loop="asyncio")