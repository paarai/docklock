#!/usr/bin/env python3
"""Mutation checks for the real website regression suites (standard library only).

Fixtures are isolated copies in a TemporaryDirectory. Neither the source website
nor browser/account state is changed. A negative fixture must be rejected by the
actual SEO/guide assertion, not by a separate imitation of its implementation.
"""

import io
import json
import plistlib
import subprocess
import sys
from pathlib import Path
import re
import shutil
import tempfile
import unittest
import xml.etree.ElementTree as ET

import WebsiteGuidesTests as guides
import WebsiteSEOTests as seo


class WebsiteContractTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="docklock-website-contract-")
        self.addCleanup(self.temporary.cleanup)
        directory = Path(self.temporary.name).resolve()
        self.assertTrue(directory.is_absolute() and directory.is_dir())
        self.site = directory / "site"
        shutil.copytree(Path(__file__).resolve().parents[1] / "site", self.site)

    def run_check(self, original, method):
        # A subclass owns its fixture path; do not mutate the imported suite's
        # class globals or skip setup/real parsing.
        fixture = type("FixtureChecks", (original,), {"site": self.site})
        suite = unittest.TestSuite([fixture(method)])
        output = io.StringIO()
        result = unittest.TextTestRunner(stream=output, verbosity=2).run(suite)
        self.assertEqual(result.testsRun, 1)
        self.assertFalse(result.errors, output.getvalue())
        return result, output.getvalue()

    def rejected(self, original, method):
        result, output = self.run_check(original, method)
        self.assertFalse(result.wasSuccessful(), "Mutation was falsely accepted:\n" + output)
        self.assertTrue(result.failures, output)

    def change(self, relative, old, new):
        path = self.site / relative
        source = path.read_text(encoding="utf-8")
        self.assertEqual(source.count(old), 1, "Fixture replacement must target one real value")
        path.write_text(source.replace(old, new, 1), encoding="utf-8")

    def sitemap(self):
        return ET.parse(self.site / "sitemap.xml")

    def save_sitemap(self, tree):
        tree.write(self.site / "sitemap.xml", encoding="utf-8", xml_declaration=True)

    def reject_sitemap(self, both=True):
        if both:
            self.rejected(seo.WebsiteSEOTests, "test_sitemap_routes_and_reciprocal_alternates")
        self.rejected(guides.WebsiteGuidesTests,
                      "test_sitemap_six_canonical_routes_and_reciprocal_pairs")

    def change_article(self, mutate):
        path = self.site / "guides/keep-mac-awake/index.html"
        text = path.read_text(encoding="utf-8")
        match = re.search(r'(<script type="application/ld\+json">)(.*?)(</script>)', text)
        self.assertIsNotNone(match)
        graph = json.loads(match.group(2))
        article = next(node for node in graph["@graph"] if node.get("@type") == "TechArticle")
        mutate(article)
        path.write_text(text[:match.start(2)] + json.dumps(graph, ensure_ascii=False)
                        + text[match.end(2):], encoding="utf-8")

    def reject_article(self):
        self.rejected(guides.WebsiteGuidesTests,
                      "test_json_ld_truthful_article_and_site_entities")

    def test_ci_runs_every_website_suite_and_tracks_its_dependencies(self):
        workflow = (Path(__file__).resolve().parents[1] / ".github/workflows/pages.yml").read_text()
        for filename in ["WebsiteSEOTests.py", "WebsiteGuidesTests.py", "WebsiteContractTests.py",
                         "WebsiteThemeTests.cjs"]:
            with self.subTest(suite=filename):
                self.assertIn("- 'Tests/" + filename + "'", workflow)
                interpreter = "node" if filename.endswith(".cjs") else "python3"
                self.assertIn(interpreter + " Tests/" + filename, workflow)
        self.assertIn("- 'site/**'", workflow)
        self.assertIn("- 'Info.plist'", workflow)
        self.assertIn("id: upload", workflow)
        self.assertIn("steps.upload.outputs.artifact_id", workflow)
        self.assertIn("artifact_id: artifactId", workflow)
        self.assertIn("await core.getIDToken()", workflow)
        self.assertIn("core.setSecret(oidcToken)", workflow)
        self.assertIn("status.status === 'succeed'", workflow)
        self.assertIn("/cancel", workflow)

    def test_unmodified_fixture_passes_both_complete_suites(self):
        for original, count in [(seo.WebsiteSEOTests, 10), (guides.WebsiteGuidesTests, 8)]:
            fixture = type("FixtureChecks", (original,), {"site": self.site})
            suite = unittest.defaultTestLoader.loadTestsFromTestCase(fixture)
            output = io.StringIO()
            result = unittest.TextTestRunner(stream=output, verbosity=2).run(suite)
            self.assertEqual(result.testsRun, count)
            self.assertTrue(result.wasSuccessful(), output.getvalue())

    def test_preview_cannot_silently_replace_stable_download(self):
        path = self.site / "index.html"
        text = path.read_text()
        text = text.replace(seo.DOWNLOAD, seo.PREVIEW_DOWNLOAD, 1)
        path.write_text(text)
        self.rejected(seo.WebsiteSEOTests, "test_application_version_download_and_free_offer")

    def test_missing_preview_label_is_rejected(self):
        self.change("index.html", 'data-release-channel="prerelease"', 'data-release-channel="stable"')
        self.rejected(seo.WebsiteSEOTests, "test_application_version_download_and_free_offer")

    def test_preview_high_risk_exclusion_must_stay_visible(self):
        self.change("en/index.html", "Level 4 · High-risk exclusions", "Level 4 · Automatic cleanup")
        self.rejected(seo.WebsiteSEOTests, "test_application_version_download_and_free_offer")

    def test_homepage_subset_does_not_replace_whole_site_requirement(self):
        tree = self.sitemap()
        root = tree.getroot()
        for entry in list(root)[2:]:
            root.remove(entry)
        self.save_sitemap(tree)
        result, output = self.run_check(seo.WebsiteSEOTests,
                                       "test_sitemap_routes_and_reciprocal_alternates")
        self.assertTrue(result.wasSuccessful(), output)
        self.reject_sitemap(both=False)

    def test_unknown_sitemap_route_is_rejected(self):
        tree = self.sitemap()
        entries = list(tree.getroot())
        entries[-1].find("{" + guides.SITEMAP_NS + "}loc").text = guides.ROOT_URL + "unknown/"
        self.save_sitemap(tree)
        self.reject_sitemap()

    def test_duplicate_sitemap_route_is_rejected(self):
        tree = self.sitemap()
        root = tree.getroot()
        root.append(ET.fromstring(ET.tostring(root[0])))
        self.save_sitemap(tree)
        self.reject_sitemap()

    def test_missing_homepage_route_is_rejected(self):
        tree = self.sitemap()
        root = tree.getroot()
        root.remove(root[0])
        self.save_sitemap(tree)
        self.reject_sitemap()

    def test_wrong_reciprocal_alternate_is_rejected(self):
        tree = self.sitemap()
        links = list(tree.getroot())[-1].findall("{" + guides.XHTML_NS + "}link")
        links[0].set("href", guides.ROOT_URL)
        self.save_sitemap(tree)
        self.reject_sitemap()

    def test_missing_homepage_guide_link_is_rejected(self):
        self.change("index.html", 'href="/guides/keep-mac-awake/"', 'href="/#install"')
        self.rejected(guides.WebsiteGuidesTests,
                      "test_localized_home_related_guides_and_pinned_release_links")

    def test_missing_homepage_navigation_entry_is_rejected(self):
        self.change("en/index.html", '<a href="#guides">Guides</a>', "")
        self.rejected(guides.WebsiteGuidesTests,
                      "test_localized_home_related_guides_and_pinned_release_links")

    def test_missing_native_homepage_figure_is_rejected(self):
        path = self.site / "index.html"
        source = path.read_text(encoding="utf-8")
        changed, count = re.subn(r'<figure class="native-menu-preview">.*?</figure>', "", source)
        self.assertEqual(count, 1)
        path.write_text(changed, encoding="utf-8")
        self.rejected(guides.WebsiteGuidesTests, "test_native_screenshots_and_homepage_preview_figures")

    def test_missing_screenshot_dimensions_are_rejected(self):
        self.change("guides/keep-mac-awake/index.html", 'width="531" height="289"', 'height="289"')
        self.rejected(guides.WebsiteGuidesTests, "test_native_screenshots_and_homepage_preview_figures")

    def test_incorrect_screenshot_dimensions_are_rejected(self):
        self.change("en/guides/keep-mac-awake/index.html", 'width="695" height="289"',
                    'width="696" height="289"')
        self.rejected(guides.WebsiteGuidesTests, "test_native_screenshots_and_homepage_preview_figures")

    def test_wrong_language_screenshot_is_rejected(self):
        self.change("guides/keep-mac-awake/index.html", '/images/docklock-menu-zh.png',
                    '/images/docklock-menu-en.png')
        self.rejected(guides.WebsiteGuidesTests, "test_native_screenshots_and_homepage_preview_figures")

    def test_png_with_only_valid_header_is_rejected(self):
        path = self.site / "images/docklock-menu-zh.png"
        path.write_bytes(path.read_bytes()[:33])
        self.rejected(guides.WebsiteGuidesTests, "test_native_screenshots_and_homepage_preview_figures")

    def test_png_crc_corruption_is_rejected(self):
        path = self.site / "images/docklock-menu-en.png"
        data = bytearray(path.read_bytes())
        data[29] ^= 1  # Mutate IHDR CRC without changing dimensions.
        path.write_bytes(data)
        self.rejected(guides.WebsiteGuidesTests, "test_native_screenshots_and_homepage_preview_figures")

    def test_incorrect_article_route_is_rejected(self):
        self.change_article(lambda article: article.update(url=guides.ROOT_URL))
        self.reject_article()

    def test_missing_article_route_is_rejected(self):
        self.change_article(lambda article: article.pop("url"))
        self.reject_article()

    def test_wrong_software_identity_is_rejected(self):
        self.change_article(lambda article: article["about"].update(name="Unrelated App"))
        self.reject_article()

    def test_wrong_software_version_is_rejected(self):
        self.change_article(lambda article: article["about"].update(softwareVersion="0.0.0"))
        self.reject_article()

    def test_dangling_article_reference_is_rejected(self):
        self.change_article(lambda article: article.update(mainEntityOfPage={"@id": "missing"}))
        self.reject_article()

    def test_working_app_version_does_not_change_stable_website(self):
        # Run the actual SEO suite in an isolated checkout whose app is a future
        # prerelease; visible stable downloads and metadata must remain pinned.
        checkout = self.site.parent / "future-app-checkout"
        tests = checkout / "Tests"
        tests.mkdir(parents=True)
        source_tests = Path(__file__).resolve().parent
        for name in ["WebsiteSEOTests.py", "WebsiteGuidesTests.py"]:
            shutil.copyfile(source_tests / name, tests / name)
        (checkout / "Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": "999.0.0"}))
        result = subprocess.run([sys.executable, str(tests / "WebsiteSEOTests.py"), "--site", str(self.site)],
                                text=True, capture_output=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("10 offline website SEO checks", result.stdout)

    def test_missing_actual_download_is_rejected(self):
        self.change("guides/keep-mac-awake/index.html", 'href="' + guides.DOWNLOAD + '"',
                    'href="' + guides.RELEASE + '"')
        self.rejected(guides.WebsiteGuidesTests,
                      "test_localized_home_related_guides_and_pinned_release_links")


if __name__ == "__main__":
    unittest.main()
