#!/usr/bin/env python3
"""Check release version ownership and signed-feed metadata without credentials."""
import base64
import contextlib
import io
import importlib.util
import json
from pathlib import Path
import plistlib
import hashlib
import http.server
import shlex
import threading
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET


def load(name: str, filename: str):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(filename))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


versions = load("release_version", "prepare-release.py")
feeds = load("release_feed", "create-appcast.py")


apple = load("apple_signing", "apple-signing.py")


class AppleSigning(unittest.TestCase):
    submission = "ab42336e-8cf9-4329-8dae-37aa12226221"
    options = ["--keychain", "Temporary chain", "--keychain-profile", "Profile"]
    signing = ["--force", "--options", "runtime", "--timestamp", "--sign", "Fixture", "Test.app"]

    @staticmethod
    def result(output="", error=""):
        return subprocess.CompletedProcess([], int(bool(error)), output, error)

    def test_timestamp_retries_only_one_identical_staged_component(self):
        unavailable = self.result(error="Test.app: The timestamp service is not available.\n")
        with patch.object(apple.subprocess, "run", side_effect=[unavailable, self.result()]) as run:
            apple.sign(self.signing)
            self.assertEqual([c.args[0] for c in run.call_args_list], [["codesign", *self.signing]] * 2)
        for failure, expected in [(unavailable, 2), (self.result(error="invalid identity"), 1)]:
            with patch.object(apple.subprocess, "run", return_value=failure) as run:
                with self.assertRaises(SystemExit):
                    apple.sign(self.signing)
                self.assertEqual(run.call_count, expected)

    @patch.object(time, "sleep")
    def test_offline_during_wait_resumes_the_same_upload(self, sleep):
        upload = self.result(json.dumps({"id": self.submission}))
        offline = self.result(error="Error: HTTPError(error: Error Domain=NSURLErrorDomain Code=-1009)")
        accepted = {"id": self.submission, "status": "Accepted"}
        # The hosted Mac dropped offline twice in under a second. Exercise
        # the observed failure and both other supported connection errors.
        dropped = self.result(error="Error Domain=NSURLErrorDomain Code=-1005")
        timeout = self.result(error="Error Domain=NSURLErrorDomain Code=-1001")
        responses = [upload, offline, offline, dropped, timeout, self.result(json.dumps(accepted))]
        with patch.object(apple.subprocess, "run", side_effect=responses) as run:
            self.assertEqual(apple.notarize("Test.zip", self.options), accepted)
            self.assertEqual([call.args[0] for call in sleep.call_args_list], [5, 15, 30, 60])
            common = [*self.options, "--output-format", "json"]
            self.assertEqual([c.args[0] for c in run.call_args_list],
                             [["xcrun", "notarytool", "submit", "Test.zip", *common]] +
                             [["xcrun", "notarytool", "wait", self.submission, *common]] * 5)

    @patch.object(time, "sleep")
    def test_failed_or_ambiguous_notarization_stays_failed(self, sleep):
        upload = self.result(json.dumps({"id": self.submission}))
        offline = self.result(error="NSURLErrorDomain Code=-1009")
        denied = self.result(error="HTTP status code: 401")
        wrong = self.result(json.dumps({"id": "00000000-0000-4000-8000-000000000000", "status": "Accepted"}))
        rejected = self.result(json.dumps({"id": self.submission, "status": "Invalid"}))
        for responses in ([offline], [upload, denied], [upload, wrong], [upload, rejected],
                          [upload, offline, denied], [upload, offline, wrong], [upload, offline, rejected],
                          [upload] + [offline] * 6):
            sleep.reset_mock()
            with self.subTest(responses=responses), patch.object(apple.subprocess, "run", side_effect=responses) as run:
                with self.assertRaises(SystemExit):
                    apple.notarize("Test.zip", self.options)
                self.assertEqual(run.call_count, len(responses))
                self.assertEqual([call.args[0] for call in sleep.call_args_list],
                                 [5, 15, 30, 60, 120][:max(0, len(responses) - 2)])
                self.assertEqual(sum(c.args[0][2] == "submit" for c in run.call_args_list), 1)


class ProductIdentity(unittest.TestCase):
    def test_launch_targets_one_app_even_after_an_upgrade_keeps_its_old_filename(self):
        startup = load("startup", "install-startup.py")
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            current = startup.installed_executable(root)
            self.assertEqual(current, root / "Hey Mac.app/Contents/MacOS/HelloChat")
            for bundle in ("HelloChat.app", "Hey Computer.app", "Hey Mac.app"):
                target = root / bundle / "Contents/MacOS/HelloChat"
                target.parent.mkdir(parents=True)
                target.touch()
                self.assertEqual(startup.installed_executable(root), target)
                target.unlink()
            current.touch()
            (root / "Hey Computer.app/Contents/MacOS/HelloChat").touch()
            with self.assertRaisesRegex(SystemExit, "one copy"):
                startup.installed_executable(root)

    def test_release_and_site_match_the_installed_brand(self):
        root = Path(__file__).resolve().parents[1]
        info = plistlib.loads((root / "Info.plist").read_bytes())
        name = info["CFBundleDisplayName"]
        self.assertEqual(name, info["CFBundleName"])
        stem = name.replace(" ", "-")
        repository = "https://github.com/EthanSK/" + stem.lower()
        self.assertEqual(info["SUFeedURL"], repository + "/releases/latest/download/appcast.xml")
        workflow = (root / ".github/workflows/release.yml").read_text()
        self.assertIn(stem + "-macOS-arm64.zip", workflow)
        self.assertIn(name + ".app", workflow)
        self.assertIn(repository + "/releases/download/", (root / "scripts/package-release.sh").read_text())
        for f in ["README.md", "Resources/AgentGuide.md", "docs/index.html", "docs/site.webmanifest",
                  "scripts/walkthrough/Draw.swift", ".github/workflows/release.yml"]:
            text = (root / f).read_text()
            self.assertIn(name, text, f)
            self.assertNotRegex(text, r"(?i)hey(?:[- ]|%20)computer", f)
        self.assertIn(repository + "/releases/latest", (root / "docs/index.html").read_text())


class Releases(unittest.TestCase):
    def published_download_commands(self) -> list[list[str]]:
        # Exercise both real workflow curl invocations; never a separate download helper. — GPT-6.1 Sol
        workflow = (Path(__file__).resolve().parent.parent / '.github/workflows/release.yml').read_text()
        return [shlex.split(line.strip()) for line in workflow.replace('\\\n', ' ').splitlines()
                if line.strip().startswith('curl ')]

    def test_workflow_github_downloads_bound_transport_retries(self):
        commands = self.published_download_commands()
        self.assertGreaterEqual(len(commands), 2)
        for command in commands:
            with self.subTest(command=command):
                self.assertIn('--http1.1', command)
                self.assertIn('--retry-all-errors', command)
                self.assertEqual(command[command.index('--retry') + 1], '3')
                self.assertEqual(command[command.index('--connect-timeout') + 1], '20')
                self.assertEqual(command[command.index('--max-time') + 1], '900')
                self.assertEqual(command[command.index('--retry-max-time') + 1], '900')

    def test_published_download_recovers_disconnect_but_rejects_bad_bytes(self):
        # Actual curl and checksum tools, tiny loopback fixtures only. A transport
        # retry cannot turn partial/corrupt published bytes into verified success.
        # Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        payload = b'pinned signed-release transport fixture' * 32
        counts: dict[str, int] = {}
        versions: list[str] = []
        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *_): pass
            def do_GET(self):
                versions.append(self.request_version)
                counts[self.path] = counts.get(self.path, 0) + 1
                self.send_response(200)
                self.send_header('Content-Length', str(len(payload)))
                self.end_headers()
                if self.path == '/partial' or self.path == '/recover' and counts[self.path] == 1:
                    self.wfile.write(payload[:7]); self.wfile.flush(); self.close_connection = True
                else:
                    self.wfile.write(b'x' * len(payload) if self.path == '/corrupt' else payload)
        with http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler) as server, tempfile.TemporaryDirectory() as temp:
            thread = threading.Thread(target=server.serve_forever, kwargs={'poll_interval': 0.05}, daemon=True)
            thread.start()
            try:
                root = Path(temp); destination = root / 'asset.zip'
                (root / 'SHA256SUMS').write_text(hashlib.sha256(payload).hexdigest() + '  asset.zip\n')
                command = self.published_download_commands()[-1]
                url_index = next(index for index, value in enumerate(command) if value.startswith('https://'))
                flags = command[1:url_index]
                for route, expected_success in [('recover', True), ('corrupt', False), ('partial', False)]:
                    with self.subTest(route=route):
                        result = subprocess.run(['curl', *flags, f'http://127.0.0.1:{server.server_port}/{route}', '-o', str(destination)], capture_output=True, text=True, timeout=15)
                        verified = result.returncode == 0 and subprocess.run(['shasum', '-a', '256', '-c', 'SHA256SUMS'], cwd=root, capture_output=True).returncode == 0
                        self.assertEqual(verified, expected_success, result.stderr)
                self.assertEqual(counts['/recover'], 2)
                self.assertEqual(counts['/partial'], 4, 'Initial attempt plus exactly three bounded retries')
                self.assertTrue(all(version == 'HTTP/1.1' for version in versions))
            finally:
                server.shutdown(); thread.join(timeout=2)
                self.assertFalse(thread.is_alive())

    def test_asr_only_resource_packaging_accepts_clean_and_reused_outputs(self):
        # Exercise the production packaging boundary with no dependency bundle,
        # as a clean FluidAudio 0.18.4 ASR-only build actually produces. Cached
        # 0.17.7 resources must neither mask that case nor survive the next app.
        script = Path(__file__).with_name('build.sh').read_text()
        start = script.index('resource_bundle="$app/Contents/Resources/FluidAudio_FluidAudio.bundle"')
        end = script.index('install -m 644 "$build_dir/checkouts/FluidAudio/LICENSE"', start)
        packaging = script[start:end]
        for reused in [False, True]:
            with self.subTest(reused=reused), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                app, binary = root / 'HelloChat.app', root / 'clean-release'
                resources = app / 'Contents/Resources'
                resources.mkdir(parents=True)
                binary.mkdir()
                other = resources / 'keep.txt'
                other.write_text('Unrelated app resource')
                old = resources / 'FluidAudio_FluidAudio.bundle'
                if reused:
                    old.mkdir()
                    stale = old / 'old-resource.txt'
                    stale.write_text('Previous SDK resource')
                    stale.chmod(0o444)
                result = subprocess.run(['zsh', '-euo', 'pipefail', '-c',
                                         'app="$1"; bin_dir="$2"\n' + packaging,
                                         '--', str(app), str(binary)], capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertFalse(old.exists())
                self.assertEqual(other.read_text(), 'Unrelated app resource')

    def test_signed_source_rejects_new_public_work_dirty_code_and_unrecorded_floor(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            origin = root / 'origin'
            peer = root / 'peer'

            def git(repo, *args):
                return subprocess.check_output(['git', '-C', repo, *args],
                                               text=True, stderr=subprocess.DEVNULL).strip()

            origin.mkdir()
            git(origin, 'init', '-b', 'main')
            git(origin, 'config', 'user.name', 'Release fixture')
            git(origin, 'config', 'user.email', 'release@example.invalid')
            info = {'CFBundleIdentifier': 'com.ethansk.HeyChat',
                    'CFBundleShortVersionString': '1.9.5', 'CFBundleVersion': '1133'}
            (origin / 'Info.plist').write_bytes(plistlib.dumps(info))
            git(origin, 'add', 'Info.plist')
            git(origin, 'commit', '-m', 'Common version')
            git(root, 'clone', str(origin), str(peer))
            installed = root / 'InstalledInfo.plist'
            installed.write_bytes(plistlib.dumps(info))
            self.assertEqual(versions.verify_local_release_source(peer, installed), git(peer, 'rev-parse', 'HEAD'))

            installed.write_bytes(plistlib.dumps(dict(info, CFBundleVersion='1134')))
            with self.assertRaisesRegex(RuntimeError, 'installed Hey Mac build floor'):
                versions.verify_local_release_source(peer, installed)
            installed.write_bytes(plistlib.dumps(info))
            (peer / 'Sources').mkdir()
            dirty = peer / 'Sources/Voice.swift'
            dirty.write_text('// Uncommitted runtime source')
            with self.assertRaisesRegex(RuntimeError, 'Commit Hey Mac build inputs'):
                versions.verify_local_release_source(peer, installed)
            dirty.unlink()

            git(origin, 'commit', '--allow-empty', '-m', 'Peer update')
            with self.assertRaisesRegex(RuntimeError, 'Reconcile origin/main'):
                versions.verify_local_release_source(peer, installed)
            git(peer, 'merge', '--ff-only', 'origin/main')
            self.assertEqual(versions.verify_local_release_source(peer, installed), git(origin, 'rev-parse', 'HEAD'))

    def test_bundle_advertises_the_existing_command_receipt_protocol(self):
        info = plistlib.loads((Path(__file__).resolve().parent.parent / 'Info.plist').read_bytes())
        self.assertIs(type(info.get('HChatCommandReceiptVersion')), int)
        self.assertEqual(info['HChatCommandReceiptVersion'], 1)
        allocated = versions.local_release_info(info, info)
        self.assertEqual(allocated['HChatCommandReceiptVersion'], 1)

    def test_local_releases_advance_both_numbers_without_installing_each_build(self):
        source = {'CFBundleIdentifier': 'com.ethansk.HeyChat',
                  'CFBundleShortVersionString': '1.5.0', 'CFBundleVersion': '1069',
                  'SUPublicEDKey': 'unchanged'}
        first = versions.local_release_info(source, source)
        second = versions.local_release_info(first, source)
        self.assertEqual((first['CFBundleShortVersionString'], first['CFBundleVersion']), ('1.5.1', '1070'))
        self.assertEqual((second['CFBundleShortVersionString'], second['CFBundleVersion']), ('1.5.2', '1071'))
        self.assertEqual(second['SUPublicEDKey'], 'unchanged')

    def test_local_release_exceeds_newer_installed_versions_and_rejects_bad_floors(self):
        source = {'CFBundleIdentifier': 'com.ethansk.HeyChat',
                  'CFBundleShortVersionString': '1.5.0', 'CFBundleVersion': '1069'}
        installed = dict(source, CFBundleShortVersionString='1.5.9', CFBundleVersion='1090')
        allocated = versions.local_release_info(source, installed)
        self.assertEqual((allocated['CFBundleShortVersionString'], allocated['CFBundleVersion']), ('1.5.10', '1091'))
        for invalid in [dict(installed, CFBundleIdentifier='another.app'),
                        dict(installed, CFBundleVersion='bad'),
                        dict(installed, CFBundleShortVersionString='latest')]:
            with self.assertRaises(ValueError): versions.local_release_info(source, invalid)

    def test_local_cli_allocates_only_the_owned_artifact(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            artifact, installed, output = [root / name for name in ['built.plist', 'installed.plist', 'manifest.json']]
            info = {'CFBundleIdentifier': 'com.ethansk.HeyChat',
                    'CFBundleShortVersionString': '1.5.0', 'CFBundleVersion': '1069'}
            for path in [artifact, installed]: path.write_bytes(plistlib.dumps(info))
            arguments = ['prepare-release', '--local', '--plist', str(artifact), '--installed-plist', str(installed),
                         '--commit', 'a' * 40, '--output', str(output)]
            with patch.object(sys, 'argv', arguments), contextlib.redirect_stdout(io.StringIO()): versions.main()
            self.assertEqual(plistlib.loads(installed.read_bytes()), info)
            self.assertEqual(plistlib.loads(artifact.read_bytes())['CFBundleVersion'], '1070')
            self.assertEqual(json.loads(output.read_text())['version'], '1.5.1')

    def test_signed_floor_preserves_other_fields_and_rejects_concurrent_edits(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source, baseline, built = [root / name for name in ['source.plist', 'baseline.plist', 'built.plist']]
            info = {'CFBundleIdentifier': 'com.ethansk.HeyChat', 'CFBundleShortVersionString': '1.5.0',
                    'CFBundleVersion': '1069', 'SUPublicEDKey': 'unchanged'}
            for path in [source, baseline]: path.write_bytes(plistlib.dumps(info))
            built.write_bytes(plistlib.dumps(dict(info, CFBundleShortVersionString='1.5.1', CFBundleVersion='1070',
                                                  GeneratedBundleOnly='not a source setting')))
            versions.record_local_release(source, baseline, built)
            self.assertEqual(plistlib.loads(source.read_bytes()), dict(info, CFBundleShortVersionString='1.5.1', CFBundleVersion='1070'))
            self.assertFalse(list(root.glob('.Info.release.*')))
            edited = dict(info, SUPublicEDKey='new user edit')
            source.write_bytes(plistlib.dumps(edited))
            with self.assertRaises(RuntimeError): versions.record_local_release(source, baseline, built)
            self.assertEqual(plistlib.loads(source.read_bytes()), edited)

    def test_repeated_main_pushes_keep_versions_unique_and_builds_above_installed(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            info = root / 'Info.plist'; releases = root / 'releases.json'; output = root / 'manifest.json'
            source = {'CFBundleShortVersionString': '1.0.0', 'CFBundleVersion': '72'}
            previous = []
            results = []
            for iteration in range(2):
                info.write_bytes(plistlib.dumps(source))
                releases.write_text(json.dumps(previous))
                arguments = ['prepare-release', '--releases', str(releases), '--plist', str(info),
                    '--run-number', '1', '--commit', str(iteration) * 40, '--output', str(output)]
                # Reusing run number 1 also exercises a restored CI counter or
                # rerun: the published manifest still forces increasing builds.
                receipt = json.dumps(results[-1] if results else {}).encode()
                with patch.object(sys, 'argv', arguments), patch.object(versions.urllib.request, 'urlopen', return_value=io.BytesIO(receipt)), contextlib.redirect_stdout(io.StringIO()):
                    versions.main()
                result = json.loads(output.read_text()); results.append(result)
                previous = [{'tag_name': result['tag'], 'assets': [{'name': 'release-manifest.json',
                    'browser_download_url': 'https://github.com/EthanSK/hey-mac/releases/download/' + result['tag'] + '/release-manifest.json'}]}]
            self.assertEqual([result['version'] for result in results], ['1.0.0', '1.0.1'])
            self.assertGreater(results[0]['build'], 72)
            self.assertGreater(results[1]['build'], results[0]['build'])

    def test_first_release_and_automatic_patch(self):
        self.assertEqual(versions.release_version("1.0.0", []), "1.0.0")
        self.assertEqual(versions.release_version("1.0.0", [{"tag_name": "v1.0.0"}]), "1.0.1")

    def test_public_update_exceeds_installed_preview_build(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            info = root / 'Info.plist'; releases = root / 'releases.json'; output = root / 'manifest.json'
            info.write_bytes(plistlib.dumps({'CFBundleShortVersionString': '1.0.0', 'CFBundleVersion': '1026'}))
            releases.write_text('[]')
            arguments = ['prepare-release', '--releases', str(releases), '--plist', str(info),
                         '--run-number', '14', '--commit', 'a' * 40, '--output', str(output)]
            with patch.object(sys, 'argv', arguments), contextlib.redirect_stdout(io.StringIO()):
                versions.main()
            self.assertEqual(json.loads(output.read_text())['build'], 1027)

    def test_numeric_order_and_new_source_baseline(self):
        releases = [{"tag_name": "v1.0.9"}, {"tag_name": "v1.0.10"}]
        self.assertEqual(versions.release_version("1.0.0", releases), "1.0.11")
        self.assertEqual(versions.release_version("2.0.0", releases), "2.0.0")

    def test_draft_and_unrelated_tags_do_not_advance_public_version(self):
        self.assertEqual(versions.release_version("1.0.0", [
            {"tag_name": "v9.0.0", "draft": True}, {"tag_name": "v3.0.0", "prerelease": True},
            {"tag_name": "archive-before-rename"}]), "1.0.0")

    def test_feed_uses_archive_bytes_and_signed_bundle_identity(self):
        info = {"CFBundleName": "Hey Mac", "CFBundleDisplayName": "HelloChat",
                "CFBundleShortVersionString": "1.0.1", "CFBundleVersion": "1002",
                "SUPublicEDKey": base64.b64encode(bytes(32)).decode(), "LSMinimumSystemVersion": "15.0"}
        signature = base64.b64encode(bytes(64)).decode()
        with tempfile.TemporaryDirectory() as temp:
            archive = Path(temp) / "app.zip"
            archive.write_bytes(b"signed archive fixture")
            root = ET.fromstring(feeds.create_feed(info, archive, signature,
                "https://github.com/EthanSK/hey-mac/releases/download/v1.0.1/Hey-Mac-macOS-arm64.zip"))
            self.assertEqual(root.findtext("channel/title"), "Hey Mac updates")
            self.assertEqual(root.findtext("channel/item/title"), "Hey Mac 1.0.1")
            enclosure = root.find("channel/item/enclosure")
            self.assertEqual(enclosure.attrib["length"], str(archive.stat().st_size))
            self.assertEqual(enclosure.attrib["{" + feeds.SPARKLE + "}version"], "1002")
            self.assertEqual(enclosure.attrib["{" + feeds.SPARKLE + "}edSignature"], signature)
            for url in ["http://github.com/file", "https://example.com/file", "https://secret@github.com/file"]:
                with self.assertRaises(ValueError): feeds.create_feed(info, archive, signature, url)
            with self.assertRaises(ValueError): feeds.create_feed(info, archive, "bad signature", "https://github.com/file")


if __name__ == "__main__":
    unittest.main()
