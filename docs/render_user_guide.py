#!/usr/bin/env python3
"""Render the SoundHub Markdown guide as print-friendly HTML for PDF export."""

from html import escape
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parent
SOURCE = ROOT / "SOUNDCLOUD_USER_GUIDE.md"
OUTPUT = ROOT / "SOUNDCLOUD_USER_GUIDE.html"


def inline(text: str) -> str:
    value = escape(text)
    value = re.sub(r"`([^`]+)`", r"<code>\1</code>", value)
    value = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", value)
    value = re.sub(r"\[([^\]]+)\]\((https?://[^)]+)\)", r'<a href="\2">\1</a>', value)
    return value


def render(markdown: str) -> str:
    lines = markdown.splitlines()
    output = []
    paragraph = []
    list_kind = None
    in_code = False
    code_lines = []
    in_table = False

    def flush_paragraph():
        if paragraph:
            output.append("<p>" + inline(" ".join(paragraph)) + "</p>")
            paragraph.clear()

    def close_list():
        nonlocal list_kind
        if list_kind:
            output.append(f"</{list_kind}>")
            list_kind = None

    def close_table():
        nonlocal in_table
        if in_table:
            output.append("</tbody></table>")
            in_table = False

    for line in lines:
        if line.startswith("```"):
            flush_paragraph()
            close_list()
            close_table()
            if in_code:
                output.append("<pre><code>" + escape("\n".join(code_lines)) + "</code></pre>")
                code_lines.clear()
                in_code = False
            else:
                in_code = True
            continue
        if in_code:
            code_lines.append(line)
            continue

        if line.startswith("|") and line.endswith("|"):
            flush_paragraph()
            close_list()
            cells = [cell.strip() for cell in line.strip("|").split("|")]
            if all(re.fullmatch(r":?-{3,}:?", cell) for cell in cells):
                continue
            if not in_table:
                output.append("<table><thead><tr>" + "".join(f"<th>{inline(cell)}</th>" for cell in cells) + "</tr></thead><tbody>")
                in_table = True
            else:
                output.append("<tr>" + "".join(f"<td>{inline(cell)}</td>" for cell in cells) + "</tr>")
            continue
        close_table()

        if not line.strip():
            flush_paragraph()
            close_list()
            continue

        heading = re.match(r"^(#{1,3})\s+(.+)$", line)
        if heading:
            flush_paragraph()
            close_list()
            level = len(heading.group(1))
            output.append(f"<h{level}>{inline(heading.group(2))}</h{level}>")
            continue

        bullet = re.match(r"^[-*]\s+(.+)$", line)
        ordered = re.match(r"^\d+\.\s+(.+)$", line)
        if bullet or ordered:
            flush_paragraph()
            wanted = "ul" if bullet else "ol"
            if list_kind != wanted:
                close_list()
                output.append(f"<{wanted}>")
                list_kind = wanted
            output.append("<li>" + inline((bullet or ordered).group(1)) + "</li>")
            continue

        if line.startswith("> "):
            flush_paragraph()
            close_list()
            output.append("<blockquote>" + inline(line[2:]) + "</blockquote>")
            continue

        paragraph.append(line.strip())

    flush_paragraph()
    close_list()
    close_table()
    if in_code:
        output.append("<pre><code>" + escape("\n".join(code_lines)) + "</code></pre>")

    body = "\n".join(output)
    return f'''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>SoundHub for Mac — User Guide</title>
<style>
@page {{ size: letter; margin: 0.72in 0.78in; }}
body {{ color: #18211f; font: 10.5pt/1.48 -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif; }}
h1 {{ font-size: 26pt; line-height: 1.15; margin: 0 0 20pt; color: #173c31; }}
h2 {{ font-size: 16pt; margin: 22pt 0 8pt; color: #1b493b; page-break-after: avoid; }}
h3 {{ font-size: 12pt; margin: 16pt 0 6pt; page-break-after: avoid; }}
p {{ margin: 6pt 0 10pt; }}
ul, ol {{ padding-left: 23pt; margin: 5pt 0 11pt; }}
li {{ margin: 3pt 0; }}
code {{ font: 9pt Menlo, monospace; color: #174936; background: #eef4f0; padding: 1pt 3pt; }}
a {{ color: #176547; text-decoration: none; }}
table {{ width: 100%; border-collapse: collapse; margin: 9pt 0 14pt; font-size: 9.5pt; }}
th {{ text-align: left; color: white; background: #275445; }}
th, td {{ border: 1px solid #d6e0db; padding: 6pt 8pt; }}
tr {{ page-break-inside: avoid; }}
blockquote {{ margin: 8pt 0; padding: 4pt 12pt; border-left: 3pt solid #5d9d76; color: #47564f; }}
pre {{ white-space: pre-wrap; font-size: 8pt; background: #eef4f0; padding: 8pt; }}
strong {{ color: #173c31; }}
</style>
</head>
<body>
{body}
</body>
</html>
'''


OUTPUT.write_text(render(SOURCE.read_text(encoding="utf-8")), encoding="utf-8")
print(OUTPUT)
