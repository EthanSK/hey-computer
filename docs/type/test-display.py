#!/usr/bin/env python3
"""Check the generated website lettering before the Pages upload.

From the repo root, use the same environment as make-display.py and run
python3 -B docs/type/test-display.py after scripts/prepare-site.py.
— GPT-6.3 Astra
"""

from hashlib import sha256
from pathlib import Path
import html
import importlib.util
import re
import string
import unittest
from unittest.mock import patch

from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.pointInsidePen import PointInsidePen
from fontTools.ttLib import TTFont

spec = importlib.util.spec_from_file_location("display", Path(__file__).with_name("make-display.py"))
display = importlib.util.module_from_spec(spec)
spec.loader.exec_module(display)
DOCS = Path(__file__).resolve().parents[1]
FONT = DOCS / "hey-mac.otf"


class DisplayTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.font = TTFont(FONT)
        cls.cmap = cls.font.getBestCmap()
        cls.glyphs = cls.font.getGlyphSet()

    def test_rejects_an_unpinned_font_builder(self):
        with patch.object(display.fontTools, "__version__", "unverified"):
            with self.assertRaisesRegex(SystemExit, "docs/type/prepare.sh"):
                display.design()

    def test_reproducible_and_linked_to_the_mark(self):
        data = FONT.read_bytes()
        self.assertEqual(display.design(), data)
        with patch.object(display, "icon_h", return_value="M0 0H500V700H0Z"):
            self.assertNotEqual(display.design(), data)

    def test_two_notches_bridge_and_taper(self):
        glyph = self.glyphs[self.cmap[ord("H")]]
        # Probe the spaces inside the top and bottom scoops, the crossbar,
        # and the one-sided tail at its actual text baseline. — GPT-6.3 Astra
        for x, y, ink in [(388, 590, False), (388, 100, False), (388, 350, True),
                          (82, -106, True), (690, -106, False)]:
            with self.subTest(point=(x, y)):
                pen = PointInsidePen(self.glyphs, (x, y))
                glyph.draw(pen)
                self.assertEqual(pen.getResult(), ink)

    def test_metrics_and_counters(self):
        header = self.font["hhea"]
        self.assertEqual(self.font["OS/2"].usWeightClass, 900)
        self.assertIn("GPOS", self.font)
        for char in string.ascii_letters + string.digits:
            glyph = self.glyphs[self.cmap[ord(char)]]
            pen = BoundsPen(self.glyphs)
            glyph.draw(pen)
            left, bottom, right, top = pen.bounds
            with self.subTest(char=char):
                self.assertGreater(right, left)
                self.assertGreater(top, bottom)
                self.assertLessEqual(top, header.ascent)
                self.assertGreaterEqual(bottom, header.descent)
                self.assertLessEqual(right, glyph.width)
        for char, point in [("O", (378, 350)), ("e", (286, 369)), ("a", (290, 179))]:
            pen = PointInsidePen(self.glyphs, point)
            self.glyphs[self.cmap[ord(char)]].draw(pen)
            self.assertFalse(pen.getResult(), char)

    def test_all_display_text_is_covered(self):
        # Long "How it works" paragraphs and tour transcripts keep the system
        # face. Check short headings, the app name and every page title. — GPT-6.3 Astra
        for page in DOCS.glob("*.html"):
            source = page.read_text()
            if '<h1' not in source:
                self.assertIn('http-equiv="refresh"', source.lower())
                continue
            labels = re.findall(r'<h1\b[^>]*>(.*?)</h1>', source, re.S)
            self.assertEqual(len(labels), 1, page.name)
            labels += re.findall(r'<a class="brand"[^>]*>(.*?)</a>', source)
            if page.name == "index.html":
                source = re.sub(r"<!-- TOUR:start -->.*?<!-- TOUR:end -->", "", source, flags=re.S)
                labels += re.findall(r'<h2 id="[^"]+">(.*?)</h2>', source)
                labels += re.findall(r'<h3>(.*?)</h3>', source)
            else:
                labels += re.findall(r'<h2>(Set up .*?)</h2>', source)
            for label in labels:
                text = " ".join(html.unescape(re.sub(r'<[^>]+>', '', label)).split())
                with self.subTest(page=page.name, text=text):
                    self.assertFalse({c for c in text if ord(c) not in self.cmap})

    def test_single_local_font_and_current_cache_keys(self):
        asset = "./" + FONT.name + "?v=" + sha256(FONT.read_bytes()).hexdigest()[:12]
        css = (DOCS / "styles.css").read_text()
        self.assertEqual(css.count("@font-face"), 1)
        self.assertIn('font-family: "' + self.font["name"].getDebugName(1) + '"', css)
        self.assertIn('url("' + asset + '")', css)
        self.assertIn('--display: "' + display.NAME + '"', css)
        self.assertIn('font-display: swap;', css)
        self.assertIn('href="' + asset + '" as="font"', (DOCS / "index.html").read_text())


if __name__ == "__main__":
    unittest.main()
