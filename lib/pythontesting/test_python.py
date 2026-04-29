import re

def convert_srt_format(input_text):
    lines = input_text.strip().split('\n')
    results = []
    
    i = 0
    current_speaker = None
    
    while i < len(lines):
        line = lines[i].strip()
        
        if not line:
            i += 1
            continue
        
        if re.match(r'^\d+$', line):
            number = line
            i += 1
            
            if i < len(lines):
                timestamp = lines[i].strip()
                i += 1
            else:
                break
            
            speaker = None
            if i < len(lines):
                next_line = lines[i].strip()
                if re.match(r'^[A-Za-z\s]+:$', next_line):
                    speaker = next_line
                    current_speaker = speaker
                    i += 1
                elif re.match(r'^[A-Za-z\s]+:.+', next_line):
                    speaker_name = re.match(r'^([A-Za-z\s]+:)', next_line).group(1)
                    current_speaker = speaker_name
                else:
                    speaker = current_speaker
            
            text_lines = []
            while i < len(lines):
                text_line = lines[i].strip()
                if not text_line or re.match(r'^\d+$', text_line):
                    break
                text_lines.append(text_line)
                i += 1
            
            text = ' '.join(text_lines).strip()
            
            if speaker:
                single_line = f"{speaker} {text}"
            elif current_speaker:
                single_line = f"{current_speaker} {text}"
            else:
                single_line = text
            
            # Build SRT block: number, timestamp, text, blank line
            srt_block = f"{number}\n{timestamp}\n{single_line}\n"
            results.append(srt_block)
        else:
            i += 1
    
    return '\n'.join(results)


# ─── Set your file paths here ───────────────────────────────────────────
INPUT_FILE  = r"c:\Users\Ramez\Desktop\English_en_0_1.5 Hour English Conversation Lesson(144P).srt"       # <-- change this to your input file path
OUTPUT_FILE = r"D:\programming\flutter\ramotrainer\lib\pythontesting\output.srt"      # <-- change this to your output file path
# ────────────────────────────────────────────────────────────────────────

with open(INPUT_FILE, 'r', encoding='utf-8') as f:
    input_text = f.read()

result = convert_srt_format(input_text)

with open(OUTPUT_FILE, 'w', encoding='utf-8') as f:
    f.write(result)

print(f"Done! Output saved to: {OUTPUT_FILE}")