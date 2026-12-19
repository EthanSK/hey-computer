"""Keep the extension directory tied to the shipping Home rows and their examples."""
from html.parser import HTMLParser
from pathlib import Path
import re
import shutil
import subprocess
import unittest
import xml.etree.ElementTree as ET
from urllib.parse import urlsplit
from extension_pages import FEATURES, SITE, home, page

root = Path(__file__).resolve().parents[1]
docs = root / "docs"


class Tags(HTMLParser):
    def __init__(self, html):
        super().__init__()
        self.tags = []
        self.feed(html)
        self.close()

    def handle_starttag(self, tag, attrs):
        self.tags.append((tag, dict(attrs)))

    def fields(self, key):
        return [attrs[key] for _, attrs in self.tags if key in attrs]


class ExtensionTests(unittest.TestCase):
    def test_home_matches_native_including_special_rows(self):
        source = (root / "Sources/HomeExtensions.swift").read_text()
        titles = source.split("var title: String {", 1)[1].split("var symbol:", 1)[0]
        names = re.findall(r'case \.\w+: "([^"]+)"', titles)
        # Swift formatting can wrap any argument. Distinguish the section and
        # its companion controls from independent pages, and require those
        # controls to be explained on their owning page.
        rows = source + (root / "Sources/NotificationReplyView.swift").read_text()
        labels = re.findall(r'ExtensionLabel\(\s*symbol:\s*"[^"]+",\s*title:\s*"([^"]+)"', rows)

        for control in ("Command flash", "Codex lights", "Microphone lights"):
            self.assertEqual(labels.count(control), 1)
            labels.remove(control)
            self.assertIn(control, (docs / "lights-action.html").read_text())
        # The group picker and heading now share these two native title owners.
        sections = dict(re.findall(r'static let (\w+) = Self\(id: "[^"]+", title: "([^"]+)"\)', source))
        # Resolve the shared title rather than keeping a second app name in this test.
        app_source = (root / "Sources/AppCommands.swift").read_text().split("enum LightsActionApp {", 1)[1].split("}", 1)[0]
        app_name, = re.findall(r'static let name = "([^"]+)"', app_source)
        for key in re.findall(r'static let (\w+) = Self\(id: "[^"]+", title: LightsActionApp\.name\)', source):
            sections[key] = app_name
        for key in re.findall(r'ExtensionLabel\(\s*symbol:\s*"[^"]+",\s*title:\s*CommandSection\.(\w+)\.title', rows):
            if key != "custom":
                labels.append(sections[key])
        names += labels
        self.assertCountEqual(names, [row[0] for row in FEATURES.values()])
        self.assertCountEqual(Tags(home(docs)).fields("href"), ["./" + key + ".html" for key in FEATURES])

    def test_pages_have_working_examples_and_setup(self):
        slugs = list(FEATURES)
        for index, slug in enumerate(slugs):
            with self.subTest(page=slug):
                next_slug = slugs[(index + 1) % len(slugs)]
                tags = Tags(page(docs, slug, FEATURES[slug], next_slug))
                ids = tags.fields("id")
                self.assertEqual(len(ids), len(set(ids)))
                self.assertIn("setup", ids)
                self.assertIn("./#extensions", tags.fields("href"))
                if slug in ("lights-action", "music-lights"):
                    self.assertEqual(tags.fields("href").count("https://ethansk.github.io/lights-action/"), 1)
                    self.assertFalse(any("/mic-light/" in href for href in tags.fields("href")))
                self.assertIn("./" + next_slug + ".html", tags.fields("href"))
                self.assertEqual(sum(tag == "li" for tag, _ in tags.tags), 3)
                for value in tags.fields("href") + tags.fields("src"):
                    ref = urlsplit(value)
                    self.assertIn(ref.scheme, ("", "https"))
                    if ref.scheme:
                        continue
                    if ref.path in ("", "./"):
                        if ref.fragment:
                            if ref.path:
                                self.assertIn(ref.fragment, Tags((docs / "index.html").read_text()).fields("id"))
                            else:
                                self.assertIn(ref.fragment, ids)
                    elif not ref.path.endswith(".html"):
                        self.assertTrue((docs / ref.path).is_file(), ref.path)
                if slug == "lights-action":
                    self.assertEqual(tags.fields("data-scene"), ["blue", "accent"])
                    self.assertIn("range", tags.fields("type"))
                else:
                    self.assertGreaterEqual(len(tags.fields("data-result")), 2)

    def test_share_preview_matches_each_extension(self):
        for slug, feature in FEATURES.items():
            with self.subTest(page=slug):
                tags = Tags(page(docs, slug, feature, "lights-action"))
                meta = {a.get("name") or a.get("property"): a["content"]
                        for tag, a in tags.tags if tag == "meta" and "content" in a}
                self.assertEqual(meta["og:url"], SITE + slug + ".html")
                self.assertEqual(meta["twitter:card"], "summary_large_image")
                self.assertEqual(meta["og:title"], feature[0] + " · Hey Computer")
                self.assertEqual(meta["og:description"], feature[2])
                self.assertTrue(meta["og:image"].startswith(SITE + "og.png?v="))
                for key in ("title", "description", "image"):
                    self.assertEqual(meta["og:" + key], meta["twitter:" + key])

    def test_examples_need_no_live_inputs_or_remotes(self):
        for filename in ("mic-light.js", "examples.js"):
            script = (docs / filename).read_text()
            for blocked in ("getUserMedia", "getDisplayMedia", "fetch(", "WebSocket(", "https://"):
                self.assertNotIn(blocked, script)
        for name in ("LICENSE", "RoundedBoxGeometry.js", "three.module.min.js", "three.core.min.js"):
            self.assertTrue((docs / "three" / name).is_file())

    @unittest.skipUnless(shutil.which("node"), "Node.js is needed to check the demo scripts")
    def test_demo_scripts_parse(self):
        for script in ("examples.js", "mic-light.js"):
            with self.subTest(script=script):
                subprocess.run(["node", "--input-type=module", "--check"],
                               input=(docs / script).read_bytes(), check=True)

    def test_map_contains_full_directory(self):
        entries = ET.parse(docs / "sitemap.xml").findall(".//{*}loc")
        self.assertCountEqual([entry.text for entry in entries], [SITE] + [SITE + key + ".html" for key in FEATURES])


if __name__ == "__main__":
    unittest.main()
