import requests
import json
import os
import sys
import difflib
import time

# Platform-aware non-blocking stdin burst check
if sys.platform == "win32":
    import msvcrt
    def _stdin_has_data():
        return msvcrt.kbhit()
else:
    import select
    def _stdin_has_data():
        return bool(select.select([sys.stdin], [], [], 0)[0])


class CodeAssistant:
    def __init__(self, api_url="http://localhost:8080/v1/messages"):
        self.api_url = api_url
        self.current_file = None
        self.headers = {"Content-Type": "application/json"}
        self.pasted_contexts = []  # list of {"content": str, "note": str}

    # ─────────────────────────── file helpers ────────────────────────────

    def set_file(self, file_path):
        if os.path.exists(file_path):
            self.current_file = file_path
            print(f"Working file set to: {self.current_file}")
        else:
            print(f"Error: File '{file_path}' not found.")

    def read_current_file(self):
        if not self.current_file:
            return None
        try:
            with open(self.current_file, "r", encoding="utf-8") as f:
                return f.read()
        except Exception as e:
            print(f"Error reading file: {e}")
            return None

    def write_to_file(self, content):
        if not self.current_file:
            return
        try:
            with open(self.current_file, "w", encoding="utf-8") as f:
                f.write(content)
            print(f"Successfully updated '{self.current_file}'.")
        except Exception as e:
            print(f"Error writing to file: {e}")

    # ─────────────────────── markdown / backtick cleaner ─────────────────

    def clean_markdown(self, text):
        """Strip ALL triple-backtick fences from the text."""
        text = text.strip()
        lines = text.splitlines()
        cleaned = []
        inside_fence = False
        for line in lines:
            if line.strip().startswith("```"):
                inside_fence = not inside_fence
                continue  # skip the fence line itself
            cleaned.append(line)
        return "\n".join(cleaned).strip()

    # ──────────────────────── explicit paste mode ─────────────────────────

    def _collect_paste(self):
        """
        Burst-read paste: the user types /paste, pastes freely, presses Enter.
        We read the first line with input(), then drain any remaining lines that
        arrive in the same burst (buffered in stdin) with a short timeout.
        When the buffer goes quiet the paste is complete – no END sentinel needed.
        """
        print("\n╔══════════════════════════════════════════╗")
        print("║  📋  PASTE MODE  –  paste freely + Enter  ║")
        print("╚══════════════════════════════════════════╝")

        lines = []

        # Read the first line (blocks until user pastes)
        try:
            first = sys.stdin.readline()
            if first:
                lines.append(first.rstrip("\n"))
        except EOFError:
            return ""

        # Drain the rest of the burst: keep reading while data arrives within 80 ms
        deadline = time.time() + 0.08
        while True:
            remaining = deadline - time.time()
            if remaining <= 0:
                break
            if _stdin_has_data():
                try:
                    line = sys.stdin.readline()
                    if not line:
                        break
                    lines.append(line.rstrip("\n"))
                    deadline = time.time() + 0.08  # reset window on each new line
                except EOFError:
                    break
            else:
                time.sleep(0.005)

        return "\n".join(lines)

    def handle_paste(self, text: str):
        """Show a one-line summary, ask for a note, offer discard, then store it."""
        if not text.strip():
            print("  (empty paste – nothing saved)")
            return

        count = len(self.pasted_contexts) + 1
        lines = text.splitlines()

        print(f"\n  📋 Paste {count} captured — {len(lines)} lines, {len(text)} chars")

        action = input("  [s]ave / [d]iscard  (Enter = save): ").strip().lower()
        if action in ("d", "discard"):
            print("  ✗ Paste discarded.")
            return

        note = input("  Note (or Enter to skip): ").strip()
        self.pasted_contexts.append({"content": text, "note": note or "(no note)"})
        print(f"  ✅ Paste {count} saved. /ctx {count} to view · /ctx del {count} to remove\n")

    # ──────────────────────── context manager ────────────────────────────

    def _manage_contexts(self, args: str = ""):
        """
        /ctx          – list all pastes with index + note
        /ctx <N>      – show full content of paste N
        /ctx del <N>  – delete paste N
        /ctx note <N> – edit the note of paste N
        """
        if not self.pasted_contexts:
            print("  No pasted contexts stored.")
            return

        # /ctx del <N>
        if args.startswith("del "):
            try:
                n = int(args.split()[1]) - 1
                removed = self.pasted_contexts.pop(n)
                lines_count = len(removed["content"].splitlines())
                print(f"  🗑  Paste {n+1} deleted ({lines_count} lines, note: {removed['note']})")
            except (IndexError, ValueError):
                print("  Usage: /ctx del <number>")
            return

        # /ctx note <N>
        if args.startswith("note "):
            try:
                n = int(args.split()[1]) - 1
                ctx = self.pasted_contexts[n]
                print(f"  Current note: {ctx['note']}")
                new_note = input("  New note (or Enter to keep): ").strip()
                if new_note:
                    ctx["note"] = new_note
                    print(f"  ✅ Note updated.")
            except (IndexError, ValueError):
                print("  Usage: /ctx note <number>")
            return

        # /ctx <N>  – show full content
        if args.strip().isdigit():
            n = int(args.strip()) - 1
            if 0 <= n < len(self.pasted_contexts):
                ctx = self.pasted_contexts[n]
                lines = ctx["content"].splitlines()
                print(f"\n  ┌─ Paste {n+1}  Note: {ctx['note']}  ({len(lines)} lines) ─┐")
                for ln in ctx["content"].splitlines():
                    print(f"  │ {ln}")
                print(f"  └{'─'*44}┘")
            else:
                print(f"  No paste #{int(args.strip())}.")
            return

        # /ctx  – list all
        print(f"\n  {'#':<4} {'Lines':<7} {'Chars':<7} Note")
        print(f"  {'─'*4} {'─'*7} {'─'*7} {'─'*20}")
        for i, ctx in enumerate(self.pasted_contexts, 1):
            lines = ctx["content"].splitlines()
            print(f"  {i:<4} {len(lines):<7} {len(ctx['content']):<7} {ctx['note']}")
        print(f"\n  /ctx <N> to view  │  /ctx del <N> to delete  │  /ctx note <N> to rename")

    # ──────────────────────── context block builder ───────────────────────

    def _build_context_block(self) -> str:
        if not self.pasted_contexts:
            return ""
        parts = ["\n\n--- ADDITIONAL CONTEXT FROM USER ---"]
        for i, ctx in enumerate(self.pasted_contexts, 1):
            parts.append(f"\n[Context {i}] Note: {ctx['note']}\n{ctx['content']}")
        parts.append("--- END OF ADDITIONAL CONTEXT ---")
        return "\n".join(parts)

    # ─────────────────────── AI clarifying questions ─────────────────────

    def ask_clarifying_questions(self, instructions: str, file_content: str) -> str:
        """Send instructions + pasted contexts + file to AI; let it decide if it needs more info."""
        print("\n⏳ Thinking if I need more info...")
        context_block = self._build_context_block()
        payload = {
            "model": "claude-3-opus",
            "max_tokens": 512,
            "system": (
                "You are a coding assistant reviewing an edit request, optionally some pasted context, "
                "and a full file.\n"
                "Read everything carefully, then decide:\n\n"
                "Return exactly NO_QUESTIONS only when ALL of these are true:\n"
                "  - The instruction targets a specific, named thing (a function, line, variable, error message)\n"
                "  - The desired outcome is unambiguous (e.g. \'rename X to Y\', \'fix the KeyError on line 42\')\n"
                "  - No reasonable interpretation would lead to a different edit\n\n"
                "Otherwise ask 1 to 3 SHORT, specific questions. You MUST ask questions when:\n"
                "  - The instruction is general or vague (e.g. \'improve\', \'fix\', \'refactor\', \'clean up\')\n"
                "  - Multiple functions or areas could be the target and the user hasn\'t specified\n"
                "  - The desired style, approach, or scope is not stated\n\n"
                "IMPORTANT: If pasted context is present, it is the PRIMARY focus — "
                "base your questions on THAT code, not the rest of the file.\n"
                "Do NOT ask for info already visible in the instructions or pasted context.\n"
                "Return ONLY the numbered questions or NO_QUESTIONS — nothing else."
            ),
            "messages": [{"role": "user", "content": (
                f"INSTRUCTIONS:\n{instructions}"
                f"{context_block}"
                f"\n\nFULL FILE (for reference):\n{file_content}"
            )}],
        }
        try:
            response = requests.post(
                self.api_url, headers=self.headers, data=json.dumps(payload), timeout=30
            )
            response.raise_for_status()
            result = response.json()
            questions_text = ""
            if "content" in result and isinstance(result["content"], list):
                questions_text = "".join(
                    p.get("text", "") for p in result["content"] if "text" in p
                )
            elif "choices" in result:
                questions_text = result["choices"][0]["message"]["content"]
            text = questions_text.strip()
            if text.startswith("NO_QUESTIONS"):
                print("  ✅ Instructions are clear, proceeding directly.")
                return ""
            return text
        except Exception as e:
            print(f"  (Could not fetch questions: {e})")
            return ""

    def collect_answers(self, questions_text: str) -> str:
        """Print each question and collect answers; Enter = skip.
        Returns Q+A pairs so the edit prompt always has full context."""
        if not questions_text:
            return ""
        lines = [ln.strip() for ln in questions_text.splitlines() if ln.strip()]
        pairs = []
        print("\n🤔 The AI has a few quick questions (press Enter to skip any):")
        for line in lines:
            ans = input(f"  {line}\n  ➜ ").strip()
            pairs.append(f"Q: {line}\nA: {ans if ans else '(skipped)'}")
        return "\n\nCLARIFICATIONS (Q&A):\n" + "\n\n".join(pairs)

    # ──────────────────────────── diff preview ───────────────────────────

    def show_diff(self, original: str, updated: str):
        orig_lines = original.splitlines(keepends=True)
        upd_lines  = updated.splitlines(keepends=True)
        diff = list(difflib.unified_diff(orig_lines, upd_lines,
                                         fromfile="original", tofile="updated", n=2))
        if not diff:
            print("\n  (No changes detected in the diff)")
            return

        RED, GREEN, CYAN, RESET = "\033[91m", "\033[92m", "\033[96m", "\033[0m"
        added   = sum(1 for l in diff if l.startswith("+") and not l.startswith("+++"))
        removed = sum(1 for l in diff if l.startswith("-") and not l.startswith("---"))

        print(f"\n{'─'*40}")
        print(f"  📊 DIFF PREVIEW  (+{added} lines / -{removed} lines)")
        print(f"{'─'*40}")
        for line in diff:
            if   line.startswith("@@"): print(f"{CYAN}{line}{RESET}",  end="")
            elif line.startswith("+"):  print(f"{GREEN}{line}{RESET}", end="")
            elif line.startswith("-"):  print(f"{RED}{line}{RESET}",   end="")
            else:                       print(line, end="")
        print(f"\n{'─'*40}\n")

    # ──────────────────────────── main edit ──────────────────────────────

    def edit(self, instructions):
        file_content = self.read_current_file()
        if file_content is None:
            print("No file selected. Use '/file <path>' to set one.")
            return

        # Step 1 – clarifying questions (AI sees file + instructions)
        questions      = self.ask_clarifying_questions(instructions, file_content)
        clarifications = self.collect_answers(questions)

        # Step 2 – build full prompt
        context_block = self._build_context_block()
        system_prompt = (
            "You are a precise coding assistant. Your task is to edit the provided code "
            "based on the user's instructions. You MUST return the ENTIRE updated file "
            "content from start to finish. Do not omit any parts. "
            "Return ONLY the raw code without any explanations or markdown code blocks (no ```)."
        )
        user_content = (
            f"INSTRUCTIONS:\n{instructions}"
            f"{clarifications}"
            f"\n\nFILE TO EDIT ({self.current_file}):\n{file_content}"
            f"{context_block}"
        )

        payload = {
            "model": "claude-3-opus",
            "max_tokens": 8192,
            "system": system_prompt,
            "messages": [{"role": "user", "content": user_content}],
        }

        print(f"\n⏳ Sending edit request to AI for: {self.current_file} ...")

        try:
            response = requests.post(
                self.api_url, headers=self.headers, data=json.dumps(payload), timeout=120
            )
            response.raise_for_status()
            result = response.json()

            updated_code = ""
            if "content" in result and isinstance(result["content"], list):
                updated_code = "".join(
                    p.get("text", "")
                    for p in result["content"]
                    if p.get("type") == "text" or "text" in p
                )
            elif "choices" in result:
                updated_code = result["choices"][0]["message"]["content"]
            elif "message" in result and "content" in result["message"]:
                updated_code = result["message"]["content"]
            else:
                print("Error: Could not find content in API response.")
                return

            if not updated_code:
                print("Warning: AI returned an empty response.")
                return

            final_code = self.clean_markdown(updated_code)

            # Step 3 – show diff then confirm
            self.show_diff(file_content, final_code)
            confirm = input("  Apply these changes? [Y/n]: ").strip().lower()
            if confirm in ("", "y", "yes"):
                self.write_to_file(final_code)
                if self.pasted_contexts:
                    self.pasted_contexts.clear()
                    print("  🗑  Pasted contexts cleared after edit.")
            else:
                print("  ✗ Edit cancelled – file unchanged.")

        except Exception as e:
            print(f"An error occurred: {e}")

    # ──────────────────────────── REPL loop ──────────────────────────────

    def _print_header(self):
        ctx_count = len(self.pasted_contexts)
        ctx_label = f" [{ctx_count} ctx]" if ctx_count else ""
        print("\n" + "=" * 46)
        print("   🚀  INTERACTIVE AI CODE EDITOR" + ctx_label)
        print("=" * 46)
        print("Commands:")
        print("  /file <path>   – Set/change the working file")
        print("  /paste         – Paste freely then press Enter")
        print("  /show          – Preview current file content")
        print("  /ctx [N/del N/note N] – View/delete/rename pastes")
        print("  /clear         – Clear pasted contexts")
        print("  /help          – Show these commands")
        print("  /exit          – Close the editor")
        print("  [prompt]       – Edit the current file with AI")
        print("=" * 46)

    def run(self):
        self._print_header()

        while True:
            try:
                prompt_label = self.current_file or "No File"
                user_input = input(f"\n[{prompt_label}] > ").strip()
                if not user_input:
                    continue

                if user_input.startswith("/"):
                    parts = user_input[1:].split(maxsplit=1)
                    cmd  = parts[0].lower()
                    args = parts[1] if len(parts) > 1 else ""

                    if cmd in ("exit", "quit"):
                        print("Exiting. Happy coding!")
                        break

                    elif cmd == "file":
                        if args:
                            self.set_file(args)
                        else:
                            print(f"Current file: {self.current_file}")

                    elif cmd == "paste":
                        text = self._collect_paste()
                        self.handle_paste(text)

                    elif cmd == "show":
                        content = self.read_current_file()
                        if content:
                            print("\n--- FILE CONTENT ---")
                            print(content)
                            print("--- END OF FILE ---")
                        else:
                            print("No file selected or file is empty.")

                    elif cmd == "ctx":
                        self._manage_contexts(args)


                    elif cmd == "clear":
                        self.pasted_contexts.clear()
                        print("Pasted contexts cleared.")

                    elif cmd == "help":
                        self._print_header()

                    else:
                        print(f"Unknown command: '/{cmd}'. Type '/help' for options.")

                else:
                    self.edit(user_input)

            except KeyboardInterrupt:
                print("\nType '/exit' to quit.")
            except EOFError:
                break


if __name__ == "__main__":
    assistant = CodeAssistant()
    if len(sys.argv) > 1:
        assistant.set_file(sys.argv[1])
    assistant.run()