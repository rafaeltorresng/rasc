"""A small Swift tokenizer: every string literal with its line, interpolations marked."""
import re

HOLE = "\x00"


def literals(source):
    """Yields (line, text_with_holes, code_before_on_the_same_line)."""
    found = []

    def skip_comment(i):
        if source.startswith("//", i):
            end = source.find("\n", i)
            return len(source) if end < 0 else end
        depth, i = 1, i + 2
        while i < len(source) and depth:
            if source.startswith("/*", i):
                depth, i = depth + 1, i + 2
            elif source.startswith("*/", i):
                depth, i = depth - 1, i + 2
            else:
                i += 1
        return i

    def read_string(i):
        start = i
        hashes = 0
        while source[i] == "#":
            hashes, i = hashes + 1, i + 1
        multiline = source.startswith('"""', i)
        quote = '"""' if multiline else '"'
        i += len(quote)
        close = quote + "#" * hashes
        escape = "\\" + "#" * hashes
        parts = []
        while i < len(source) and not source.startswith(close, i):
            if source.startswith(escape + "(", i):
                i = code(i + len(escape) + 1, nested=True)
                parts.append(HOLE)
            elif source.startswith(escape, i):
                i += len(escape)
                char = source[i]
                if multiline and char in " \t\n":
                    while i < len(source) and source[i] in " \t\n":
                        i += 1
                    continue
                if char == "u":
                    end = source.index("}", i)
                    parts.append(chr(int(source[i + 2:end], 16)))
                    i = end + 1
                    continue
                parts.append({"n": "\n", "t": "\t", "r": "\r", "0": "\0"}.get(char, char))
                i += 1
            else:
                parts.append(source[i])
                i += 1
        text = "".join(parts)
        if multiline:
            lines = text.split("\n")[1:]
            indent = len(lines[-1]) if lines else 0
            text = "\n".join(line[indent:] for line in lines[:-1])
        line_start = source.rfind("\n", 0, start) + 1
        found.append((source.count("\n", 0, start) + 1, text, source[line_start:start]))
        return i + len(close)

    def code(i, nested=False):
        depth = 0
        while i < len(source):
            if source.startswith("//", i) or source.startswith("/*", i):
                i = skip_comment(i)
                continue
            char = source[i]
            if char == '"' or (char == "#" and re.match(r'#+"', source[i:])):
                i = read_string(i)
                continue
            if char == "(":
                depth += 1
            elif char == ")":
                if nested and depth == 0:
                    return i + 1
                depth -= 1
            i += 1
        return i

    code(0)
    return sorted(found, key=lambda item: item[0])
