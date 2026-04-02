import os
import httpx
import json
import asyncio
import re
from rich.console import Console
from rich.panel import Panel
from rich.syntax import Syntax
from rich.text import Text

console = Console()

API_URL = os.getenv("AI_API_URL", "http://localhost:8080/v1/messages")

class ProjectContextManager:
    def __init__(self, ignore_list=None):
        self.ignore_list = ignore_list if ignore_list is not None else {
            '.git', '__pycache__', '.env', 'venv', '.vscode', 'node_modules',
            'ai_cli.py'
        }

    def get_project_context(self):
        context = ""
        for root, dirs, files in os.walk("."):
            dirs[:] = [d for d in dirs if d not in self.ignore_list]
            for file in files:
                if file.endswith(('.py', '.js', '.ts', '.html', '.css', '.dart', '.json', '.md', '.txt')) and file not in self.ignore_list:
                    file_path = os.path.join(root, file)
                    try:
                        with open(file_path, 'r', encoding='utf-8') as f:
                            content = f.read()
                            context += f"\n--- FILE: {file_path} ---\n{content}\n"
                    except Exception: continue
        return context

    def get_file_content(self, file_path):
        try:
            with open(file_path, 'r', encoding='utf-8') as f:
                return f.read()
        except Exception as e:
            console.print(f"[red]❌ Error reading file {file_path}: {e}[/red]")
            return None

class AIManager:
    def __init__(self, api_url):
        self.api_url = api_url

    async def call_ai(self, prompt, context, is_full_file_mode=False, target_file=None):
        if is_full_file_mode:
            system_prompt = (
                "You are an AI developer agent. You are provided with the full content of a specific file.\n"
                "Your task is to provide the COMPLETE, UPDATED content of this file based on the user's request.\n"
                "You MUST respond with a JSON object containing 'plan' and 'full_content'.\n"
                "The 'full_content' field must contain the entire updated content of the file.\n"
                "IMPORTANT: Ensure the JSON is valid and all strings are properly escaped.\n"
                "Return ONLY the JSON response."
            )
            user_content = f"Target File: {target_file}\n\nFile Content:\n{context}\n\nTask: {prompt}"
        else:
            system_prompt = (
                "You are an AI developer agent. You have access to the project files below.\n"
                "Your goal is to assist the user by creating, editing, or deleting files.\n"
                "You MUST respond with a JSON object containing a 'plan' and an 'actions' array.\n"
                "Each action in the 'actions' array MUST be one of the following types: 'create_file', 'update_file', or 'delete_file'.\n"
                "Return ONLY the JSON response."
            )
            user_content = f"Project Context:\n{context}\n\nTask: {prompt}"

        payload = {
            "model": "claude-3-opus",
            "max_tokens": 12000, # Increased for larger files
            "system": system_prompt,
            "messages": [{"role": "user", "content": user_content}]
        }
        
        async with httpx.AsyncClient() as client:
            try:
                response = await client.post(self.api_url, json=payload, timeout=180.0)
                response.raise_for_status()
                result = response.json()
                
                content = ""
                if isinstance(result, dict):
                    if "messages" in result and isinstance(result["messages"], list) and result["messages"]:
                        last_msg = result["messages"][-1]
                        content = last_msg.get("content", str(last_msg))
                    elif "choices" in result and isinstance(result["choices"], list) and result["choices"]:
                        choice = result["choices"][0]
                        content = choice.get("message", {}).get("content", choice.get("text", ""))
                    elif "content" in result:
                        content = result["content"]
                    else:
                        content = json.dumps(result)
                else: content = str(result)

                if isinstance(content, list):
                    content = "".join([str(item.get("text", item)) if isinstance(item, dict) else str(item) for item in content])
                
                return str(content)
            except Exception as e:
                return f"Error: {str(e)}"

class FileOperationsManager:
    def _try_repair_json(self, json_str):
        json_str = json_str.strip()
        if not json_str: return json_str
        
        # If the response starts with text before the JSON block
        if "{" in json_str:
            json_str = json_str[json_str.find("{"):]
        
        # Basic attempt to close strings and brackets
        if json_str.count('"') % 2 != 0: json_str += '"'
        open_braces, close_braces = json_str.count('{'), json_str.count('}')
        open_brackets, close_brackets = json_str.count('['), json_str.count(']')
        while open_brackets > close_brackets:
            json_str += ']'
            close_brackets += 1
        while open_braces > close_braces:
            json_str += '}'
            close_braces += 1
        return json_str

    def apply_changes(self, ai_response_json, target_file=None):
        try:
            # Extract JSON from markdown if present
            json_match = re.search(r"```json\s*(.*?)\s*```", ai_response_json, re.DOTALL)
            if json_match:
                ai_response_json = json_match.group(1)
            
            try:
                response_data = json.loads(ai_response_json)
            except json.JSONDecodeError as e:
                # If it's a full-file mode and JSON failed, try to see if it's raw text
                if target_file and '"full_content"' not in ai_response_json:
                    console.print("[yellow]⚠️ AI response was not valid JSON. Attempting to extract content directly...[/yellow]")
                    # If it's not JSON, maybe it's just the file content? 
                    # But we'll try to repair it first as it's safer.
                    repaired_json = self._try_repair_json(ai_response_json)
                    try:
                        response_data = json.loads(repaired_json)
                    except:
                        console.print(f"[red]❌ Failed to parse AI response: {e}[/red]")
                        return
                else:
                    repaired_json = self._try_repair_json(ai_response_json)
                    response_data = json.loads(repaired_json)

            plan = response_data.get('plan', 'No plan provided.')
            console.print(Panel(f"[bold blue]AI Plan:[/bold blue] {plan}", title="[bold green]AI Response[/bold green]"))

            if 'full_content' in response_data and target_file:
                self._create_file(target_file, response_data['full_content'])
                return

            actions = response_data.get('actions', [])
            if not actions:
                if 'full_content' not in response_data:
                    console.print("[yellow]⚠️ No file changes detected in AI response.[/yellow]")
                return

            for action in actions:
                action_type = action.get('type')
                file_path = action.get('path')
                if not file_path: continue
                if action_type == 'create_file':
                    self._create_file(file_path, action.get('content', ''))
                elif action_type == 'update_file':
                    self._update_file(file_path, action.get('edits', []))
                elif action_type == 'delete_file':
                    self._delete_file(file_path)

        except Exception as e:
            console.print(f"[red]❌ Error applying changes: {e}[/red]")

    def _create_file(self, file_path, content):
        try:
            os.makedirs(os.path.dirname(file_path) or '.', exist_ok=True)
            with open(file_path, 'w', encoding='utf-8') as f:
                f.write(content)
            console.print(f"[green]✅ Successfully saved: {file_path}[/green]")
        except Exception as e:
            console.print(f"[red]❌ Failed to save {file_path}: {e}[/red]")

    def _update_file(self, file_path, edits):
        try:
            if not os.path.exists(file_path): return
            with open(file_path, 'r', encoding='utf-8') as f:
                content = f.read()

            for edit in edits:
                if 'find' in edit and 'replace' in edit:
                    replace_all = edit.get('all', False)
                    content = content.replace(edit['find'], edit['replace'], 0 if replace_all else 1)
                elif 'insert_at_line' in edit and 'content' in edit:
                    lines = content.splitlines(keepends=True)
                    idx = max(0, min(edit['insert_at_line'] - 1, len(lines)))
                    ins = edit['content']
                    if not ins.endswith('\n'): ins += '\n'
                    lines.insert(idx, ins)
                    content = "".join(lines)

            with open(file_path, 'w', encoding='utf-8') as f:
                f.write(content)
            console.print(f"[green]✅ Successfully updated: {file_path}[/green]")
        except Exception as e:
            console.print(f"[red]❌ Failed to update {file_path}: {e}[/red]")

    def _delete_file(self, file_path):
        try:
            if os.path.exists(file_path):
                os.remove(file_path)
                console.print(f"[green]✅ Successfully deleted: {file_path}[/green]")
        except Exception as e:
            console.print(f"[red]❌ Failed to delete {file_path}: {e}[/red]")

class CLIHandler:
    def __init__(self):
        self.context_manager = ProjectContextManager()
        self.ai_manager = AIManager(API_URL)
        self.file_manager = FileOperationsManager()

    def _clean_path(self, path):
        path = path.strip()
        if path.startswith('<') and path.endswith('>'): path = path[1:-1]
        if (path.startswith('"') and path.endswith('"')) or (path.startswith("'") and path.endswith("'")):
            path = path[1:-1]
        return path.strip()

    async def run(self):
        console.print(Panel(
            "[bold magenta]🚀 AI Developer Agent Started.[/bold magenta]\n"
            "Type 'exit' to quit. Type 'view <file_path>' to view a file.\n"
            "Type 'view_function <file_path> <function_name>' to view a specific function.",
            title="[bold cyan]Welcome[/bold cyan]"
        ))

        while True:
            try:
                user_input = console.input("\n[bold blue]🤖 What should I do? > [/bold blue]")
            except EOFError: break
            if user_input.lower() in ['exit', 'quit', 'exit()']: break
            
            if user_input.lower().startswith('view '):
                self._view_file(self._clean_path(user_input[5:]))
                continue
            
            if user_input.lower().startswith('view_function '):
                parts = user_input.split(' ', 2)
                if len(parts) == 3:
                    self._view_function(self._clean_path(parts[1]), parts[2].strip())
                continue

            if not user_input.strip(): continue

            # Detect file mention: looking for existing files in the prompt
            words = user_input.replace(',', ' ').replace(';', ' ').split()
            target_file = None
            for word in words:
                clean_word = self._clean_path(word)
                if os.path.exists(clean_word) and os.path.isfile(clean_word):
                    target_file = clean_word
                    break
            
            if target_file:
                with console.status(f"[bold green]📄 Reading {target_file}...[/bold green]"):
                    context = self.context_manager.get_file_content(target_file)
                is_full_mode = True
                console.print(f"[cyan]ℹ️ File mention detected: {target_file}. Switching to full-file mode.[/cyan]")
            else:
                with console.status("[bold green]🔍 Scanning project...[/bold green]"):
                    context = self.context_manager.get_project_context()
                is_full_mode = False

            with console.status("[bold green]🧠 Thinking...[/bold green]"):
                response = await self.ai_manager.call_ai(user_input, context, is_full_mode, target_file)
            
            if isinstance(response, str) and response.startswith("Error:"):
                console.print(f"[red]❌ {response}[/red]")
            else:
                console.print("[bold green]📝 Applying changes...[/bold green]")
                self.file_manager.apply_changes(response, target_file)

    def _view_file(self, file_path):
        try:
            if not os.path.exists(file_path): return
            with open(file_path, 'r', encoding='utf-8') as f:
                content = f.read()
            syntax = Syntax(content, "python", theme="monokai", line_numbers=True, word_wrap=True)
            console.print(Panel(syntax, title=f"[bold yellow]Viewing: {file_path}[/bold yellow]"))
        except Exception as e: console.print(f"[red]❌ Error: {e}[/red]")

    def _view_function(self, file_path, function_name):
        try:
            if not os.path.exists(file_path): return
            with open(file_path, 'r', encoding='utf-8') as f:
                content = f.read()
            pattern = r"(def\s+{}\(.*?\):.*?)(?=\n\s*def\s+|\Z)".format(re.escape(function_name))
            match = re.search(pattern, content, re.DOTALL)
            if match:
                syntax = Syntax(match.group(1).strip(), "python", theme="monokai", line_numbers=True, word_wrap=True)
                console.print(Panel(syntax, title=f"Function '{function_name}' in {file_path}"))
        except Exception as e: console.print(f"[red]❌ Error: {e}[/red]")

if __name__ == "__main__":
    cli = CLIHandler()
    asyncio.run(cli.run())