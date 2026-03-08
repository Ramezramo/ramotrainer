"""
Gemini API Emulator → ChatGPT or Duck.ai Browser  (CORS-enabled)
=================================================================
Switch backend via BACKEND config variable: "chatgpt" or "duckai"

Install:
    pip install fastapi uvicorn playwright python-multipart
    playwright install chromium

Run:
    python gemini_emulator_server.py
"""
import socket
import time
import threading
import queue
import uvicorn
import psutil 
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel
from typing import Optional, Any

# ─────────────────────────── Config ───────────────────────────
PORT     = 8080
HEADLESS = False

BACKEND = "duckai"   # ← change to "chatgpt" or "duckai"

# Duck.ai session reset triggers (whichever comes first):
#   1. Conversation limit % reaches this threshold (when visible)
DUCKAI_RESET_THRESHOLD = 70
#   2. Number of sent messages reaches this count (always tracked)
DUCKAI_MAX_MESSAGES = 12

# URLs
CHATGPT_URL = "https://chatgpt.com"
DUCKAI_URL  = "https://duck.ai"

# Duck.ai selectors
DUCK_RESPONSE_SELECTOR = ".VrBPSncUavA1d7C9kAc5"
DUCK_MODEL_SELECTOR    = "span.C2Yw4Cux1FcFGObGPRc2"
DUCK_LIMIT_SELECTOR    = "text=/Conversation limit/"


# ─────────────────────────── Gemini Request Models ───────────────────────────

class Part(BaseModel):
    text: Optional[str] = None
    model_config = {"extra": "allow"}

class Content(BaseModel):
    parts: list[Part]
    role: Optional[str] = "user"
    model_config = {"extra": "allow"}

class GeminiRequest(BaseModel):
    contents: list[Content]
    systemInstruction: Optional[Any] = None
    generationConfig:  Optional[Any] = None
    safetySettings:    Optional[Any] = None
    model_config = {"extra": "allow"}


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
            raise RuntimeError("Browser failed to start within 60 seconds")

    # ── helpers ──────────────────────────────────────────────────────────────

    def _make_context(self, browser):
        """Create a brand-new browser context (fresh cookies + localStorage)."""
        return browser.new_context(
            user_agent=(
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
                "AppleWebKit/537.36 (KHTML, like Gecko) "
                "Chrome/134.0.0.0 Safari/537.36"
            ),
            viewport={"width": 1280, "height": 700},
            locale="en-US",
            timezone_id="Africa/Cairo",
        )

    def _duck_limit_pct(self, page) -> int:
        """
        Return the current Duck.ai conversation limit % (0 if not visible).
        NOTE: This indicator is NOT always shown — use message count as primary guard.
        """
        try:
            el   = page.locator(DUCK_LIMIT_SELECTOR).first
            text = el.inner_text(timeout=600)          # e.g. "Conversation limit: 72%"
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
        from playwright.sync_api import sync_playwright
        with sync_playwright() as p:
            browser = p.chromium.launch(headless=HEADLESS)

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
                msg_count = 0          # messages sent in the current session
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
            model = page.locator(DUCK_MODEL_SELECTOR).last.inner_text().strip()
            pct   = self._duck_limit_pct(page)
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

        page.evaluate("""(text) => {
            const el = document.getElementById('prompt-textarea');
            const dt = new DataTransfer();
            dt.setData('text/plain', text);
            el.dispatchEvent(new ClipboardEvent('paste', {
                clipboardData: dt, bubbles: true, cancelable: true
            }));
        }""", message)
        time.sleep(0.3)

        if not input_box.inner_text().strip():
            try:
                import pyperclip
                pyperclip.copy(message)
                input_box.click()
                page.keyboard.press("Control+v")
                time.sleep(0.3)
            except ImportError:
                for i in range(0, len(message), 500):
                    input_box.type(message[i:i+500], delay=0)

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
        result_box = {"result": None, "error": None}
        done_event = threading.Event()
        self._job_queue.put((message, done_event, result_box))
        done_event.wait(timeout=180)
        if result_box["error"]:
            raise RuntimeError(result_box["error"])
        return result_box["result"] or ""

    def shutdown(self):
        self._job_queue.put(None)
        self._thread.join(timeout=10)


# ─────────────────────────── FastAPI App ───────────────────────────

app = FastAPI(title=f"Gemini API Emulator ({BACKEND})")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)

print(f"Starting browser worker (backend={BACKEND})...")
browser_worker = BrowserWorker(backend=BACKEND)


@app.middleware("http")
async def log_middleware(request: Request, call_next):
    if request.method == "POST":
        body_bytes = await request.body()
        print(f"\n>> {request.method} {request.url.path}")
        print(f"   Preview: {body_bytes[:200].decode('utf-8', errors='replace')}")

        async def receive():
            return {"type": "http.request", "body": body_bytes, "more_body": False}
        request = Request(request.scope, receive)

    response = await call_next(request)
    print(f"   Status: {response.status_code}")
    return response


@app.get("/health")
def health():
    return {"status": "ok", "backend": BACKEND}


def build_gemini_response(response_text: str, model_name: str, prompt_tokens: int) -> dict:
    completion_tokens = len(response_text.split())
    return {
        "candidates": [
            {
                "content": {
                    "parts": [{"text": response_text}],
                    "role": "model"
                },
                "finishReason": "STOP",
                "index": 0,
                "safetyRatings": [
                    {"category": "HARM_CATEGORY_HARASSMENT",        "probability": "NEGLIGIBLE"},
                    {"category": "HARM_CATEGORY_HATE_SPEECH",       "probability": "NEGLIGIBLE"},
                    {"category": "HARM_CATEGORY_SEXUALLY_EXPLICIT", "probability": "NEGLIGIBLE"},
                    {"category": "HARM_CATEGORY_DANGEROUS_CONTENT", "probability": "NEGLIGIBLE"},
                ]
            }
        ],
        "usageMetadata": {
            "promptTokenCount":     prompt_tokens,
            "candidatesTokenCount": completion_tokens,
            "totalTokenCount":      prompt_tokens + completion_tokens,
        },
        "modelVersion": model_name,
    }


async def handle_generate(model_name: str, req: GeminiRequest) -> JSONResponse:
    def extract_text(parts: list) -> str:
        return " ".join(
            (p.text if isinstance(p, Part) else p.get("text", ""))
            for p in parts
            if (isinstance(p, Part) and p.text) or (isinstance(p, dict) and p.get("text"))
        )

    system_text = ""
    if req.systemInstruction:
        try:
            if isinstance(req.systemInstruction, dict):
                system_text = " ".join(
                    p.get("text", "") for p in req.systemInstruction.get("parts", [])
                )
            elif hasattr(req.systemInstruction, "parts"):
                system_text = extract_text(req.systemInstruction.parts)
        except Exception:
            pass

    user_contents  = [c for c in req.contents if c.role in ("user", None)]
    model_contents = [c for c in req.contents if c.role == "model"]

    if not user_contents:
        return JSONResponse(status_code=400, content={
            "error": {"code": 400, "message": "No user content", "status": "INVALID_ARGUMENT"}
        })

    last_user_text = extract_text(user_contents[-1].parts)
    prompt = (
        f"{system_text}\n\n{last_user_text}"
        if (system_text and not model_contents)
        else last_user_text
    )
    prompt_tokens = len(prompt.split())

    print(f"\n Gemini | model={model_name} | backend={BACKEND} | {len(prompt)} chars")
    print(f"   Prompt: {prompt[:120]}{'...' if len(prompt) > 120 else ''}")

    try:
        response_text = browser_worker.chat(prompt)
    except Exception as e:
        return JSONResponse(status_code=500, content={
            "error": {"code": 500, "message": str(e), "status": "INTERNAL"}
        })

    if not response_text:
        return JSONResponse(status_code=500, content={
            "error": {"code": 500, "message": f"Empty response from {BACKEND}", "status": "INTERNAL"}
        })

    print(f"   Reply: {response_text[:80]}...")
    return JSONResponse(content=build_gemini_response(response_text, model_name, prompt_tokens))


@app.post("/v1beta/models/{model_name}:generateContent")
async def generate_v1beta(model_name: str, req: GeminiRequest, request: Request):
    return await handle_generate(model_name, req)

@app.post("/v1/models/{model_name}:generateContent")
async def generate_v1(model_name: str, req: GeminiRequest, request: Request):
    return await handle_generate(model_name, req)


def get_local_ips():
    """Returns list of (interface_name, ip) tuples, excluding loopback."""
    results = []
    for iface, addrs in psutil.net_if_addrs().items():
        for addr in addrs:
            if addr.family == socket.AF_INET and not addr.address.startswith("127."):
                results.append((iface, addr.address))
    return results or [("unknown", "(unavailable)")]

if __name__ == "__main__":
    local_ips = get_local_ips()
    ip_lines = "\n".join([
        f"|  {iface:<10}: http://{ip}:{PORT:<20}|"
        for iface, ip in local_ips
    ])

    print(f"""
+--------------------------------------------------+
|  Gemini API Emulator                             |
|  Backend : {BACKEND:<38}|
|  CORS    : ✅ enabled                            |
|  Reset after : {DUCKAI_MAX_MESSAGES} msgs  OR  {DUCKAI_RESET_THRESHOLD}% limit (if visible)  |
+--------------------------------------------------+
|  URL   : http://localhost:{PORT}                    |
|  Health: GET  /health                            |
|  Route : POST /v1beta/models/{{model}}:generateContent
+--------------------------------------------------+
{ip_lines}
+--------------------------------------------------+
""")
    uvicorn.run(app, host="0.0.0.0", port=PORT, loop="asyncio")