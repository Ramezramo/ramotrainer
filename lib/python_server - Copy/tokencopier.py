import pyperclip
import time

OUTPUT_FILE = "D:\\programming\\flutter\\ramotrainer\\lib\\python_server\\tokens.txt"

def save_token(token):
    with open(OUTPUT_FILE, "a") as f:
        f.write(token + ">>> \n")
    print(f"Saved: {token}")

def main():
    print("Listening for clipboard changes... Press Ctrl+C to stop.")
    last = ""
    
    while True:
        current = pyperclip.paste().strip()
        
        if current and current != last:
            save_token(current)
            last = current
        
        time.sleep(0.5)  # Check every 0.5 seconds

if __name__ == "__main__":
    main()