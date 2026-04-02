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
            'ai_developer_agent_enhanced.py' # Ignore the agent's own file
        }

    def get_project_context(self):
        context = ""
        for root, dirs, files in os.walk("."):
            dirs[:] = [d for d in dirs if d not in self.ignore_list]
            for file in files:
                if file.endswith((
                    '.py', '.js', '.ts', '.html', '.css', '.dart', '.json', '.md', '.txt'
                )) and file not in self.ignore_list:
                    file_path = os.path.join(root, file)
                    try:
                        with open(file_path, 'r', encoding='utf-8') as f:
                            content = f.read()
                            context += f"\n--- FILE: {file_path} ---\n{content}\n"
                    except Exception:
                        continue
        return context

class AIManager:
    def __init__(self, api_url):
        self.api_url = api_url

    async def call_ai(self, prompt, context):
        system_prompt = Text(
            "You are an AI developer agent. You have access to the project files below.\n"
            "Your goal is to assist the user by creating, editing, or deleting files.\n"
            "You MUST respond with a JSON object containing a 'plan' and an 'actions' array.\n"
            "Each action in the 'actions' array MUST be one of the following types: 'create_file', 'update_file', or 'delete_file'.\n"
            "\n"
            "For 'create_file' actions, include 'path' (string) and 'content' (string) fields.\n"
            "For 'update_file' actions, include 'path' (string) and an 'edits' array.\n"
            "Each edit in 'edits' MUST have either 'find' (string) and 'replace' (string) fields, or 'insert_at_line' (int) and 'content' (string) fields.\n"
            "Optionally, 'find'/'replace' edits can include an 'all' (boolean) field to replace all occurrences (defaults to false).\n"
            "For 'delete_file' actions, include a 'path' (string) field.\n"
            "\n"
            "Example JSON response:\n"
            "```json\n"
            "{\n"
            "    \"plan\": \"Refactor the authentication module to use OAuth2.\",\n"
            "    \"actions\": [\n"
            "        {\n"
            "            \"type\": \"create_file\",\n"
            "            \"path\": \"src/auth/oauth.py\",\n"
            "            \"content\": \"# OAuth2 implementation\n\"\n"
            "        },\n"
            "        {\n"
            "            \"type\": \"update_file\",\n"
            "            \"path\": \"src/auth/main.py\",\n"
            "            \"edits\": [\n"
            "                {\n"
            "                    \"find\": \"import old_auth\",\n"
            "                    \"replace\": \"from . import oauth\"\n"
            "                },\n"
            "                {\n"
            "                    \"insert_at_line\": 10,\n"
            "                    \"content\": \"def new_auth_flow():\n    pass\n\"\n"
            "                }\n"
            "            ]\n"
            "        },\n"
            "        {\n"
            "            \"type\": \"delete_file\",\n"
            "            \"path\": \"src/old_module.py\"\n"
            "        }\n"
            "    ]\n"
            "}\n"
            "```\n"
            "Return ONLY the JSON response, without any additional text or markdown outside the JSON block.\n"
            "If you cannot fulfill the request, return an empty JSON object: {}."
        ).plain

        payload = {
            "model": "claude-3-opus", # Or another suitable model
            "max_tokens": 8000, # Increased token limit to prevent truncation
            "system": system_prompt,
            "messages": [
                {"role": "user", "content": f"Project Context:\n{context}\n\nTask: {prompt}"}
            ]
        }
        async with httpx.AsyncClient() as client:
            try:
                response = await client.post(self.api_url, json=payload, timeout=120.0)
                response.raise_for_status() # Raise an exception for HTTP errors
                result = response.json()
                
                # Extract content from various possible API response structures
                content = ""
                if isinstance(result, dict):
                    if "messages" in result and isinstance(result["messages"], list) and result["messages"]:
                        # Handle list of messages (e.g., Anthropic/OpenAI style)
                        last_msg = result["messages"][-1]
                        if isinstance(last_msg, dict) and "content" in last_msg:
                            content_blocks = last_msg["content"]
                            if isinstance(content_blocks, list):
                                # Concatenate text from content blocks
                                content = "".join([block.get("text", "") for block in content_blocks if block.get("type") == "text"])
                            else:
                                content = str(content_blocks)
                        else:
                            content = str(last_msg)
                    elif "choices" in result and isinstance(result["choices"], list) and result["choices"]:
                        # Handle OpenAI style choices
                        choice = result["choices"][0]
                        if "message" in choice and "content" in choice["message"]:
                            content = choice["message"]["content"]
                        elif "text" in choice:
                            content = choice["text"]
                    elif "content" in result:
                        content = result["content"]
                    else:
                        content = json.dumps(result)
                elif isinstance(result, list):
                    content = str(result)
                elif isinstance(result, str):
                    content = result
                else:
                    content = str(result)

                # Ensure content is a string
                if isinstance(content, list):
                    # If content is still a list (e.g., Anthropic content blocks), join them
                    content = "".join([str(item.get("text", item)) if isinstance(item, dict) else str(item) for item in content])
                
                return str(content)

            except httpx.RequestError as e:
                return f"Error: An error occurred while requesting {e.request.url!r}."
            except httpx.HTTPStatusError as e:
                return f"Error: HTTP Status Error {e.response.status_code} for {e.request.url!r}: {e.response.text}"
            except Exception as e:
                return f"Error: {str(e)}"

class FileOperationsManager:
    def _try_repair_json(self, json_str):
        """Basic attempt to repair truncated JSON by closing brackets."""
        json_str = json_str.strip()
        if not json_str:
            return json_str
            
        # Count open/close brackets
        open_braces = json_str.count('{')
        close_braces = json_str.count('}')
        open_brackets = json_str.count('[')
        close_brackets = json_str.count(']')
        
        # If it looks like it's inside a string, try to close it
        if json_str.count('"') % 2 != 0:
            json_str += '"'
            
        # Close arrays and objects
        while open_brackets > close_brackets:
            json_str += ']'
            close_brackets += 1
        while open_braces > close_braces:
            json_str += '}'
            close_braces += 1
            
        return json_str

    def apply_changes(self, ai_response_json):
        try:
            # Try to extract JSON from markdown blocks if present
            json_match = re.search(r"```json\n(.*?)\n```", ai_response_json, re.DOTALL)
            if json_match:
                ai_response_json = json_match.group(1)
            
            try:
                response_data = json.loads(ai_response_json)
            except json.JSONDecodeError:
                # Attempt repair if initial parse fails
                repaired_json = self._try_repair_json(ai_response_json)
                try:
                    response_data = json.loads(repaired_json)
                    console.print("[yellow]⚠️ AI response was truncated; attempted to repair JSON.[/yellow]")
                except json.JSONDecodeError:
                    console.print("[red]❌ Error: AI response is not valid JSON and could not be repaired.[/red]")
                    console.print(Panel(Syntax(ai_response_json, "json", theme="monokai", line_numbers=True), title="[bold red]Invalid AI Response[/bold red]"))
                    return

            actions = response_data.get('actions', [])
            plan = response_data.get('plan', 'No plan provided.')

            console.print(Panel(f"[bold blue]AI Plan:[/bold blue] {plan}", title="[bold green]AI Response[/bold green]"))

            if not actions:
                console.print("[yellow]⚠️ No file changes detected in AI response.[/yellow]")
                return

            for action in actions:
                action_type = action.get('type')
                file_path = action.get('path')

                if not file_path:
                    console.print(f"[red]❌ Error: Action of type '{action_type}' is missing 'path'. Skipping.[/red]")
                    continue

                if action_type == 'create_file':
                    content = action.get('content', '')
                    self._create_file(file_path, content)
                elif action_type == 'update_file':
                    edits = action.get('edits', [])
                    self._update_file(file_path, edits)
                elif action_type == 'delete_file':
                    self._delete_file(file_path)
                else:
                    console.print(f"[red]❌ Unknown action type: {action_type}. Skipping.[/red]")

        except Exception as e:
            console.print(f"[red]❌ An unexpected error occurred while applying changes: {e}[/red]")

    def _create_file(self, file_path, content):
        try:
            dir_name = os.path.dirname(file_path)
            if dir_name:
                os.makedirs(dir_name, exist_ok=True)
            with open(file_path, 'w', encoding='utf-8') as f:
                f.write(content)
            console.print(f"[green]✅ Successfully created: {file_path}[/green]")
        except Exception as e:
            console.print(f"[red]❌ Failed to create {file_path}: {e}[/red]")

    def _update_file(self, file_path, edits):
        try:
            if not os.path.exists(file_path):
                console.print(f"[yellow]⚠️ Cannot update {file_path}: File does not exist. Skipping.[/yellow]")
                return

            with open(file_path, 'r', encoding='utf-8') as f:
                lines = f.readlines()

            new_lines = list(lines) # Create a mutable copy

            for edit in edits:
                if 'find' in edit and 'replace' in edit:
                    find_text = edit['find']
                    replace_text = edit['replace']
                    replace_all = edit.get('all', False)
                    
                    # Apply find/replace to the current state of new_lines
                    temp_content = "".join(new_lines)
                    if replace_all:
                        temp_content = temp_content.replace(find_text, replace_text)
                    else:
                        temp_content = temp_content.replace(find_text, replace_text, 1)
                    new_lines = temp_content.splitlines(keepends=True)

                elif 'insert_at_line' in edit and 'content' in edit:
                    line_num = edit['insert_at_line']
                    insert_content = edit['content']
                    
                    # Adjust for 1-based indexing and ensure within bounds
                    insert_idx = max(0, min(line_num - 1, len(new_lines)))
                    
                    # Ensure content ends with a newline if it's being inserted as a new line
                    if not insert_content.endswith('\n'):
                        insert_content += '\n'

                    new_lines.insert(insert_idx, insert_content)
                else:
                    console.print(f"[yellow]⚠️ Invalid edit format for {file_path}: {edit}. Skipping.[/yellow]")
                    continue

            with open(file_path, 'w', encoding='utf-8') as f:
                f.writelines(new_lines)
            console.print(f"[green]✅ Successfully updated: {file_path}[/green]")
        except Exception as e:
            console.print(f"[red]❌ Failed to update {file_path}: {e}[/red]")

    def _delete_file(self, file_path):
        try:
            if os.path.exists(file_path):
                os.remove(file_path)
                console.print(f"[green]✅ Successfully deleted: {file_path}[/green]")
            else:
                console.print(f"[yellow]⚠️ Cannot delete {file_path}: File does not exist. Skipping.[/yellow]")
        except Exception as e:
            console.print(f"[red]❌ Failed to delete {file_path}: {e}[/red]")

class CLIHandler:
    def __init__(self):
        self.context_manager = ProjectContextManager()
        self.ai_manager = AIManager(API_URL)
        self.file_manager = FileOperationsManager()

    def _clean_path(self, path):
        """Clean path by removing brackets, quotes, and whitespace."""
        path = path.strip()
        # Remove surrounding brackets < >
        if path.startswith('<') and path.endswith('>'):
            path = path[1:-1]
        # Remove surrounding quotes " " or ' '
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
            except EOFError:
                break

            if user_input.lower() in ['exit', 'quit', 'exit()']:
                break
            
            if user_input.lower().startswith('view '):
                parts = user_input.split(' ', 1)
                if len(parts) == 2:
                    file_to_view = self._clean_path(parts[1])
                    self._view_file(file_to_view)
                else:
                    console.print("[red]❌ Usage: view <file_path>[/red]")
                continue
            
            if user_input.lower().startswith('view_function '):
                parts = user_input.split(' ', 2)
                if len(parts) == 3:
                    file_to_view = self._clean_path(parts[1])
                    function_name = parts[2].strip()
                    self._view_function(file_to_view, function_name)
                else:
                    console.print("[red]❌ Usage: view_function <file_path> <function_name>[/red]")
                continue

            if not user_input.strip():
                continue

            with console.status("[bold green]🔍 Scanning project...[/bold green]"):
                project_context = self.context_manager.get_project_context()

            console.print("[bold green]✅ Project scanned.[/bold green]")
            
            with console.status(f"[bold green]🧠 Thinking about: '{user_input}'...[/bold green]"):
                ai_response = await self.ai_manager.call_ai(user_input, project_context)

            if ai_response.startswith("Error:"):
                console.print(f"[red]{ai_response}[/red]")
                continue

            console.print(Panel(Syntax(ai_response, "json", theme="monokai", line_numbers=True), title="[bold yellow]AI Raw Response[/bold yellow]"))
            self.file_manager.apply_changes(ai_response)

    def _view_file(self, file_path):
        try:
            if not os.path.exists(file_path):
                console.print(f"[red]❌ Error: File not found: {file_path}[/red]")
                return
            
            with open(file_path, 'r', encoding='utf-8') as f:
                content = f.read()
            
            console.print(Panel(Syntax(content, self._get_lexer_from_filename(file_path), theme="monokai", line_numbers=True), title=f"[bold cyan]Content of: {file_path}[/bold cyan]"))

        except Exception as e:
            console.print(f"[red]❌ Error viewing file {file_path}: {e}[/red]")

    def _view_function(self, file_path, function_name):
        try:
            if not os.path.exists(file_path):
                console.print(f"[red]❌ Error: File not found: {file_path}[/red]")
                return
            
            with open(file_path, 'r', encoding='utf-8') as f:
                lines = f.readlines()
            
            function_content = ""
            in_function = False
            indentation = ""
            start_line = 0
            
            # Regex to find function definitions (handles async def and regular def)
            function_regex = re.compile(r"^\s*(async\s+)?def\s+" + re.escape(function_name) + r"\s*\(")

            for i, line in enumerate(lines):
                match = function_regex.match(line)
                if match:
                    in_function = True
                    start_line = i
                    # Determine the indentation level of the function definition
                    indentation = re.match(r"^(\s*)", line).group(1)
                    function_content += line[len(indentation):] # Add the line, removing leading whitespace for consistency
                    continue
                
                if in_function:
                    # Check if the line is less indented than the function definition's indentation, indicating the end of the function
                    current_indentation = re.match(r"^(\s*)", line).group(1)
                    if current_indentation and len(current_indentation) < len(indentation):
                        in_function = False
                        break
                    function_content += line[len(indentation):] # Add the line, removing leading whitespace
            
            if function_content:
                 console.print(Panel(Syntax(function_content, self._get_lexer_from_filename(file_path), theme="monokai", line_numbers=True), title=f"[bold cyan]Function '{function_name}' in: {file_path}[/bold cyan]"))
            else:
                console.print(f"[yellow]⚠️ Function '{function_name}' not found in {file_path}.[/yellow]")

        except Exception as e:
            console.print(f"[red]❌ Error viewing function {function_name} in {file_path}: {e}[/red]")

    def _get_lexer_from_filename(self, filename):
        """Determine the lexer for Syntax highlighting based on file extension."""
        ext = os.path.splitext(filename)[1].lower()
        if ext == '.py':
            return 'python'
        elif ext == '.js':
            return 'javascript'
        elif ext == '.ts':
            return 'typescript'
        elif ext == '.html':
            return 'html'
        elif ext == '.css':
            return 'css'
        elif ext == '.json':
            return 'json'
        elif ext == '.md':
            return 'markdown'
        elif ext == '.yaml' or ext == '.yml':
            return 'yaml'
        else:
            return 'text' # Default to plain text

async def main():
    cli = CLIHandler()
    await cli.run()

if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        console.print("\n[bold red]Exiting AI Developer Agent. Goodbye![/bold red]")