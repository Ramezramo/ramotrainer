"""
Anthropic API Emulator using Google Gemini API
- Loads multiple API keys from gemini_keys.json
- Automatic key rotation on quota errors (429 / RESOURCE_EXHAUSTED)
"""

import json
import time
import random
from itertools import cycle
from pathlib import Path
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field
from typing import Optional, List, Union, Dict, Any

# Gemini SDK
from google import genai
from google.genai import types
import uvicorn
import google.genai.errors as genai_errors

# ========================= CONFIG =========================

PORT = 8080
KEYS_FILE = r"D:\programming\flutter\ramotrainer\lib\python_server\gemini_keys.json"

GEMINI_MODEL = "gemini-2.5-flash-lite"   # Change if you want (e.g. gemini-2.5-flash)

# =========================================================

# Load keys from JSON file
def load_api_keys() -> list:
    keys_path = Path(KEYS_FILE)
    if not keys_path.exists():
        print(f"❌ ERROR: File '{KEYS_FILE}' not found!")
        print("Please create gemini_keys.json with your Gemini API keys.")
        exit(1)
    
    try:
        with open(keys_path, "r", encoding="utf-8") as f:
            data = json.load(f)
        
        keys = data.get("keys", [])
        
        if not keys:
            print("❌ ERROR: No keys found in gemini_keys.json")
            exit(1)
        
        # Basic validation
        valid_keys = [k.strip() for k in keys if len(k.strip()) > 30]
        
        if not valid_keys:
            print("❌ ERROR: No valid API keys found in gemini_keys.json")
            exit(1)
        
        print(f"✅ Loaded {len(valid_keys)} Gemini API key(s) from {KEYS_FILE}")
        return valid_keys
        
    except json.JSONDecodeError:
        print(f"❌ ERROR: Invalid JSON format in {KEYS_FILE}")
        exit(1)
    except Exception as e:
        print(f"❌ ERROR loading keys: {e}")
        exit(1)


GEMINI_API_KEYS = load_api_keys()

# Create cycle and client cache
key_cycle = cycle(GEMINI_API_KEYS)
clients: Dict[str, genai.Client] = {}

def get_client(api_key: str) -> genai.Client:
    if api_key not in clients:
        clients[api_key] = genai.Client(api_key=api_key)
    return clients[api_key]

current_key = next(key_cycle)

# ─────────────────────────── Pydantic Models (same as before) ───────────────────────────

class AnthropicMessage(BaseModel):
    role: str
    content: Union[str, List[Dict[str, Any]]]

class AnthropicRequest(BaseModel):
    model: str
    messages: List[AnthropicMessage]
    max_tokens: int = Field(..., gt=0)
    temperature: Optional[float] = 0.7
    stream: bool = False
    system: Optional[Union[str, List[Dict[str, Any]]]] = None
    model_config = {"extra": "allow"}


class AnthropicContentBlock(BaseModel):
    type: str = "text"
    text: str

class AnthropicResponse(BaseModel):
    id: str
    type: str = "message"
    role: str = "assistant"
    model: str
    content: List[AnthropicContentBlock]
    stop_reason: str = "end_turn"
    stop_sequence: Optional[str] = None
    usage: Dict[str, int]


# ─────────────────────────── Handler with Key Rotation ───────────────────────────

async def handle_anthropic_messages(req: AnthropicRequest, request: Request) -> JSONResponse:
    global current_key

    # Build system instruction
    system_instruction = None
    if req.system:
        if isinstance(req.system, str):
            system_instruction = req.system
        elif isinstance(req.system, list):
            texts = []
            for block in req.system:
                if isinstance(block, dict):
                    text = block.get("text", "").strip()
                    if text and "x-anthropic-billing-header" not in text:
                        texts.append(text)
            if texts:
                system_instruction = "\n".join(texts)

    # Extract last user message
    last_user_text = ""
    for msg in reversed(req.messages):
        if msg.role == "user":
            if isinstance(msg.content, str):
                last_user_text = msg.content
            elif isinstance(msg.content, list):
                for block in msg.content:
                    if isinstance(block, dict) and block.get("type") == "text":
                        last_user_text = block.get("text", "")
                        break
            break

    if not last_user_text:
        return JSONResponse(status_code=400, content={"error": "No user message found"})

    # Try each key once
    attempted = []
    for _ in range(len(GEMINI_API_KEYS)):
        api_key = current_key
        attempted.append(api_key[:15] + "...")

        try:
            client = get_client(api_key)

            config = types.GenerateContentConfig(
                temperature=req.temperature,
                max_output_tokens=req.max_tokens,
                system_instruction=system_instruction
            )

            contents = [types.Content(role="user", parts=[types.Part.from_text(text=last_user_text)])]

            response = client.models.generate_content(
                model=GEMINI_MODEL,
                contents=contents,
                config=config
            )

            response_text = response.text or "Sorry, I couldn't generate a response."

            input_tokens = len((system_instruction or "").split()) + len(last_user_text.split())
            output_tokens = len(response_text.split())

            anthropic_resp = {
                "id": f"msg_{int(time.time() * 1000)}",
                "type": "message",
                "role": "assistant",
                "model": req.model or GEMINI_MODEL,
                "content": [{"type": "text", "text": response_text}],
                "stop_reason": "end_turn",
                "stop_sequence": None,
                "usage": {"input_tokens": input_tokens, "output_tokens": output_tokens}
            }

            print(f"[Gemini OK] Key: {api_key[:15]}... | Model: {GEMINI_MODEL} | Output: {len(response_text)} chars")
            return JSONResponse(content=anthropic_resp)

        except genai_errors.ClientError as e:
            error_str = str(e).lower()
            if e.code == 429 or "429" in error_str or "resource_exhausted" in error_str:
                print(f"[429 Quota] Key {api_key[:15]}... exhausted → Switching key")
                current_key = next(key_cycle)
                continue
            else:
                print(f"[ClientError] {e}")
                return JSONResponse(status_code=500, content={"error": {"message": str(e)}})

        except Exception as e:
            print(f"[Unexpected Error] {type(e).__name__}: {e}")
            return JSONResponse(status_code=500, content={"error": {"message": str(e)}})

    # All keys failed
    print(f"[FAIL] All {len(GEMINI_API_KEYS)} keys exhausted. Attempted: {attempted}")
    return JSONResponse(
        status_code=429,
        content={"error": {"message": "All Gemini API keys have reached quota limit. Try again later or add more keys."}}
    )


# ─────────────────────────── FastAPI App ───────────────────────────

app = FastAPI(title=f"Anthropic Emulator (Gemini + Multi-Key from JSON)")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/health")
def health():
    return {
        "status": "ok",
        "backend": "gemini",
        "model": GEMINI_MODEL,
        "keys_loaded": len(GEMINI_API_KEYS)
    }


@app.post("/v1/messages")
async def anthropic_messages(req: AnthropicRequest, request: Request):
    return await handle_anthropic_messages(req, request)


# ─────────────────────────── Run ───────────────────────────

if __name__ == "__main__":
    print(f"""
+--------------------------------------------------+
|  Anthropic Emulator → Gemini {GEMINI_MODEL}       |
|  Keys loaded from: {KEYS_FILE} ({len(GEMINI_API_KEYS)} keys) |
+--------------------------------------------------+
|  URL     : http://localhost:{PORT}                  |
+--------------------------------------------------+
""")
    uvicorn.run(app, host="0.0.0.0", port=PORT)