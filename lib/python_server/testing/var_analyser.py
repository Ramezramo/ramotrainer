import re
from pathlib import Path
from collections import defaultdict


class CodeAnalyzer:
    PATTERNS = {
        'python': {
            'functions': r'def\s+(\w+)\s*\(',
            'classes':   r'class\s+(\w+)\s*[:\(]',
            'variables': r'^(\w+)\s*=\s*',
        },
'dart': {
    'functions': r'(?!_)(\w+)\s+\w+\s*\(.*?\)\s*{',
    'classes':   r'class\s+(?!_)(\w+)\s*{',
    'variables': r'(?:final|const|var|[\w<>\?]+)\s+(?!_)(\w+)\s*=',
},
    }
    EXTENSIONS = { '.dart': 'dart'}

    def __init__(self, project_path: str):
        self.project_path = Path(project_path)

    def _get_language(self, path: Path) -> str | None:
        return self.EXTENSIONS.get(path.suffix)

    def _get_files(self) -> list[Path]:
        return [p for p in self.project_path.rglob('*') if self._get_language(p)]

    def _extract_entities(self, file_path: Path) -> list[dict]:
        lang = self._get_language(file_path)
        seen = set()  # avoid reporting the same name twice in one file
        entities = []

        for line_num, line in enumerate(file_path.read_text(encoding='utf-8').splitlines(), 1):
            for category, pattern in self.PATTERNS[lang].items():
                for match in re.finditer(pattern, line.strip()):
                    name = match.group(1)
                    if name not in seen:
                        seen.add(name)
                        entities.append({'name': name, 'type': category, 'file': file_path})
        return entities

    def analyze(self) -> None:
        files = self._get_files()
        usage_map: dict[str, list[dict]] = defaultdict(list)

        for file in files:
            for entity in self._extract_entities(file):
                usage_map[entity['name']].append(entity)

        print("--- Analysis Report ---")
        print(f"Total Files Scanned: {len(files)}\n")

        cross_file = {name: locs for name, locs in usage_map.items() if len(locs) > 1}

        if not cross_file:
            print("No shared names found across files.")
        else:
            print("Names used across multiple files:")
            for name, occurrences in cross_file.items():
                types = ', '.join(sorted({o['type'] for o in occurrences}))
                files_list = ' found in another file > '.join(o['file'].name for o in occurrences)
                print(f"  [{types}] '{name}' → {files_list}")


if __name__ == "__main__":
    analyzer = CodeAnalyzer(r'D:\programming\flutter\ramotrainer\lib')
    analyzer.analyze()