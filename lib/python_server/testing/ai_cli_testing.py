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
    """Manages the collection of project files to provide context to the AI."""
    def __init__(self, ignore_list=None):
        self.ignore_list = ignore_list if ignore_list is not None else {
            '.git', '__pycache__', '.env', 'venv', '.vscode', 'node_modules',
            'ai_developer_agent_enhanced.py' # Ignore the agent's own file
        }
        # Expanded list of file extensions to include
        self.include_extensions = (
            '.py', '.js', '.jsx', '.ts', '.tsx', '.html', '.css', '.scss',
            '.json', '.md', '.txt', '.yaml', '.yml', '.xml', '.java', '.c',
            '.cpp', '.h', '.hpp', '.cs', '.go', '.rb', '.php', '.rs', '.swift',
            '.kt', '.kts', '.gradle', '.sh', '.bash', '.dockerfile', '.env.example',
            '.gitignore', '.prettierrc', '.eslintrc', '.editorconfig', '.travis.yml',
            '.gitlab-ci.yml', 'Dockerfile', 'Makefile', 'docker-compose.yml',
            'Jenkinsfile', 'LICENSE', 'README.md', 'CONTRIBUTING.md', 'setup.py',
            'requirements.txt', 'pom.xml', 'build.gradle', 'package.json', 'tsconfig.json',
            'webpack.config.js', 'babel.config.js', 'nginx.conf', 'apache2.conf',
            '.htaccess', '.env.prod', '.env.dev', '.env.local', '.env.test'
        )

    def get_project_context(self):
        """Walks through the project directory and collects content of relevant files."""
        context = ""
        for root, dirs, files in os.walk("."):
            # Modify dirs in-place to prevent descending into ignored directories
            dirs[:] = [d for d in dirs if d not in self.ignore_list]

            for file in files:
                if file.endswith(self.include_extensions) and file not in self.ignore_list:
                    file_path = os.path.join(root, file)
                    try:
                        with open(file_path, 'r', encoding='utf-8') as f:
                            content = f.read()
                            # Add file path and content to context, ensuring proper formatting
                            context += f"\n--- FILE: {file_path} ---\n{content}\n"
                    except Exception as e:
                        # Log error and continue if a file cannot be read
                        console.print(f"[yellow]⚠️ Warning: Could not read file {file_path}: {e}[/yellow]")
                        continue
        return context

class AIManager:
    """Handles communication with the AI API."""
    def __init__(self, api_url):
        self.api_url = api_url
        # Consider making model and max_tokens configurable, perhaps via environment variables or arguments
        self.model = os.getenv("AI_MODEL", "claude-3-opus")
        self.max_tokens = int(os.getenv("AI_MAX_TOKENS", 8000))

    async def call_ai(self, prompt, context):
        """Sends a prompt and project context to the AI API and returns the response."""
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
            "model": self.model,
            "max_tokens": self.max_tokens,
            "system": system_prompt,
            "messages": [
                {"role": "user", "content": f"Project Context:\n{context}\n\nTask: {prompt}"}
            ]
        }

        # Use a more descriptive timeout value, e.g., 180 seconds
        timeout_seconds = float(os.getenv("AI_REQUEST_TIMEOUT", 180.0))
        async with httpx.AsyncClient() as client:
            try:
                response = await client.post(self.api_url, json=payload, timeout=timeout_seconds)
                response.raise_for_status() # Raise an exception for HTTP errors
                result = response.json()

                # Improved content extraction logic to handle various API response formats
                content = self._extract_content_from_response(result)

                return str(content)

            except httpx.RequestError as e:
                error_message = f"Error: Network request failed: {e}"
                console.print(f"[red]{error_message}[/red]")
                return f"Error: {error_message}"
            except httpx.HTTPStatusError as e:
                error_message = f"Error: HTTP Status Error {e.response.status_code} for {e.request.url!r}"
                console.print(f"[red]{error_message}[/red]")
                # Display more details about the HTTP error response
                try:
                    error_details = e.response.json()
                    console.print(Panel(Syntax(json.dumps(error_details, indent=2), "json", theme="monokai", line_numbers=True), title="[bold red]API Error Details[/bold red]"))
                except json.JSONDecodeError:
                    console.print(Panel(Syntax(e.response.text, "text", theme="monokai", line_numbers=True), title="[bold red]API Error Response[/bold red]"))
                return f"Error: {error_message}"
            except Exception as e:
                error_message = f"Error: An unexpected error occurred: {str(e)}"
                console.print(f"[red]{error_message}[/red]")
                return f"Error: {error_message}"

    def _extract_content_from_response(self, result):
        """Helper to robustly extract AI-generated content from different API response structures."""
        if isinstance(result, dict):
            # Common patterns for AI responses (e.g., OpenAI, Anthropic)
            if "messages" in result and isinstance(result["messages"], list) and result["messages"]:
                # Anthropic-like structure
                last_msg = result["messages"][-1]
                if isinstance(last_msg, dict) and "content" in last_msg:
                    content_blocks = last_msg["content"]
                    if isinstance(content_blocks, list):
                        return "".join([block.get("text", "") for block in content_blocks if block.get("type") == "text"])
                    else:
                        return str(content_blocks)
            elif "choices" in result and isinstance(result["choices"], list) and result["choices"]:
                # OpenAI-like structure
                choice = result["choices"][0]
                if "message" in choice and "content" in choice["message"]:
                    return choice["message"]["content"]
                elif "text" in choice:
                    return choice["text"]
            elif "content" in result:
                # Simpler dictionary response
                return result["content"]
        elif isinstance(result, list):
            # If the entire response is a list, try to stringify it
            return str(result)
        elif isinstance(result, str):
            # If the response is already a string
            return result

        # Fallback: attempt to serialize the entire result if no specific pattern matches
        try:
            return json.dumps(result)
        except TypeError:
            return str(result)


class FileOperationsManager:
    """Handles the execution of file creation, update, and deletion operations."""

    def _try_repair_json(self, json_str):
        """
        Attempts basic repairs on potentially truncated or malformed JSON strings.
        This is a heuristic and may not fix all issues.
        """
        json_str = json_str.strip()
        if not json_str:
            return "{}" # Return empty object for empty strings

        # Attempt to close unclosed strings
        # Find the last quote that isn't preceded by an escape character
        last_unescaped_quote = -1
        in_escape = False
        for i, char in enumerate(json_str):
            if char == '"':
                if not in_escape:
                    last_unescaped_quote = i
                in_escape = not in_escape
            elif char != '\\': # Reset in_escape if the character is not a backslash
                in_escape = False

        if last_unescaped_quote != -1 and (last_unescaped_quote == len(json_str) - 1 or json_str[last_unescaped_quote + 1] != '"'):
             # Check if the last quote is actually the end of the string or followed by non-quote
             # If it's an unclosed string at the end, append a closing quote
             if json_str.count('"') % 2 != 0:
                 json_str += '"'


        # Balance braces and brackets
        balance = {'{': 0, '[': 0}
        in_string = False
        escaped = False
        for char in json_str:
            if char == '"' and not escaped:
                in_string = not in_string
            elif char == '{' and not in_string:
                balance['{'] += 1
            elif char == '[' and not in_string:
                balance['['] += 1
            elif char == '}' and not in_string:
                balance['{'] -= 1
            elif char == ']' and not in_string:
                balance['['] -= 1
            escaped = char == '\\' and not escaped

        # Add missing closing characters
        if balance['['] > 0:
            json_str += ']' * balance['[']
        if balance['{'] > 0:
            json_str += '}' * balance['{']

        # Ensure the JSON is wrapped in braces or brackets if it's a valid fragment
        if not (json_str.startswith('{') or json_str.startswith('[')):
             # If it looks like a key-value pair or a simple value, wrap it
            if ':' in json_str or '=' in json_str or '"' in json_str or re.match(r"^-?\d+(\.\d+)?$", json_str) or json_str.lower() in ('true', 'false', 'null'):
                 # Try to make it a JSON object. This is highly speculative.
                 parts = json_str.split(':', 1)
                 if len(parts) == 2:
                     key = parts[0].strip()
                     value = parts[1].strip()
                     # Ensure key is a valid string
                     if not (key.startswith('"') and key.endswith('"')):
                         key = f'"{key}"'
                     json_str = f'{{ {key}: {value} }}'
                 elif '"' in json_str or json_str.lower() in ('true', 'false', 'null') or re.match(r"^-?\d+(\.\d+)?$", json_str):
                     # It's likely a single value (string, number, boolean, null)
                     json_str = f'{{"value": {json_str}}}'
                 else:
                     # If it's not clearly a key-value or simple value, wrap it as a string value
                     json_str = f'{{"value": "{json_str}"}}'

        # Final check and cleanup
        json_str = json_str.strip()
        if not json_str:
            return "{}"

        # Remove trailing commas before closing braces/brackets (common issue)
        json_str = re.sub(r',\s*([\}\]])', r'\1', json_str)

        return json_str

    def apply_changes(self, ai_response_json):
        """Parses the AI's JSON response and applies the requested file operations."""
        try:
            # Attempt to extract JSON from markdown code blocks first
            json_match = re.search(r"```json\n(.*?)\n```", ai_response_json, re.DOTALL)
            if json_match and json_match.group(1).strip():
                extracted_json = json_match.group(1)
                console.print("[yellow]ℹ️ Extracted JSON from markdown block.[/yellow]")
                ai_response_json = extracted_json

            # Try to parse the JSON response
            try:
                response_data = json.loads(ai_response_json)
            except json.JSONDecodeError as e:
                console.print(f"[yellow]⚠️ JSON Decode Error: {e}. Attempting to repair AI response...[/yellow]")
                repaired_json = self._try_repair_json(ai_response_json)
                try:
                    response_data = json.loads(repaired_json)
                    console.print("[yellow]✅ AI response was potentially malformed; attempted to repair JSON.[/yellow]")
                except json.JSONDecodeError as e_repair:
                    console.print(f"[red]❌ Error: AI response is not valid JSON and could not be repaired. Repair Error: {e_repair}[/red]")
                    console.print(Panel(Syntax(ai_response_json, "json", theme="monokai", line_numbers=True), title="[bold red]Invalid AI Response[/bold red]"))
                    return

            # Validate the basic structure of the parsed JSON
            if not isinstance(response_data, dict):
                console.print(f"[red]❌ Error: AI response JSON is not a dictionary. Received type: {type(response_data)}[/red]")
                console.print(Panel(Syntax(json.dumps(response_data, indent=2), "json", theme="monokai", line_numbers=True), title="[bold red]Invalid AI Response Structure[/bold red]"))
                return

            actions = response_data.get('actions', [])
            plan = response_data.get('plan', 'No plan provided.')

            # Display the AI's plan
            console.print(Panel(f"[bold blue]AI Plan:[/bold blue] {plan}", title="[bold green]AI Execution Plan[/bold green]"))

            if not actions:
                console.print("[yellow]⚠️ No file operations requested by the AI.[/yellow]")
                return

            # Process each action requested by the AI
            for action in actions:
                action_type = action.get('type')
                path = action.get('path')

                if not action_type or not path:
                    console.print(f"[red]❌ Error: Invalid action format. Missing 'type' or 'path'. Action: {action}[/red]")
                    continue

                console.print(f"[*] Processing action: [bold cyan]{action_type.upper()}[/bold cyan] for file: [yellow]{path}[/yellow]")

                if action_type == 'create_file':
                    content = action.get('content')
                    if content is None:
                        console.print(f"[red]❌ Error: 'create_file' action for '{path}' is missing 'content'.[/red]")
                        continue
                    try:
                        # Ensure the directory exists before creating the file
                        os.makedirs(os.path.dirname(path), exist_ok=True)
                        with open(path, 'w', encoding='utf-8') as f:
                            f.write(content)
                        console.print(f"[green]✅ File created successfully: {path}[/green]")
                    except OSError as e:
                        console.print(f"[red]❌ OS Error creating file {path}: {str(e)}[/red]")
                    except Exception as e:
                        console.print(f"[red]❌ Error creating file {path}: {str(e)}[/red]")

                elif action_type == 'update_file':
                    edits = action.get('edits')
                    if not isinstance(edits, list):
                        console.print(f"[red]❌ Error: 'update_file' action for '{path}' has missing or invalid 'edits' array.[/red]")
                        continue

                    try:
                        # Read the original file content
                        with open(path, 'r', encoding='utf-8') as f:
                            lines = f.readlines()

                        modified = False
                        new_lines = list(lines) # Work on a mutable copy
                        line_offset = 0 # Adjust line numbers based on insertions/deletions

                        for edit in edits:
                            # Handle find and replace edits
                            if 'find' in edit and 'replace' in edit:
                                find_str = edit['find']
                                replace_str = edit['replace']
                                all_occurrences = edit.get('all', False)

                                temp_lines = []
                                change_made_in_edit = False
                                for i, line in enumerate(new_lines):
                                    current_line_index = i + line_offset
                                    # Apply replacement logic
                                    if find_str in line:
                                        if all_occurrences:
                                            new_line = line.replace(find_str, replace_str)
                                        else:
                                            new_line = line.replace(find_str, replace_str, 1) # Replace only first occurrence

                                        if new_line != line:
                                            temp_lines.append(new_line)
                                            change_made_in_edit = True
                                        else:
                                            temp_lines.append(line) # Line unchanged
                                    else:
                                        temp_lines.append(line) # Line doesn't contain find_str

                                new_lines = temp_lines
                                if change_made_in_edit:
                                    modified = True
                                    console.print(f"  - Applied find/replace for '{find_str}' in {path}")
                                else:
                                    console.print(f"  - Warning: Find string '{find_str}' not found or no change made in {path}")

                            # Handle insert at line edits
                            elif 'insert_at_line' in edit and 'content' in edit:
                                insert_line_num = edit['insert_at_line']
                                content_to_insert = edit['content']

                                # Calculate the actual index considering previous edits
                                target_line_index = insert_line_num - 1 + line_offset

                                # Validate the target line index
                                if 0 <= target_line_index <= len(new_lines):
                                    # Ensure content ends with a newline for proper insertion
                                    if content_to_insert and not content_to_insert.endswith('\n'):
                                        content_to_insert += '\n'

                                    lines_to_insert = content_to_insert.splitlines(keepends=True)

                                    # Insert the lines at the calculated index
                                    new_lines[target_line_index:target_line_index] = lines_to_insert

                                    line_offset += len(lines_to_insert) # Update line offset
                                    modified = True
                                    console.print(f"  - Inserted content at line {insert_line_num} in {path}")
                                else:
                                    console.print(f"[red]❌ Error: Invalid line number {insert_line_num} for insertion in {path}. File has {len(new_lines)} lines.[/red]")
                            else:
                                console.print(f"[red]❌ Error: Invalid edit format in action for {path}. Edit details: {edit}[/red]")

                        # Write changes back to the file if any modifications were made
                        if modified:
                            with open(path, 'w', encoding='utf-8') as f:
                                f.writelines(new_lines)
                            console.print(f"[green]✅ File updated successfully: {path}[/green]")
                        else:
                            console.print(f"[yellow]⚠️ No modifications applied to {path} after processing edits.[/yellow]")

                    except FileNotFoundError:
                        console.print(f"[red]❌ Error: File not found for update: {path}[/red]")
                    except OSError as e:
                        console.print(f"[red]❌ OS Error updating file {path}: {str(e)}[/red]")
                    except Exception as e:
                        console.print(f"[red]❌ Error updating file {path}: {str(e)}[/red]")

                elif action_type == 'delete_file':
                    try:
                        if os.path.exists(path):
                            os.remove(path)
                            console.print(f"[green]✅ File deleted successfully: {path}[/green]")
                        else:
                            console.print(f"[yellow]⚠️ File not found, skipping deletion: {path}[/yellow]")
                    except OSError as e:
                        console.print(f"[red]❌ OS Error deleting file {path}: {str(e)}[/red]")
                    except Exception as e:
                        console.print(f"[red]❌ Error deleting file {path}: {str(e)}[/red]")

                else:
                    console.print(f"[red]❌ Error: Unknown action type '{action_type}' for path '{path}'.[/red]")

        except Exception as e:
            # Catch-all for unexpected errors during the apply_changes process
            console.print(f"[red]❌ An unexpected error occurred during file operations: {str(e)}[/red]")
            # Display the problematic AI response for debugging
            console.print(Panel(Syntax(ai_response_json, "json", theme="monokai", line_numbers=True), title="[bold red]Problematic AI Response[/bold red]"))


async def main():
    """Main function to run the AI Developer Agent."""
    console.print("[bold magenta]Welcome to the AI Developer Agent![/bold magenta]")

    project_context_manager = ProjectContextManager()
    ai_manager = AIManager(API_URL)
    file_operations_manager = FileOperationsManager()

    while True:
        try:
            prompt = console.input("[bold cyan]What would you like to do? (type 'exit' to quit): [/bold cyan]")
            if prompt.lower() == 'exit':
                break

            console.print("[bold yellow]Gathering project context...[/bold yellow]")
            context = project_context_manager.get_project_context()

            console.print("[bold yellow]Calling AI...[/bold yellow]")
            ai_response = await ai_manager.call_ai(prompt, context)

            # Handle errors returned from the AI call
            if ai_response.startswith("Error:"):
                console.print(f"[red]{ai_response}[/red]")
                continue

            # Handle cases where the AI returns an empty response
            if not ai_response.strip():
                console.print("[yellow]⚠️ AI did not provide a valid response.[/yellow]")
                continue

            console.print("[bold yellow]Applying changes based on AI response...[/bold yellow]")
            file_operations_manager.apply_changes(ai_response)

        except KeyboardInterrupt:
            # Gracefully handle user interruption
            console.print("\n[bold red]Operation cancelled by user. Exiting.[/bold red]")
            break
        except Exception as e:
            # Catch any unexpected errors in the main loop
            console.print(f"[red]❌ An unexpected error occurred in the main loop: {str(e)}[/red]")
            break

    console.print("[bold magenta]AI Developer Agent session ended. Goodbye![/bold magenta]")

if __name__ == "__main__":
    # Run the main asynchronous function
    asyncio.run(main())