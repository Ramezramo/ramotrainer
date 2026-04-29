import re

# ─── Set your file paths here ───────────────────────────────────────────
INPUT_FILE  = r"D:\programming\flutter\ramotrainer\lib\pythontesting\output.srt"      # <-- change this to your input file path
OUTPUT_FILE = r"D:\programming\flutter\ramotrainer\lib\pythontesting\final.srt"       # <-- change this to your output file path
# ────────────────────────────────────────────────────────────────────────

with open(INPUT_FILE, 'r', encoding='utf-8') as f:
    content = f.read()

# Only replace speaker names at the beginning of a subtitle text line
content = re.sub(r'^Vanessa:', 'D:', content, flags=re.MULTILINE)
content = re.sub(r'^Dan:', 'A:', content, flags=re.MULTILINE)

with open(OUTPUT_FILE, 'w', encoding='utf-8') as f:
    f.write(content)

print(f"Done! Output saved to: {OUTPUT_FILE}")