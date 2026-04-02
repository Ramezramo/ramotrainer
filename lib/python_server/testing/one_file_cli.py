import requests
import json
import os
import sys

class CodeAssistant:
    def __init__(self, api_url="http://localhost:8080/v1/messages"):
        self.api_url = api_url
        self.current_file = None
        self.headers = {"Content-Type": "application/json"}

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
            with open(self.current_file, 'r', encoding='utf-8') as f:
                return f.read()
        except Exception as e:
            print(f"Error reading file: {e}")
            return None

    def write_to_file(self, content):
        if not self.current_file:
            return
        try:
            with open(self.current_file, 'w', encoding='utf-8') as f:
                f.write(content)
            print(f"Successfully updated '{self.current_file}'.")
        except Exception as e:
            print(f"Error writing to file: {e}")

    def clean_markdown(self, text):
        text = text.strip()
        lines = text.splitlines()
        if lines and lines[0].strip().startswith("```"):
            lines = lines[1:]
            if lines and lines[-1].strip().startswith("```"):
                lines = lines[:-1]
            return "\n".join(lines).strip()
        return text

    def edit(self, instructions):
        file_content = self.read_current_file()
        if file_content is None:
            print("No file selected. Use '/file <path>' to set one.")
            return

        print(f"Sending request to AI for file: {self.current_file}...")
        
        system_prompt = (
            "You are a precise coding assistant. Your task is to edit the provided code "
            "based on the user's instructions. You MUST return the ENTIRE updated file "
            "content from start to finish. Do not omit any parts. "
            "Return ONLY the raw code without any explanations or markdown code blocks (no ```)."
        )
        
        user_content = f"INSTRUCTIONS:\n{instructions}\n\nORIGINAL CODE:\n{file_content}"
        
        payload = {
            "model": "claude-3-opus",
            "max_tokens": 8192,
            "system": system_prompt,
            "messages": [{"role": "user", "content": user_content}]
        }

        try:
            response = requests.post(self.api_url, headers=self.headers, data=json.dumps(payload), timeout=120)
            response.raise_for_status()
            result = response.json()
            
            updated_code = ""
            if 'content' in result:
                if isinstance(result['content'], list):
                    updated_code = "".join([part.get('text', '') for part in result['content'] if part.get('type') == 'text' or 'text' in part])
                else:
                    updated_code = str(result['content'])
            elif 'choices' in result:
                updated_code = result['choices'][0]['message']['content']
            elif 'message' in result and 'content' in result['message']:
                updated_code = result['message']['content']
            else:
                print("Error: Could not find content in API response.")
                return

            if updated_code:
                final_code = self.clean_markdown(updated_code)
                self.write_to_file(final_code)
            else:
                print("Warning: AI returned an empty response.")

        except Exception as e:
            print(f"An error occurred: {e}")

    def run(self):
        print("\n" + "="*40)
        print("   🚀 INTERACTIVE AI CODE EDITOR")
        print("="*40)
        print("Commands:")
        print("  /file <path>  - Set/Change the working file")
        print("  /show         - Preview current file content")
        print("  /help         - Show these commands")
        print("  /exit         - Close the editor")
        print("  [prompt]      - Any other text will edit the current file")
        print("="*40)
        
        while True:
            try:
                user_input = input(f"\n[{self.current_file or 'No File'}] > ").strip()
                if not user_input:
                    continue
                
                if user_input.startswith("/"):
                    parts = user_input[1:].split(maxsplit=1)
                    cmd = parts[0].lower()
                    args = parts[1] if len(parts) > 1 else ""

                    if cmd in ["exit", "quit"]:
                        print("Exiting. Happy coding!")
                        break
                    elif cmd == "file":
                        if args:
                            self.set_file(args)
                        else:
                            print(f"Current file: {self.current_file}")
                    elif cmd == "show":
                        content = self.read_current_file()
                        if content:
                            print("\n--- FILE CONTENT ---")
                            print(content)
                            print("--- END OF FILE ---")
                        else:
                            print("No file selected or file is empty.")
                    elif cmd == "help":
                        self.run() # Re-print header
                    else:
                        print(f"Unknown command: '/{cmd}'. Type '/help' for options.")
                else:
                    # Not a command, so it's a prompt for editing the current file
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