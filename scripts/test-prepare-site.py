#!/usr/bin/env python3
"""Check README-to-website references without building assets or using the network.

Run directly or through scripts/test.sh. Malformed source must fail instead of
quietly publishing an empty reference, and Markdown text must stay escaped.
"""
import hashlib
import importlib.util
from pathlib import Path
import re
import struct
import unittest

# The Pages and app release jobs both invoke this suite.
from test_extension_pages import ExtensionTests
from extension_pages import FEATURES as site_features

spec = importlib.util.spec_from_file_location("prepare_site", Path(__file__).with_name("prepare-site.py"))
assert spec is not None and spec.loader is not None
site = importlib.util.module_from_spec(spec)
spec.loader.exec_module(site)


class ReferenceTests(unittest.TestCase):
    header = "| Say | What happens |"
    table = header + "\n| --- | --- |\n| **Open app** | Open `Code` or [help](https://example.com/?a=1&b=2) |\n"

    def test_complete_reference_keeps_format_and_link(self):
        result = site.reference_table(self.table, self.header)
        self.assertIn('<th scope="col">Say</th>', result)
        self.assertIn("<strong>Open app</strong>", result)
        self.assertIn("<code>Code</code>", result)
        self.assertIn('href="https://example.com/?a=1&amp;b=2"', result)

    def test_untrusted_markup_is_text(self):
        result = site.inline_markdown('<script>alert("x")</script> **<b>text</b>**')
        self.assertNotIn("<script>", result)
        self.assertIn("<strong>&lt;b&gt;text&lt;/b&gt;</strong>", result)

    def test_non_https_links_are_not_active(self):
        self.assertNotIn("href=", site.inline_markdown('[bad](javascript:alert)'))

    def test_missing_or_duplicate_table_fails(self):
        for text in ["", self.table + self.table]:
            with self.subTest(text=text), self.assertRaises(ValueError):
                site.reference_table(text, self.header)

    def test_missing_divider_or_rows_fails(self):
        for text in [self.header, self.header + "\n| --- | --- |\n", self.header + "\n| bad | divider |\n| a | b |"]:
            with self.subTest(text=text), self.assertRaises(ValueError):
                site.reference_table(text, self.header)

    def test_extra_columns_fail(self):
        with self.assertRaises(ValueError):
            site.reference_table(self.table + "| a | b | c |\n", self.header)

    def test_one_wordmark_and_headline(self):
        docs = Path(__file__).resolve().parents[1] / "docs"
        pages = [docs / "index.html"] + [docs / (slug + ".html") for slug in site_features]
        for path in pages:
            page = path.read_text()
            with self.subTest(page=path.name):
                self.assertEqual(page.count('<a class="brand" href="./">Hey Computer</a>'), 1)
                self.assertEqual(page.count("<h1"), 1)
                self.assertIn('href="' + ("#extensions" if path.name == "index.html" else "./#extensions") + '">Integrations</a>', page)
        home = pages[0].read_text()
        self.assertIn(site.reference_tagline((docs.parent / "README.md").read_text()), home)
        self.assertNotIn('class="tagline"', home)

    def test_tagline_has_one_editable_original(self):
        source = "<!-- tagline:start -->\nHands-free control\n<!-- tagline:end -->"
        self.assertEqual(site.reference_tagline(source), '<h1 id="title">Hands-free <span class="phrase">control</span></h1>')
        self.assertEqual(site.reference_tagline(source.replace("Hands-free control", "Speech & <text>")),
                         '<h1 id="title">Speech &amp; <span class="phrase">&lt;text&gt;</span></h1>')
        for invalid in ["", source + source, source.replace("Hands-free control", " "),
                        source.replace("Hands-free control", "two\nlines"), source + "<!-- tagline:start -->"]:
            with self.subTest(source=invalid), self.assertRaises(ValueError):
                site.reference_tagline(invalid)


class WebsiteArtworkTests(unittest.TestCase):
    docs = Path(__file__).resolve().parents[1] / "docs"

    def test_website_uses_current_native_artwork(self):
        self.assertEqual((self.docs / "styles.css").read_text().splitlines()[0],
                         site.artwork_revision(self.docs.parent), "Run scripts/prepare-site.py")

    def test_native_waves_and_preview(self):
        page = (self.docs / "index.html").read_text()
        css = (self.docs / "styles.css").read_text()
        for image, expected, reference in [("voice.png", (1800, 880), page),
                                            ("echo.png", (480, 186), css)]:
            with self.subTest(image=image):
                data = (self.docs / image).read_bytes()
                self.assertEqual(data[:8], bytes.fromhex("89504e470d0a1a0a"))
                self.assertEqual(struct.unpack(">II", data[16:24]), expected)
                key = hashlib.sha256(data).hexdigest()[:12]
                self.assertIn(f"./{image}?v={key}", reference)
        targets = re.findall(r'(?:property="og:image"|name="twitter:image") content="([^"]+)"', page)
        self.assertEqual(len(targets), 2)
        self.assertEqual(targets[0], targets[1])
        self.assertRegex(targets[0], r'^https://ethansk\.github\.io/hey-computer/og\.png\?v=[0-9a-f]{12}$')
        size = struct.unpack(">II", (self.docs / "og.png").read_bytes()[16:24])
        self.assertEqual(size, (1200, 630))


if __name__ == "__main__":
    unittest.main()
