#!/usr/bin/env python3
"""Offline SEO regression tests for DockLock's bilingual static website.

Run ``python3 Tests/WebsiteSEOTests.py`` from any directory, or pass
``--site /path/to/public-copy`` to validate an isolated copy. Only Python's
standard library is used; these checks never access the network or write files.
"""

import argparse
from collections import Counter
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import struct
import sys
import unittest
import xml.etree.ElementTree as ET

from WebsiteGuidesTests import expected_sitemap_routes, STABLE_VERSION


ROOT_URL = "https://docklock.greencat.cc/"
OG_IMAGE = ROOT_URL + "og-image.png"
# A prerelease may advance Info.plist while the stable website must stay pinned.
VERSION = STABLE_VERSION
RELEASE = "https://github.com/paarai/docklock/releases/tag/v" + VERSION
DOWNLOAD = (
    "https://github.com/paarai/docklock/releases/download/v"
    + VERSION + "/DockLock-" + VERSION + ".dmg"
)
PREVIEW_VERSION = "1.3.1"
PREVIEW_BASE = "https://github.com/paarai/docklock/releases/"
PREVIEW_DOWNLOAD = PREVIEW_BASE + "download/v" + PREVIEW_VERSION + "/DockLock-" + PREVIEW_VERSION + ".dmg"
ALTERNATES = {"zh-CN": ROOT_URL, "en": ROOT_URL + "en/", "x-default": ROOT_URL}
ROUTES = (("index.html", "zh-CN", ROOT_URL), ("en/index.html", "en", ROOT_URL + "en/"))
SITEMAP_NS = "http://www.sitemaps.org/schemas/sitemap/0.9"
XHTML_NS = "http://www.w3.org/1999/xhtml"


class PageParser(HTMLParser):
    """Collect only semantic HTML and metadata, without browser dependencies."""

    def __init__(self, source):
        super().__init__(convert_charrefs=True)
        self.html_languages = []
        self.metas = []
        self.links = []
        self.anchors = []
        self.ids = []
        self.titles = []
        self.headings = []
        self.json_scripts = []
        self.label_references = []
        self._head = False
        self._title = None
        self._heading = None
        self._json = None
        self.feed(source)
        self.close()

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "head":
            self._head = True
        if tag == "html":
            self.html_languages.append(attrs.get("lang", ""))
        if "id" in attrs:
            self.ids.append(attrs["id"])
        if "aria-labelledby" in attrs:
            self.label_references.extend(attrs["aria-labelledby"].split())
        if tag == "meta" and self._head:
            self.metas.append(attrs)
        if tag == "link" and self._head:
            self.links.append(attrs)
        if tag == "a" and "href" in attrs:
            self.anchors.append(attrs["href"])
        if tag == "title":
            self._title = []
        if re.fullmatch(r"h[1-6]", tag):
            self._heading = (int(tag[1]), [])
        if tag == "script" and attrs.get("type", "").lower() == "application/ld+json":
            self._json = []

    def handle_endtag(self, tag):
        if tag == "head":
            self._head = False
        if tag == "title" and self._title is not None:
            self.titles.append("".join(self._title).strip())
            self._title = None
        if re.fullmatch(r"h[1-6]", tag) and self._heading is not None:
            level, text = self._heading
            self.headings.append((level, "".join(text).strip()))
            self._heading = None
        if tag == "script" and self._json is not None:
            self.json_scripts.append("".join(self._json))
            self._json = None

    def handle_data(self, data):
        if self._title is not None:
            self._title.append(data)
        if self._heading is not None:
            self._heading[1].append(data)
        if self._json is not None:
            self._json.append(data)


class WebsiteSEOTests(unittest.TestCase):
    site = Path(__file__).resolve().parents[1] / "site"

    @classmethod
    def setUpClass(cls):
        cls.pages = {}
        for relative, language, canonical in ROUTES:
            source = (cls.site / relative).read_text(encoding="utf-8")
            cls.pages[language] = (PageParser(source), canonical)

    def meta(self, page, key, attribute="name"):
        matches = [item.get("content", "").strip() for item in page.metas
                   if item.get(attribute, "").lower() == key.lower()]
        self.assertEqual(len(matches), 1, "Expected one " + key + " meta tag")
        self.assertTrue(matches[0], key + " must be nonempty")
        return matches[0]

    def graph(self, page):
        self.assertEqual(len(page.json_scripts), 1, "Expected one JSON-LD script")
        data = json.loads(page.json_scripts[0])
        self.assertIsInstance(data, dict, "JSON-LD must be an object")
        self.assertEqual(data.get("@context"), "https://schema.org")
        graph = data.get("@graph")
        self.assertIsInstance(graph, list)
        self.assertTrue(graph)
        self.assertTrue(all(isinstance(node, dict) for node in graph))
        ids = [node.get("@id") for node in graph]
        self.assertTrue(all(isinstance(identifier, str) and identifier for identifier in ids))
        self.assertEqual(len(ids), len(set(ids)), "Duplicate JSON-LD graph IDs")
        return data, {node["@id"]: node for node in graph}

    def reference(self, node, key, expected):
        self.assertEqual(node.get(key), {"@id": expected}, key + " graph reference")

    def test_metadata_and_language_uniqueness(self):
        titles, descriptions = [], []
        for language, (page, _) in self.pages.items():
            with self.subTest(language=language):
                self.assertEqual(page.html_languages, [language])
                self.assertEqual(len(page.titles), 1)
                self.assertIn("DockLock", page.titles[0])
                titles.append(page.titles[0])
                descriptions.append(self.meta(page, "description"))
                robots = {part.strip().lower() for part in self.meta(page, "robots").split(",")}
                self.assertTrue({"index", "follow", "max-image-preview:large"} <= robots)
                self.assertFalse({"noindex", "nofollow", "none"} & robots)
        self.assertEqual(len(set(titles)), 2, "Localized titles must differ")
        self.assertEqual(len(set(descriptions)), 2, "Localized descriptions must differ")

    def test_canonical_and_reciprocal_hreflang(self):
        for language, (page, canonical) in self.pages.items():
            with self.subTest(language=language):
                canonicals = [link.get("href") for link in page.links
                              if "canonical" in link.get("rel", "").lower().split()]
                self.assertEqual(canonicals, [canonical])
                alternates = [link for link in page.links
                              if "alternate" in link.get("rel", "").lower().split()
                              and "hreflang" in link]
                self.assertEqual(len(alternates), 3)
                self.assertEqual({link["hreflang"]: link.get("href") for link in alternates}, ALTERNATES)

    def test_open_graph_and_twitter(self):
        for language, (page, canonical) in self.pages.items():
            with self.subTest(language=language):
                og = lambda key: self.meta(page, "og:" + key, "property")
                twitter = lambda key: self.meta(page, "twitter:" + key)
                self.assertIn("DockLock", og("title"))
                og("description")
                self.assertEqual(og("url"), canonical)
                self.assertEqual(og("type"), "website")
                self.assertEqual(og("site_name"), "DockLock")
                self.assertEqual(og("image"), OG_IMAGE)
                self.assertEqual(og("image:type"), "image/png")
                self.assertEqual(og("image:width"), "1200")
                self.assertEqual(og("image:height"), "630")
                alt = og("image:alt")
                self.assertIn("DockLock", alt)
                self.assertEqual(twitter("card"), "summary_large_image")
                self.assertIn("DockLock", twitter("title"))
                twitter("description")
                self.assertEqual(twitter("image"), OG_IMAGE)
                self.assertEqual(twitter("image:alt"), alt)
                self.assertRegex(alt.lower(), r"illustration|示意|插画|插圖|插图")

    def test_json_ld_entities_and_relationships(self):
        organization_id = ROOT_URL + "#organization"
        website_id = ROOT_URL + "#website"
        app_id = ROOT_URL + "#app"
        for language, (page, canonical) in self.pages.items():
            with self.subTest(language=language):
                _, graph = self.graph(page)
                for identifier in (organization_id, website_id, app_id, canonical + "#webpage"):
                    self.assertIn(identifier, graph)
                organization = graph[organization_id]
                self.assertEqual(organization.get("@type"), "Organization")
                self.assertEqual(organization.get("name"), "Greencat")
                website = graph[website_id]
                self.assertEqual(website.get("@type"), "WebSite")
                self.assertEqual(website.get("url"), ROOT_URL)
                self.assertEqual(website.get("name"), "DockLock")
                self.reference(website, "publisher", organization_id)
                app = graph[app_id]
                self.assertEqual(app.get("@type"), "SoftwareApplication")
                self.assertEqual(app.get("name"), "DockLock")
                # Accept author or publisher, while ensuring an organization reference.
                self.assertTrue(any(app.get(key) == {"@id": organization_id}
                                    for key in ("author", "publisher")))
                webpage = graph[canonical + "#webpage"]
                self.assertEqual(webpage.get("@type"), "WebPage")
                self.assertEqual(webpage.get("url"), canonical)
                self.assertEqual(webpage.get("inLanguage"), language)
                self.reference(webpage, "isPartOf", website_id)
                self.reference(webpage, "about", app_id)

                def check_references(value):
                    if isinstance(value, dict):
                        if set(value) == {"@id"}:
                            self.assertIn(value["@id"], graph, "Dangling graph reference")
                        for child in value.values():
                            check_references(child)
                    elif isinstance(value, list):
                        for child in value:
                            check_references(child)
                check_references(list(graph.values()))

    def test_application_version_download_and_free_offer(self):
        for language, (page, canonical) in self.pages.items():
            with self.subTest(language=language):
                _, graph = self.graph(page)
                app = graph[ROOT_URL + "#app"]
                self.assertEqual(app.get("applicationCategory"), "UtilitiesApplication")
                self.assertEqual(app.get("operatingSystem"), "macOS 13.0+")
                self.assertEqual(app.get("softwareVersion"), VERSION)
                self.assertEqual(app.get("downloadUrl"), DOWNLOAD)
                downloads = {href for href in page.anchors
                             if href.startswith("https://github.com/paarai/docklock/releases/")
                             and href.endswith((".dmg", ".zip"))}
                self.assertEqual(downloads, {DOWNLOAD, DOWNLOAD[:-4] + ".zip", PREVIEW_DOWNLOAD,
                                            PREVIEW_DOWNLOAD[:-4] + ".zip"},
                                  "Only the pinned stable and explicitly labeled preview downloads are allowed")
                relative = "index.html" if language == "zh-CN" else "en/index.html"
                source = (self.site / relative).read_text(encoding="utf-8")
                preview = re.search(r'<section id="cleanup"[^>]*>(.*?)</section>', source, re.S)
                self.assertIsNotNone(preview, "Missing dedicated prerelease section")
                section = preview.group(0)
                self.assertIn('data-release-channel="prerelease"', section)
                self.assertIn("v" + PREVIEW_VERSION, section)
                preview_links = set(PageParser(section).anchors)
                for suffix in [".dmg", ".zip"]:
                    self.assertIn(PREVIEW_DOWNLOAD[:-4] + suffix, preview_links)
                self.assertIn(PREVIEW_BASE + "download/v" + PREVIEW_VERSION + "/SHA256SUMS.txt", preview_links)
                self.assertIn(PREVIEW_BASE + "tag/v" + PREVIEW_VERSION, preview_links)
                outside = source[:preview.start()] + source[preview.end():]
                self.assertNotIn(PREVIEW_DOWNLOAD, outside, "Preview binary must not replace stable download buttons")
                self.assertEqual(len(re.findall(r'<article\b[^>]*class="cleanup-tier(?: excluded)?"', section)), 4)
                for text in (["预发布", "默认不勾选", "高风险排除", "不直接释放空间", "稳定版 v1.2.1"]
                             if language == "zh-CN" else
                             ["PRE-RELEASE", "Nothing preselected", "High-risk exclusions", "does not free space", "Stable v1.2.1"]):
                    self.assertIn(text, section)
                self.assertEqual(app.get("installUrl"), canonical + "#install")
                self.assertIn("install", page.ids)
                self.assertEqual(app.get("releaseNotes"), RELEASE)
                self.assertIs(app.get("isAccessibleForFree"), True)
                offer = app.get("offers")
                self.assertIsInstance(offer, dict)
                self.assertEqual(offer.get("@type"), "Offer")
                self.assertIn(offer.get("price"), (0, "0", "0.00"))
                self.assertEqual(offer.get("priceCurrency"), "USD")

    def test_no_fabricated_reviews_ratings_or_search_action(self):
        forbidden = {"aggregaterating", "rating", "review", "reviews", "ratingvalue", "ratingcount", "reviewcount"}
        for language, (page, _) in self.pages.items():
            with self.subTest(language=language):
                data, _ = self.graph(page)

                def inspect(value):
                    if isinstance(value, dict):
                        self.assertFalse(forbidden & {key.lower() for key in value})
                        types = value.get("@type", [])
                        if isinstance(types, str):
                            types = [types]
                        self.assertFalse({"SearchAction", "Review", "AggregateRating", "Rating"} & set(types))
                        for child in value.values():
                            inspect(child)
                    elif isinstance(value, list):
                        for child in value:
                            inspect(child)
                inspect(data)

    def test_png_signature_and_dimensions(self):
        data = (self.site / "og-image.png").read_bytes()
        self.assertGreaterEqual(len(data), 33)
        self.assertEqual(data[:8], b"\x89PNG\r\n\x1a\n")
        length, kind, width, height = struct.unpack(">I4sII", data[8:24])
        self.assertEqual((length, kind), (13, b"IHDR"))
        self.assertEqual((width, height), (1200, 630))

    def test_sitemap_routes_and_reciprocal_alternates(self):
        root = ET.parse(self.site / "sitemap.xml").getroot()
        self.assertEqual(root.tag, "{" + SITEMAP_NS + "}urlset")
        urls = root.findall("{" + SITEMAP_NS + "}url")
        # Homepage checks its required subset, not the whole site's old size.
        # Still reject duplicate/unknown routes and validate every present pair.
        expected = expected_sitemap_routes()
        locations = []
        for entry in urls:
            locs = entry.findall("{" + SITEMAP_NS + "}loc")
            self.assertEqual(len(locs), 1)
            location = (locs[0].text or "").strip()
            self.assertIn(location, expected, "Unknown sitemap route")
            locations.append(location)
            alternates = entry.findall("{" + XHTML_NS + "}link")
            self.assertEqual(len(alternates), 3)
            self.assertTrue(all(link.get("rel") == "alternate" for link in alternates))
            self.assertEqual({link.get("hreflang"): link.get("href") for link in alternates}, expected[location])
        self.assertEqual(len(locations), len(set(locations)), "Duplicate sitemap route")
        self.assertTrue({canonical for _, _, canonical in ROUTES} <= set(locations),
                        "Homepage routes must remain discoverable")

    def test_robots_allows_crawlers_and_declares_sitemap(self):
        text = (self.site / "robots.txt").read_text(encoding="utf-8")
        directives = []
        for line in text.splitlines():
            line = line.split("#", 1)[0].strip()
            if not line:
                continue
            self.assertIn(":", line, "Malformed robots directive")
            key, value = line.split(":", 1)
            directives.append((key.strip().lower(), value.strip()))
        self.assertIn(("user-agent", "*"), directives)
        self.assertIn(("sitemap", ROOT_URL + "sitemap.xml"), directives)
        agents, rules, groups = [], [], []
        for key, value in directives:
            if key == "user-agent":
                if rules:
                    groups.append((agents, rules))
                    agents, rules = [], []
                agents.append(value)
            elif key in ("allow", "disallow"):
                rules.append((key, value))
        if agents or rules:
            groups.append((agents, rules))
        wildcard_groups = [rules for agents, rules in groups if "*" in agents]
        self.assertTrue(wildcard_groups)
        self.assertTrue(any(("allow", "/") in rules for rules in wildcard_groups))
        self.assertFalse(any(key == "disallow" and value in ("/", "/*", "/*$")
                             for key, value in directives), "Do not block all crawlers")

    def test_heading_semantics_and_unique_ids(self):
        for language, (page, _) in self.pages.items():
            with self.subTest(language=language):
                duplicates = [identifier for identifier, count in Counter(page.ids).items() if count > 1]
                self.assertEqual(duplicates, [], "Duplicate HTML IDs")
                self.assertTrue(all(identifier.strip() for identifier in page.ids))
                self.assertEqual(sum(level == 1 for level, _ in page.headings), 1)
                self.assertTrue(page.headings)
                self.assertEqual(page.headings[0][0], 1)
                previous = 0
                for level, text in page.headings:
                    self.assertTrue(text, "Empty heading")
                    self.assertLessEqual(level, previous + 1, "Heading levels must not skip")
                    previous = level
                for identifier in page.label_references:
                    self.assertIn(identifier, page.ids, "Broken aria-labelledby reference")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--site", type=Path, default=WebsiteSEOTests.site,
                        help="Static site directory (default: repository site/)")
    args = parser.parse_args()
    WebsiteSEOTests.site = args.site.expanduser().resolve()
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(WebsiteSEOTests)
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    if result.wasSuccessful():
        print("PASS: {} offline website SEO checks ({}).".format(result.testsRun, WebsiteSEOTests.site))
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main())
