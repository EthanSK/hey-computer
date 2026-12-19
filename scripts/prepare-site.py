#!/usr/bin/env python3
"""Generate website references, PNG assets and content-derived cache keys.

Run after editing README's command, settings or model tables or website assets. --check
runs without writes after generation in the Website workflow, so published
references cannot silently drift from README. AppIcon.svg owns the icon and HChatAppearance.swift draws the voice waves. — GPT-6.1 Sol
"""
import argparse
import hashlib
import html
from pathlib import Path
import re
import shutil
import subprocess
import platform
import tempfile

def inline_markdown(text: str) -> str:
    """Render the small inline vocabulary used by the canonical reference tables."""
    pattern = re.compile(r"\[([^\]]+)\]\((https://[^\s)]+)\)|\*\*([^*]+)\*\*|`([^`]+)`")
    parts: list[str] = []
    end = 0
    for match in pattern.finditer(text):
        parts.append(html.escape(text[end:match.start()]))
        if match[1] is not None:
            parts.append(f'<a href="{html.escape(match[2], quote=True)}">{html.escape(match[1])}</a>')
        elif match[3] is not None:
            parts.append(f"<strong>{html.escape(match[3])}</strong>")
        else:
            parts.append(f"<code>{html.escape(match[4])}</code>")
        end = match.end()
    parts.append(html.escape(text[end:]))
    return "".join(parts)

def reference_rows(readme: str, header: str) -> list[list[str]]:
    lines = readme.splitlines()
    if lines.count(header) != 1:
        raise ValueError(f"Expected one README table headed {header}")
    start = lines.index(header)
    if start + 1 >= len(lines) or not re.fullmatch(r"\|\s*-+\s*\|\s*-+\s*\|", lines[start + 1]):
        raise ValueError("README reference table has no valid divider")
    rows = []
    for line in lines[start:]:
        if not line.startswith("|"):
            break
        cells = [cell.strip() for cell in line.strip("|").split("|")]
        if len(cells) != 2:
            raise ValueError("README reference tables require two columns")
        rows.append(cells)
    if len(rows) < 3:
        raise ValueError("README reference table is empty")
    return rows

def reference_models(readme: str) -> str:
    """Keep the compact website descriptions in sync with the model guide. — GPT-6.3 Astra"""
    rows = reference_rows(readme, "| Model | Notes |")
    return "\n".join(f"            <dt>{inline_markdown(title)}</dt>\n            <dd>{inline_markdown(notes)}</dd>"
                     for title, notes in rows[2:])

def reference_table(readme: str, header: str) -> str:
    rows = reference_rows(readme, header)
    heading = "".join(f'<th scope="col">{inline_markdown(cell)}</th>' for cell in rows[0])
    body = "\n".join("<tr>" + "".join(f"<td>{inline_markdown(cell)}</td>" for cell in row) + "</tr>" for row in rows[2:])
    return f'<div class="reference-scroll"><table class="reference-table"><thead><tr>{heading}</tr></thead><tbody>\n{body}\n</tbody></table></div>'

def slogan(readme: str) -> str:
    """README owns Ethan's requested tagline; the website is a derived copy. — GPT-6.1 Sol"""
    matches = re.findall(r"<!-- tagline:start -->\n([^\n]+)\n<!-- tagline:end -->", readme)
    if (readme.count("<!-- tagline:start -->") != 1 or readme.count("<!-- tagline:end -->") != 1
            or len(matches) != 1 or not matches[0].strip()):
        raise ValueError("Expected one nonempty single-line README tagline")
    return matches[0].strip()


def reference_tagline(readme: str) -> str:
    # The slogan is the headline. Keep the accent on its final word. — GPT-6.3 Astra
    start, space, end = slogan(readme).rpartition(" ")
    return f'<h1 id="title">{html.escape(start)}{space}<span class="phrase">{html.escape(end)}</span></h1>'

def artwork_revision(root: Path) -> str:
    # Pages deploys on docs changes. Keep the generated CSS tied to the app's
    # artwork even when someone updates only the native colours or wave path.
    digest = hashlib.sha256()
    for path in ("Sources/HChatAppearance.swift", "Sources/LavaMargin.swift", "Sources/InputAudioLevel.swift", "scripts/render-site-image.swift", "Resources/AppIcon.svg"):
        digest.update((root / path).read_bytes())
    digest.update((root / "docs/hey-computer.otf").read_bytes())
    digest.update(slogan((root / "README.md").read_text()).encode())
    return f"/* Native artwork: {digest.hexdigest()} */"


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    docs = root / "docs"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Check references and assets without writing files")
    args = parser.parse_args()
    icon_source = root / "Resources/AppIcon.svg"
    readme = (root / "README.md").read_text()
    if not args.check:
        shutil.copyfile(icon_source, docs / "icon.svg")
        with tempfile.TemporaryDirectory(prefix="hellochat-site-") as temp:
            subprocess.run(["swift", str(root / "scripts/make-icon.swift"), temp], check=True)
            icon = Path(temp) / "icon-512.png"
            shutil.copyfile(icon, docs / "app-icon.png")
            # Only the drawing code is linked. No desktop listener or app launch.
            render = Path(temp) / "render"
            subprocess.run(["swiftc", "-parse-as-library", "-target", f"{platform.machine()}-apple-macosx15.0",
                            str(root / "Sources/HChatAppearance.swift"),
                            str(root / "Sources/LavaMargin.swift"), str(root / "Sources/InputAudioLevel.swift"),
                            str(root / "scripts/render-site-image.swift"), "-o", str(render)], check=True)
            subprocess.run([str(render), str(docs), slogan(readme)], check=True)
    stale: list[str] = []
    if (docs / "icon.svg").read_bytes() != icon_source.read_bytes():
        stale.append("icon.svg")
    references = {"commands": "| Say | What happens |", "settings": "| Section | Contents |"}
    pattern = re.compile(r'(?P<base>(?:https://ethansk\.github\.io)?(?:/hey-computer/|\./))(?P<asset>[A-Za-z0-9_.-]+)\?v=[A-Za-z0-9]+')
    # Resolve the wave images before hashing CSS and then resolve page references.
    # This also catches a stale sharing image URL on either social surface.
    from extension_pages import prepare
    # Resolve the native art first. Templates hash the finished shared styles.
    def assets():
        yield docs / "styles.css"
        yield docs / "site.webmanifest"
        yield from docs.glob("*.html")
    for source in assets():
        text = source.read_text()
        updated = text
        if source.name == "styles.css":
            body = re.sub(r"^/\* Native artwork: [0-9a-f]{64} \*/\n", "", updated)
            updated = artwork_revision(root) + "\n" + body
        if source.name == "index.html":
            template = re.compile(r"(<!-- EXTENSIONS:start -->)\n.*?\n(<!-- EXTENSIONS:end -->)",re.DOTALL)
            if len(template.findall(updated)) != 1:
                raise ValueError("Expected a single extensions section")
            updated = template.sub(lambda match: match[1] + "\n" + extensions + "\n" + match[2], updated)
            blocks = {name: reference_table(readme, header) for name, header in references.items()}
            blocks["models"] = reference_models(readme)
            blocks["tagline"] = reference_tagline(readme)
            for name, content in blocks.items():
                marker = re.compile(rf"(<!-- README:{name}:start -->)\n.*?\n(<!-- README:{name}:end -->)", re.DOTALL)
                if len(marker.findall(updated)) != 1:
                    raise ValueError(f"Expected one {name} reference block in index.html")
                updated = marker.sub(lambda match: match[1] + "\n" + content + "\n" + match[2], updated)
        if source.name == "index.html" and "<!-- TOUR:start -->" in updated:
            transcript = (root / "scripts/walkthrough/tour.tsv").read_text().splitlines()
            lines = [f"        <h3>{html.escape(chapter)}</h3><p>{html.escape(words)}</p>"
                     for chapter, _, words in (row.split("\t") for row in transcript)]
            updated, count = re.subn(r"(?s)<!-- TOUR:start -->.*?<!-- TOUR:end -->",
                lambda _: "<!-- TOUR:start -->\n" + "\n".join(lines) + "\n        <!-- TOUR:end -->", updated)
            if count != 1:
                raise ValueError("Expected one video transcript")
        def replace(match: re.Match) -> str:
            digest = hashlib.sha256((docs / match["asset"]).read_bytes()).hexdigest()[:12]
            return f'{match["base"]}{match["asset"]}?v={digest}'
        updated = pattern.sub(replace, updated)
        if updated != text:
            stale.append(source.name)
            if not args.check:
                source.write_text(updated)
        if source.name == "styles.css":
            extensions = prepare(docs, args.check)
    if args.check and stale:
        raise SystemExit("Stale website content; run scripts/prepare-site.py:\n" + "\n".join(stale))
    print("Website references and assets are current." if args.check else "Website references, PNGs and cache keys generated.")


if __name__ == "__main__":
    main()
