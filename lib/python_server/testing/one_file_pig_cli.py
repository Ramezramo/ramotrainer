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
                continue
            cleaned.append(line)
        return "\n".join(cleaned).strip()

    # ──────────────────────── explicit paste mode ─────────────────────────

    def _collect_paste(self):
        print("\n╔══════════════════════════════════════════╗")
        print("║  📋  PASTE MODE  –  paste freely + Enter  ║")
        print("╚══════════════════════════════════════════╝")

        lines = []
        try:
            first = sys.stdin.readline()
            if first:
                lines.append(first.rstrip("\n"))
        except EOFError:
            return ""

        deadline = time.time() + 0.08
        while True:
            if time.time() > deadline:
                break
            if _stdin_has_data():
                try:
                    line = sys.stdin.readline()
                    if not line:
                        break
                    lines.append(line.rstrip("\n"))
                    deadline = time.time() + 0.08
                except EOFError:
                    break
            else:
                time.sleep(0.005)

        return "\n".join(lines)

    def handle_paste(self, text: str):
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
        if not self.pasted_contexts:
            print("  No pasted contexts stored.")
            return

        if args.startswith("del "):
            try:
                n = int(args.split()[1]) - 1
                removed = self.pasted_contexts.pop(n)
                print(f"  🗑  Paste {n+1} deleted ({len(removed['content'].splitlines())} lines, note: {removed['note']})")
            except (IndexError, ValueError):
                print("  Usage: /ctx del <number>")
            return

        if args.startswith("note "):
            try:
                n = int(args.split()[1]) - 1
                ctx = self.pasted_contexts[n]
                print(f"  Current note: {ctx['note']}")
                new_note = input("  New note (or Enter to keep): ").strip()
                if new_note:
                    ctx["note"] = new_note
                    print("  ✅ Note updated.")
            except (IndexError, ValueError):
                print("  Usage: /ctx note <number>")
            return

        if args.strip().isdigit():
            n = int(args.strip()) - 1
            if 0 <= n < len(self.pasted_contexts):
                ctx = self.pasted_contexts[n]
                lines = ctx["content"].splitlines()
                print(f"\n  ┌─ Paste {n+1}  Note: {ctx['note']}  ({len(lines)} lines) ─┐")
                for ln in lines:
                    print(f"  │ {ln}")
                print(f"  └{'─'*44}┘")
            else:
                print(f"  No paste #{int(args.strip())}.")
            return

        print(f"\n  {'#':<4} {'Lines':<7} {'Chars':<7} Note")
        print(f"  {'─'*4} {'─'*7} {'─'*7} {'─'*20}")
        for i, ctx in enumerate(self.pasted_contexts, 1):
            print(f"  {i:<4} {len(ctx['content'].splitlines()):<7} {len(ctx['content']):<7} {ctx['note']}")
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
                "  - The desired outcome is unambiguous (e.g. 'rename X to Y', 'fix the KeyError on line 42')\n"
                "  - No reasonable interpretation would lead to a different edit\n\n"
                "Otherwise ask 1 to 3 SHORT, specific questions. You MUST ask questions when:\n"
                "  - The instruction is general or vague (e.g. 'improve', 'fix', 'refactor', 'clean up')\n"
                "  - Multiple functions or areas could be the target and the user hasn't specified\n"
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
            response = requests.post(self.api_url, headers=self.headers,
                                     data=json.dumps(payload), timeout=30)
            response.raise_for_status()
            result = response.json()
            text = ""
            if "content" in result and isinstance(result["content"], list):
                text = "".join(p.get("text", "") for p in result["content"] if "text" in p)
            elif "choices" in result:
                text = result["choices"][0]["message"]["content"]
            text = text.strip()
            if text.startswith("NO_QUESTIONS"):
                print("  ✅ Instructions are clear, proceeding directly.")
                return ""
            return text
        except Exception as e:
            print(f"  (Could not fetch questions: {e})")
            return ""

    def collect_answers(self, questions_text: str) -> str:
        if not questions_text:
            return ""
        lines = [ln.strip() for ln in questions_text.splitlines() if ln.strip()]
        pairs = []
        print("\n🤔 The AI has a few quick questions (press Enter to skip any):")
        for line in lines:
            ans = input(f"  {line}\n  ➜ ").strip()
            pairs.append(f"Q: {line}\nA: {ans if ans else '(skipped)'}")
        return "\n\nCLARIFICATIONS (Q&A):\n" + "\n\n".join(pairs)

    # ────────────────────────────── plan ─────────────────────────────────

    def _get_plan_steps(self, instructions: str, file_content: str,
                        clarifications: str, context_block: str) -> list[dict]:
        """
        Ask the AI to break the work into at most 3 sequential steps.
        Returns a list of step dicts: {"title": str, "target": str, "why": str}
        """
        print("\n⏳ Building step-by-step plan...")
        payload = {
            "model": "claude-3-opus",
            "max_tokens": 1024,
            "system": (
                "You are a coding assistant. Your ONLY job is to break the user's EXACT instruction "
                "into at most 3 sequential steps.\n\n"
                "STRICT RULES — violating any of these is a failure:\n"
                "- Every step MUST directly serve the user's instruction. "
                "Do NOT add improvements, refactors, cleanups, or anything not explicitly asked for.\n"
                "- Do NOT invent work. If the user said 'add X', the steps are only about adding X.\n"
                "- Steps must be ordered so earlier ones don't break later ones.\n"
                "- Use as few steps as needed — if one step covers it, use one.\n\n"
                "Each step object has exactly 3 keys:\n"
                '  "title"  – short verb phrase describing the change (e.g. "Add Y/E/R/N prompt in `edit`")\n'
                '  "target" – exact function or block being touched (e.g. "`edit()` method, plan confirmation block")\n'
                '  "why"    – one sentence tying it back to the user\'s instruction (e.g. "Required by the instruction to support plan editing")\n\n'
                "Return ONLY a JSON array. No intro, no markdown, no explanation."
            ),
            "messages": [{"role": "user", "content": (
                f"INSTRUCTIONS:\n{instructions}"
                f"{clarifications}"
                f"{context_block}"
                f"\n\nFILE ({self.current_file}):\n{file_content}"
            )}],
        }
        try:
            response = requests.post(self.api_url, headers=self.headers,
                                     data=json.dumps(payload), timeout=30)
            response.raise_for_status()
            result = response.json()
            text = ""
            if "content" in result and isinstance(result["content"], list):
                text = "".join(p.get("text", "") for p in result["content"] if "text" in p)
            elif "choices" in result:
                text = result["choices"][0]["message"]["content"]

            text = text.strip().replace("```json", "").replace("```", "").strip()
            steps = json.loads(text)
            if (isinstance(steps, list)
                    and all(isinstance(s, dict) and "title" in s for s in steps)):
                return steps[:3]
            # fallback: wrap plain strings if AI ignored format
            if isinstance(steps, list) and all(isinstance(s, str) for s in steps):
                return [{"title": s, "target": "—", "why": "—"} for s in steps[:3]]
            return [{"title": "Single-step edit", "target": self.current_file, "why": "Could not parse plan"}]
        except Exception as e:
            return [{"title": "Single-step edit", "target": self.current_file, "why": str(e)}]

    # ──────────────────────── plan confirmation loop ─────────────────────

    def _show_plan(self, steps: list[dict]):
        total = len(steps)
        print(f"\n{'─'*56}")
        print(f"  📋 PLAN  ({total} step{'s' if total > 1 else ''})")
        print(f"{'─'*56}")
        for i, step in enumerate(steps, 1):
            title  = step.get("title",  "(no title)")
            target = step.get("target", "—")
            why    = step.get("why",    "—")
            print(f"\n  Step {i} — {title}")
            print(f"    📍 Where : {target}")
            print(f"    💡 Why   : {why}")
        print(f"\n{'─'*56}")

    def _edit_plan_manually(self, steps: list[dict]) -> list[dict]:
        """Let the user modify, delete, or add steps interactively."""
        print("\n  ✏️  EDIT PLAN  (Enter to keep a field, DELETE on title to remove the step)")
        new_steps = []
        for i, step in enumerate(steps, 1):
            print(f"\n  ── Step {i} ──")
            print(f"    Title  : {step.get('title','')}")
            print(f"    Where  : {step.get('target','')}")
            print(f"    Why    : {step.get('why','')}")

            title = input("  Title  (Enter=keep, DELETE=remove step): ").strip()
            if title.upper() == "DELETE":
                print(f"  🗑  Step {i} removed.")
                continue

            target = input("  Where  (Enter=keep): ").strip()
            why    = input("  Why    (Enter=keep): ").strip()

            new_steps.append({
                "title":  title  or step.get("title",  ""),
                "target": target or step.get("target", ""),
                "why":    why    or step.get("why",    ""),
            })

        # Allow adding new steps
        while len(new_steps) < 3:
            print(f"\n  ── Add step {len(new_steps)+1} (Enter to stop) ──")
            title = input("  Title : ").strip()
            if not title:
                break
            target = input("  Where : ").strip()
            why    = input("  Why   : ").strip()
            new_steps.append({"title": title, "target": target, "why": why})

        if not new_steps:
            print("  ⚠ All steps removed — keeping original plan.")
            return steps

        return new_steps[:3]

    def _regenerate_plan(self, instructions: str, file_content: str,
                         clarifications: str, context_block: str,
                         prev_steps: list[dict]) -> list[dict]:
        """Ask the AI to regenerate the plan, optionally with user guidance."""
        guidance = input(
            "\n  💬 Any guidance for the AI? (Enter to skip): "
        ).strip()

        regen_instructions = instructions
        if guidance:
            regen_instructions += f"\n\nUSER GUIDANCE FOR PLAN:\n{guidance}"

        prev_plan_note = (
            "\n\nPREVIOUS PLAN (the user was not satisfied with this, generate a better one):\n"
            + "\n".join(
                f"{i+1}. {s.get('title','')} — {s.get('target','')} — {s.get('why','')}"
                for i, s in enumerate(prev_steps)
            )
        )

        return self._get_plan_steps(
            regen_instructions + prev_plan_note,
            file_content, clarifications, context_block
        )

    def _confirm_plan(self, steps: list[dict], instructions: str, file_content: str,
                      clarifications: str, context_block: str) -> list[dict] | None:
        """
        Show the plan and loop until the user confirms, edits, or regenerates it.
        Returns the final confirmed steps list, or None if cancelled.
        """
        while True:
            self._show_plan(steps)
            print("\n  [Y] Proceed   [E] Edit manually   [R] Regenerate   [N] Cancel")
            choice = input("  ➜ ").strip().lower()

            if choice in ("", "y", "yes"):
                return steps
            elif choice in ("e", "edit"):
                steps = self._edit_plan_manually(steps)
            elif choice in ("r", "regen", "regenerate"):
                steps = self._regenerate_plan(
                    instructions, file_content, clarifications, context_block, steps
                )
            elif choice in ("n", "no"):
                return None
            else:
                print("  Please choose Y, E, R, or N.")

    # ──────────────── single-step AI edit (targeted) ─────────────────────

    def _extract_target_section(self, file_content: str, target: str) -> tuple[str, int, int] | None:
        """
        Find the lines in file_content that best match the target description.
        Returns (section_text, start_line, end_line) or None if not found.
        Uses the AI to identify the exact line range.
        """
        payload = {
            "model": "claude-3-opus",
            "max_tokens": 128,
            "system": (
                "You are a code navigation assistant. Given a file and a target description, "
                "return ONLY a JSON object with the line numbers of the section to edit.\n"
                'Format: {"start": <1-based line number>, "end": <1-based line number>}\n'
                "Choose the tightest range that fully covers the target. No explanation, just JSON."
            ),
            "messages": [{"role": "user", "content": (
                f"TARGET: {target}\n\nFILE (with line numbers):\n"
                + "\n".join(f"{i+1}: {l}" for i, l in enumerate(file_content.splitlines()))
            )}],
        }
        try:
            response = requests.post(self.api_url, headers=self.headers,
                                     data=json.dumps(payload), timeout=30)
            response.raise_for_status()
            result = response.json()
            text = ""
            if "content" in result and isinstance(result["content"], list):
                text = "".join(p.get("text", "") for p in result["content"] if "text" in p)
            elif "choices" in result:
                text = result["choices"][0]["message"]["content"]
            text = text.strip().replace("```json", "").replace("```", "").strip()
            coords = json.loads(text)
            start = max(1, int(coords["start"])) - 1  # convert to 0-based
            end   = min(len(file_content.splitlines()), int(coords["end"]))
            lines = file_content.splitlines()
            section = "\n".join(lines[start:end])
            return section, start, end
        except Exception:
            return None

    def _apply_step(self, step: dict, step_num: int, total_steps: int,
                    file_content: str, original_instructions: str,
                    clarifications: str, context_block: str) -> str | None:
        """
        Apply a single plan step to file_content.
        For large files: extracts only the target section, edits it, splices back.
        Returns the updated full file string, or None on failure.
        """
        title  = step.get("title",  "")
        target = step.get("target", "")
        why    = step.get("why",    "")
        step_desc = f"{title}\n    Where: {target}\n    Why  : {why}"

        print(f"\n⏳ Applying step {step_num}/{total_steps}: {title[:60]}{'...' if len(title) > 60 else ''}")

        # ── decide strategy based on file size ──
        LARGE_FILE_THRESHOLD = 6000  # characters
        use_section_mode = len(file_content) > LARGE_FILE_THRESHOLD

        if use_section_mode:
            print(f"  📐 Large file ({len(file_content)}c) — extracting target section...")
            result = self._extract_target_section(file_content, target)
            if result is None:
                print("  ⚠ Could not locate target section — falling back to full-file mode.")
                use_section_mode = False
            else:
                section_text, start_line, end_line = result
                print(f"  📐 Editing lines {start_line+1}–{end_line} ({len(section_text)}c)")

        # ── build the edit prompt ──
        if use_section_mode:
            system_prompt = (
                "You are a precise coding assistant editing ONE section of a file.\n"
                "Return ONLY the edited section — not the whole file.\n"
                "Do not add explanation, markdown, or backtick fences.\n"
                "Preserve indentation and surrounding code style exactly."
            )
            user_content = (
                f"OVERALL GOAL:\n{original_instructions}"
                f"{clarifications}"
                f"{context_block}"
                f"\n\nSTEP TO APPLY ({step_num}/{total_steps}):\n{step_desc}"
                f"\n\nEDIT ONLY THIS SECTION (lines {start_line+1}–{end_line}):\n{section_text}"
            )
        else:
            system_prompt = (
                "You are a precise coding assistant executing ONE step of an approved plan.\n"
                "CRITICAL: Apply ONLY what this step describes. Do NOT fix, improve, refactor, "
                "or touch anything outside the step's stated target — even if you notice issues.\n"
                "Return the ENTIRE file from start to finish.\n"
                "Return ONLY raw code. No explanations, no markdown, no backtick fences."
            )
            user_content = (
                f"OVERALL GOAL:\n{original_instructions}"
                f"{clarifications}"
                f"{context_block}"
                f"\n\nCURRENT STEP ({step_num}/{total_steps}):\n{step_desc}"
                f"\n\nCURRENT FILE STATE ({self.current_file}):\n{file_content}"
            )

        payload = {
            "model": "claude-3-opus",
            "max_tokens": 8192,
            "system": system_prompt,
            "messages": [{"role": "user", "content": user_content}],
        }

        try:
            response = requests.post(self.api_url, headers=self.headers,
                                     data=json.dumps(payload), timeout=120)
            response.raise_for_status()
            result = response.json()

            stop_reason   = result.get("stop_reason") or result.get("finish_reason", "?")
            input_tokens  = result.get("usage", {}).get("input_tokens", "?")
            output_tokens = result.get("usage", {}).get("output_tokens", "?")
            print(f"  🔍 API: stop={stop_reason}  in={input_tokens}tok  out={output_tokens}tok")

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

            if not updated_code:
                print("  ⚠ Warning: AI returned an empty response.")
                return None

            cleaned = self.clean_markdown(updated_code)
            if not cleaned:
                print("  ⚠ clean_markdown() produced empty output — using raw response.")
                cleaned = updated_code.strip()

            # ── splice section back into full file ──
            if use_section_mode:
                lines = file_content.splitlines()
                new_section_lines = cleaned.splitlines()
                final_lines = lines[:start_line] + new_section_lines + lines[end_line:]
                final = "\n".join(final_lines)
            else:
                final = cleaned

            orig_len  = len(file_content.strip())
            final_len = len(final.strip())
            print(f"  🔍 Sizes: original={orig_len}c  result={final_len}c  delta={final_len - orig_len:+d}c")

            return final
        except Exception as e:
            print(f"  ✗ Error during step {step_num}: {e}")
            return None

    # ──────────────── improvement check after all steps ──────────────────

    def _check_improvements(self, original_instructions: str, file_content: str,
                             clarifications: str, context_block: str) -> str:
        """
        After all steps are done, ask the AI if there are further improvements
        worth making. Returns a suggestion string, or empty string if none.
        """
        print("\n⏳ Checking for further improvements...")
        payload = {
            "model": "claude-3-opus",
            "max_tokens": 512,
            "system": (
                "You are a senior code reviewer. The user just finished a multi-step edit.\n"
                "Review the final file and the original goal. Identify up to 3 concrete improvements "
                "that would make the code better (robustness, clarity, edge cases, style, etc.).\n"
                "If the code looks complete and solid, return exactly: NO_IMPROVEMENTS\n"
                "Otherwise return a short numbered list of improvement suggestions.\n"
                "Do NOT rewrite the code. Just describe what could be improved and why."
            ),
            "messages": [{"role": "user", "content": (
                f"ORIGINAL GOAL:\n{original_instructions}"
                f"{clarifications}"
                f"{context_block}"
                f"\n\nFINAL FILE ({self.current_file}):\n{file_content}"
            )}],
        }
        try:
            response = requests.post(self.api_url, headers=self.headers,
                                     data=json.dumps(payload), timeout=30)
            response.raise_for_status()
            result = response.json()
            text = ""
            if "content" in result and isinstance(result["content"], list):
                text = "".join(p.get("text", "") for p in result["content"] if "text" in p)
            elif "choices" in result:
                text = result["choices"][0]["message"]["content"]
            text = text.strip()
            if text.startswith("NO_IMPROVEMENTS"):
                return ""
            return text
        except Exception as e:
            return f"(Could not check improvements: {e})"

    # ──────────────────────── diff preview ───────────────────────────────

    def show_diff(self, original: str, updated: str) -> bool:
        """Returns True if there are changes, False if identical."""
        orig_lines = original.splitlines(keepends=True)
        upd_lines  = updated.splitlines(keepends=True)
        diff = list(difflib.unified_diff(orig_lines, upd_lines,
                                         fromfile="original", tofile="updated", n=2))
        if not diff:
            return False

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
        return True

    # ──────────────────────────── main edit ──────────────────────────────

    def edit(self, instructions):
        file_content = self.read_current_file()
        if file_content is None:
            print("No file selected. Use '/file <path>' to set one.")
            return

        # Step 1 – clarifying questions
        questions      = self.ask_clarifying_questions(instructions, file_content)
        clarifications = self.collect_answers(questions)
        context_block  = self._build_context_block()

        # Step 2 – get plan steps (max 3)
        steps = self._get_plan_steps(instructions, file_content, clarifications, context_block)

        steps = self._confirm_plan(
            steps, instructions, file_content, clarifications, context_block
        )
        if steps is None:
            print("  ✗ Cancelled.")
            return

        total = len(steps)

        # Step 3 – apply each step individually
        current_content = file_content
        steps_applied   = 0

        for i, step in enumerate(steps, 1):
            title  = step.get("title",  f"Step {i}")
            target = step.get("target", "—")
            why    = step.get("why",    "—")

            print(f"\n{'═'*56}")
            print(f"  🔧 STEP {i}/{total} — {title}")
            print(f"    📍 Where : {target}")
            print(f"    💡 Why   : {why}")
            print(f"{'═'*56}")

            updated_content = self._apply_step(
                step, i, total,
                current_content, instructions,
                clarifications, context_block
            )

            if updated_content is None:
                print(f"  ✗ Step {i} failed. Stopping.")
                break

            has_changes = self.show_diff(current_content, updated_content)

            if not has_changes:
                print(f"  ⚠  Step {i}: AI returned no changes.")
                retry = input("  [R]etry step / [S]kip and continue / [A]bort  (Enter=retry): ").strip().lower()
                if retry in ("a", "abort"):
                    print("  ✗ Aborted.")
                    break
                elif retry in ("s", "skip"):
                    print(f"  ↷ Step {i} skipped — moving on.")
                    # count as a no-op but don't stop
                    if i < total:
                        continue
                    break
                else:
                    # retry
                    print(f"  🔄 Retrying step {i}...")
                    updated_content = self._apply_step(
                        step, i, total,
                        current_content, instructions,
                        clarifications, context_block
                    )
                    if updated_content is None:
                        print(f"  ✗ Retry failed. Stopping.")
                        break
                    has_changes = self.show_diff(current_content, updated_content)
                    if not has_changes:
                        print(f"  ⚠  Still no changes after retry. Skipping step {i}.")
                        if i < total:
                            continue
                        break

            confirm = input(f"  Apply step {i}/{total}? [Y/n]: ").strip().lower()
            if confirm in ("n", "no"):
                print(f"  ✗ Step {i} skipped. Stopping.")
                break

            self.write_to_file(updated_content)
            current_content = updated_content
            steps_applied += 1

            if i < total:
                cont = input(f"\n  Continue to step {i+1}? [Y/n]: ").strip().lower()
                if cont in ("n", "no"):
                    print(f"  ✓ Stopped after step {i}. File saved.")
                    break

        if steps_applied == 0:
            print("\n  ✗ No steps were applied – file unchanged.")
            return

        print(f"\n  ✅ {steps_applied}/{total} step(s) applied.")

        # Step 4 – improvement check
        suggestions = self._check_improvements(
            instructions, current_content, clarifications, context_block
        )

        if suggestions:
            print(f"\n{'─'*46}")
            print("  💡 SUGGESTED IMPROVEMENTS")
            print(f"{'─'*46}")
            for line in suggestions.splitlines():
                print(f"  {line}")
            print(f"{'─'*46}")
            apply_imp = input("\n  Apply these improvements now? [Y/n]: ").strip().lower()
            if apply_imp not in ("n", "no"):
                self.edit(f"Apply the following improvements to the file:\n{suggestions}")
                return
        else:
            print("\n  🎉 Code looks solid — no further improvements suggested.")

        if self.pasted_contexts:
            self.pasted_contexts.clear()
            print("  🗑  Pasted contexts cleared after edit.")

    # ──────────────────────────── REPL loop ──────────────────────────────

    def _print_header(self):
        ctx_count = len(self.pasted_contexts)
        ctx_label = f" [{ctx_count} ctx]" if ctx_count else ""
        print("\n" + "=" * 46)
        print("   🚀  INTERACTIVE AI CODE EDITOR" + ctx_label)
        print("=" * 46)
        print("Commands:")
        print("  /file <path>              – Set/change the working file")
        print("  /paste                    – Paste freely then press Enter")
        print("  /show                     – Preview current file content")
        print("  /ctx [N / del N / note N] – View/delete/rename pastes")
        print("  /clear                    – Clear pasted contexts")
        print("  /help                     – Show these commands")
        print("  /exit                     – Close the editor")
        print("  [prompt]                  – Edit the current file with AI")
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