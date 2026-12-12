#!/usr/bin/env python3
"""Offline regression checks for DockLock's bilingual guides and discovery links.

Run ``python3 Tests/WebsiteGuidesTests.py`` or supply ``--site /path/to/site``.
Only the standard library is used. The CLI reads files without network access,
executing JavaScript, modifying the site, or creating screenshot expectations.
PNG dimensions are read from each actual asset's IHDR, not hard-coded.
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
from urllib.parse import unquote, urljoin, urlsplit
import xml.etree.ElementTree as ET
import zlib


ROOT_URL = "https://docklock.greencat.cc/"
ORIGIN = urlsplit(ROOT_URL).netloc
SLUGS = ("lock-dock-to-one-monitor", "keep-mac-awake")
LANGUAGES = ("zh-CN", "en")
HOME = {"zh-CN": "/", "en": "/en/"}
SCREENSHOT = {language: "/images/docklock-menu-" + suffix + ".png"
              for language, suffix in (("zh-CN", "zh"), ("en", "en"))}
RELEASE_BASE = "https://github.com/paarai/docklock/releases/"
# Website advertises the stable release, not an unreleased/prerelease app build.
# Update this together with the visible downloads when promoting a stable release.
STABLE_VERSION = "1.2.1"
RELEASE = RELEASE_BASE + "tag/v" + STABLE_VERSION
DOWNLOAD = RELEASE_BASE + "download/v" + STABLE_VERSION + "/DockLock-" + STABLE_VERSION + ".dmg"
ZIP_DOWNLOAD = DOWNLOAD[:-4] + ".zip"
SITEMAP_NS = "http://www.sitemaps.org/schemas/sitemap/0.9"
XHTML_NS = "http://www.w3.org/1999/xhtml"


def guide_route(language, slug):
    return HOME[language] + "guides/" + slug + "/"


def canonical(route):
    return urljoin(ROOT_URL, route)


def alternates(slug=None):
    routes = HOME if slug is None else {
        language: guide_route(language, slug) for language in LANGUAGES}
    return {"zh-CN": canonical(routes["zh-CN"]),
            "en": canonical(routes["en"]),
            "x-default": canonical(routes["zh-CN"])}


def expected_sitemap_routes():
    """One known-route contract shared by homepage and whole-site checks."""
    expected = {canonical(HOME[language]): alternates() for language in LANGUAGES}
    expected.update({canonical(guide_route(language, slug)): alternates(slug)
                     for language in LANGUAGES for slug in SLUGS})
    return expected


def node_types(node):
    value = node.get("@type", [])
    return [value] if isinstance(value, str) else value


def walk_json(value):
    if isinstance(value, dict):
        yield value
        for child in value.values():
            yield from walk_json(child)
    elif isinstance(value, list):
        for child in value:
            yield from walk_json(child)


class PageParser(HTMLParser):
    """Small semantic collector; no third-party HTML or browser dependencies."""

    def __init__(self, source):
        super().__init__(convert_charrefs=True)
        self.languages = []
        self.titles = []
        self.metas = []
        self.links = []
        self.scripts = []
        self.json_scripts = []
        self.anchors = []
        self.images = []
        self.headings = []
        self.ids = []
        self.labels = []
        self.buttons = []
        self.nav_anchors = []
        self.figure_images = []
        self._head = False
        self._nav = 0
        self._figure = 0
        self._title = None
        self._heading = None
        self._json = None
        self.feed(source)
        self.close()

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "head":
            self._head = True
        if tag == "nav":
            self._nav += 1
        if tag == "figure":
            self._figure += 1
        if tag == "html":
            self.languages.append(attrs.get("lang", ""))
        if "id" in attrs:
            self.ids.append(attrs["id"])
        self.labels.extend(attrs.get("aria-labelledby", "").split())
        if tag == "meta" and self._head:
            self.metas.append(attrs)
        if tag == "link" and self._head:
            self.links.append(attrs)
        if tag == "script":
            self.scripts.append(attrs)
            if attrs.get("type", "").lower() == "application/ld+json":
                self._json = []
        if tag == "a" and "href" in attrs:
            self.anchors.append(attrs["href"])
            if self._nav:
                self.nav_anchors.append(attrs["href"])
        if tag == "img":
            self.images.append(attrs)
            if self._figure:
                self.figure_images.append(attrs)
        if tag == "button":
            self.buttons.append(attrs)
        if tag == "title":
            self._title = []
        if re.fullmatch(r"h[1-6]", tag):
            self._heading = (int(tag[1]), [])

    def handle_startendtag(self, tag, attrs):
        self.handle_starttag(tag, attrs)
        self.handle_endtag(tag)

    def handle_endtag(self, tag):
        if tag == "head":
            self._head = False
        if tag == "nav":
            self._nav = max(0, self._nav - 1)
        if tag == "figure":
            self._figure = max(0, self._figure - 1)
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


class WebsiteGuidesTests(unittest.TestCase):
    site = Path(__file__).resolve().parents[1] / "site"

    @classmethod
    def setUpClass(cls):
        cls.guides = {}
        cls.homes = {}
        for language in LANGUAGES:
            cls.homes[language] = PageParser(
                (cls.site / HOME[language].lstrip("/") / "index.html").read_text(encoding="utf-8"))
            for slug in SLUGS:
                route = guide_route(language, slug)
                path = cls.site / route.lstrip("/") / "index.html"
                cls.guides[language, slug] = PageParser(path.read_text(encoding="utf-8"))

    def meta(self, page, key, attribute="name"):
        values = [item.get("content", "").strip() for item in page.metas
                  if item.get(attribute, "").lower() == key.lower()]
        self.assertEqual(len(values), 1, "Expected one " + key + " meta tag")
        self.assertTrue(values[0], key + " must not be empty")
        return values[0]

    def local_routes(self, hrefs, route):
        result = set()
        for href in hrefs:
            url = urlsplit(urljoin(canonical(route), href))
            if url.scheme == "https" and url.netloc == ORIGIN:
                result.add(url.path)
        return result

    def test_localized_titles_descriptions_and_headings(self):
        titles, descriptions = [], []
        for (language, slug), page in self.guides.items():
            with self.subTest(language=language, slug=slug):
                self.assertEqual(page.languages, [language])
                self.assertEqual(len(page.titles), 1)
                self.assertIn("DockLock", page.titles[0])
                title = page.titles[0]
                description = self.meta(page, "description")
                titles.append(title)
                descriptions.append(description)
                if language == "zh-CN":
                    self.assertRegex(title, r"[\u4e00-\u9fff]")
                    self.assertRegex(description, r"[\u4e00-\u9fff]")
                else:
                    self.assertRegex(title, r"[A-Za-z]")
                    self.assertNotRegex(title, r"[\u4e00-\u9fff]")
                    self.assertNotRegex(description, r"[\u4e00-\u9fff]")
                self.assertEqual(sum(level == 1 for level, _ in page.headings), 1)
                previous = 0
                for level, text in page.headings:
                    self.assertTrue(text, "Empty heading")
                    self.assertLessEqual(level, previous + 1, "Skipped heading level")
                    previous = level
                duplicates = [key for key, count in Counter(page.ids).items() if count > 1]
                self.assertFalse(duplicates, "Duplicate HTML IDs: " + repr(duplicates))
                self.assertNotIn("", page.ids)
                self.assertTrue(set(page.labels) <= set(page.ids), "Unresolved aria-labelledby")
        self.assertEqual(len(set(titles)), 4, "Guide titles must be distinct and localized")
        self.assertEqual(len(set(descriptions)), 4, "Guide descriptions must be distinct and localized")

    def test_canonical_and_reciprocal_alternates(self):
        for (language, slug), page in self.guides.items():
            with self.subTest(language=language, slug=slug):
                links = [link.get("href") for link in page.links
                         if "canonical" in link.get("rel", "").lower().split()]
                self.assertEqual(links, [canonical(guide_route(language, slug))])
                links = [link for link in page.links
                         if "alternate" in link.get("rel", "").lower().split()
                         and "hreflang" in link]
                self.assertEqual(len(links), 3)
                self.assertEqual({link["hreflang"]: link.get("href") for link in links},
                                 alternates(slug))

    def test_shared_styles_theme_and_local_assets(self):
        for (language, slug), page in self.guides.items():
            route = guide_route(language, slug)
            with self.subTest(language=language, slug=slug):
                styles = self.local_routes([link.get("href", "") for link in page.links
                                           if "stylesheet" in link.get("rel", "").split()], route)
                self.assertTrue({"/style.css", "/guides.css"} <= styles)
                scripts = self.local_routes([script.get("src", "") for script in page.scripts
                                             if "src" in script], route)
                self.assertIn("/app.js", scripts)
                toggles = [button for button in page.buttons if button.get("id") == "theme-toggle"]
                self.assertEqual(len(toggles), 1)
                self.assertTrue(toggles[0].get("aria-label", "").strip())
                for asset in styles | scripts:
                    self.assertTrue((self.site / unquote(asset).lstrip("/")).is_file(), asset)

    def test_open_graph_and_twitter_use_existing_brand_image(self):
        self.assertTrue((self.site / "og-image.png").is_file())
        for (language, slug), page in self.guides.items():
            with self.subTest(language=language, slug=slug):
                og = lambda key: self.meta(page, "og:" + key, "property")
                twitter = lambda key: self.meta(page, "twitter:" + key)
                self.assertEqual(og("url"), canonical(guide_route(language, slug)))
                self.assertEqual(og("title"), page.titles[0])
                self.assertEqual(og("description"), self.meta(page, "description"))
                self.assertIn(og("type"), ("article", "website"))
                self.assertEqual(og("image"), ROOT_URL + "og-image.png")
                self.assertEqual(twitter("image"), ROOT_URL + "og-image.png")
                self.assertEqual(twitter("card"), "summary_large_image")
                self.assertEqual(twitter("title"), page.titles[0])
                self.assertEqual(twitter("description"), self.meta(page, "description"))
                self.assertTrue(og("image:alt"))
                self.assertTrue(twitter("image:alt"))

    def test_json_ld_truthful_article_and_site_entities(self):
        forbidden_keys = {"aggregaterating", "rating", "review", "reviews", "ratingvalue",
                          "ratingcount", "reviewcount"}
        forbidden_types = {"SearchAction", "HowTo", "Review", "AggregateRating", "Rating"}
        for (language, slug), page in self.guides.items():
            with self.subTest(language=language, slug=slug):
                self.assertTrue(page.json_scripts, "Missing JSON-LD")
                documents = [json.loads(source) for source in page.json_scripts]
                self.assertTrue(all(isinstance(doc, dict) for doc in documents))
                self.assertTrue(all(doc.get("@context") == "https://schema.org" for doc in documents))
                nodes = [node for doc in documents for node in walk_json(doc)]
                by_type = {}
                by_id = {}
                for node in nodes:
                    self.assertFalse(forbidden_keys & {key.lower() for key in node})
                    self.assertFalse(forbidden_types & set(node_types(node)))
                    for kind in node_types(node):
                        by_type.setdefault(kind, []).append(node)
                    if "@id" in node and len(node) > 1:
                        identifier = node["@id"]
                        self.assertNotIn(identifier, by_id, "Duplicate JSON-LD entity ID")
                        by_id[identifier] = node
                for node in nodes:
                    if set(node) == {"@id"}:
                        self.assertIn(node["@id"], by_id, "Dangling JSON-LD graph reference")
                for kind in ("TechArticle", "WebPage", "WebSite", "Organization"):
                    self.assertEqual(len(by_type.get(kind, [])), 1, "Expected one " + kind)
                article = by_type["TechArticle"][0]
                self.assertTrue(article.get("name") or article.get("headline"))
                self.assertEqual(article.get("inLanguage"), language)
                self.assertEqual(article.get("url"), canonical(guide_route(language, slug)))
                for key in ("name", "headline"):
                    if key in article:
                        self.assertTrue(isinstance(article[key], str) and article[key].strip())
                about = article.get("about")
                self.assertTrue(about, "TechArticle must identify the actual software")
                about_nodes = about if isinstance(about, list) else [about]
                resolved = [by_id.get(value.get("@id"), value) if isinstance(value, dict) else value
                            for value in about_nodes]
                self.assertTrue(any((isinstance(value, dict) and value.get("name") == "DockLock")
                                    or (isinstance(value, str) and "DockLock" in value)
                                    for value in resolved), "Article about must identify DockLock")
                webpage = by_type["WebPage"][0]
                self.assertEqual(webpage.get("url"), canonical(guide_route(language, slug)))
                self.assertEqual(webpage.get("inLanguage"), language)
                self.assertEqual(by_type["WebSite"][0].get("name"), "DockLock")
                self.assertEqual(by_type["WebSite"][0].get("url"), ROOT_URL)
                self.assertEqual(by_type["Organization"][0].get("name"), "Greencat")
                self.assertEqual(len(by_type.get("SoftwareApplication", [])), 1,
                                 "Identify the actual software and version, without ratings")
                for app in by_type["SoftwareApplication"]:
                    self.assertEqual(app.get("name"), "DockLock")
                    self.assertEqual(app.get("softwareVersion"), STABLE_VERSION)
                    self.assertEqual(app.get("url"), canonical(HOME[language]))
                    if "downloadUrl" in app:
                        self.assertEqual(app["downloadUrl"], DOWNLOAD)
                    if "releaseNotes" in app:
                        self.assertEqual(app["releaseNotes"], RELEASE)

    def test_localized_home_related_guides_and_pinned_release_links(self):
        allowed_release_links = {RELEASE, DOWNLOAD, ZIP_DOWNLOAD}
        for (language, slug), page in self.guides.items():
            route = guide_route(language, slug)
            with self.subTest(language=language, slug=slug):
                routes = self.local_routes(page.anchors, route)
                self.assertIn(HOME[language], routes, "Missing localized homepage link")
                other = next(item for item in SLUGS if item != slug)
                self.assertIn(guide_route(language, other), routes, "Missing related guide link")
                opposite = "en" if language == "zh-CN" else "zh-CN"
                self.assertIn(guide_route(opposite, slug), routes, "Missing guide language switch")
                releases = {href for href in page.anchors if href.startswith(RELEASE_BASE)}
                self.assertIn(DOWNLOAD, releases, "Guide must offer the actual pinned DMG download")
                self.assertTrue(releases <= allowed_release_links, "Unpinned or unexpected release URL")
                for href in page.anchors:
                    url = urlsplit(urljoin(canonical(route), href))
                    if url.scheme != "https" or url.netloc != ORIGIN:
                        continue
                    path = self.site / unquote(url.path).lstrip("/")
                    if url.path.endswith("/"):
                        path = path / "index.html"
                    self.assertTrue(path.is_file(), "Broken internal link: " + href)
                    if url.fragment and path.suffix == ".html":
                        target = PageParser(path.read_text(encoding="utf-8"))
                        self.assertIn(unquote(url.fragment), target.ids, "Broken fragment: " + href)
        for language, page in self.homes.items():
            with self.subTest(home=language):
                routes = self.local_routes(page.anchors, HOME[language])
                self.assertTrue({guide_route(language, slug) for slug in SLUGS} <= routes,
                                "Homepage must discover both localized guides")
                nav_routes = self.local_routes(page.nav_anchors, HOME[language])
                self.assertTrue(any(route.startswith(HOME[language] + "guides/")
                                    for route in nav_routes) or any(
                                        href.startswith("#") and href[1:] in page.ids
                                        and "guide" in href.lower() for href in page.nav_anchors),
                                "Homepage navigation must expose the guides")

    def check_screenshot(self, image, language):
        self.assertEqual(image.get("src"), SCREENSHOT[language])
        self.assertTrue(image.get("alt", "").strip(), "Screenshot needs descriptive alt text")
        self.assertEqual(image.get("loading"), "lazy")
        self.assertEqual(image.get("decoding"), "async")
        for key in ("width", "height"):
            self.assertRegex(image.get(key, ""), r"^[1-9][0-9]*$", "Missing positive " + key)
        path = self.site / SCREENSHOT[language].lstrip("/")
        self.assertTrue(path.is_file(), "Missing native screenshot: " + str(path))
        data = path.read_bytes()
        self.assertGreaterEqual(len(data), 33, "Truncated PNG header")
        self.assertEqual(data[:8], b"\x89PNG\r\n\x1a\n")
        # Validate complete chunks, CRC and compressed pixels, not only an IHDR
        # that a broken/truncated image could retain. Standard library only.
        offset, kinds, compressed = 8, [], bytearray()
        while offset < len(data):
            self.assertGreaterEqual(len(data) - offset, 12, "Truncated PNG chunk")
            size, chunk = struct.unpack(">I4s", data[offset:offset + 8])
            end = offset + 12 + size
            self.assertLessEqual(end, len(data), "Truncated PNG chunk payload")
            payload = data[offset + 8:end - 4]
            crc = struct.unpack(">I", data[end - 4:end])[0]
            self.assertEqual(zlib.crc32(chunk + payload) & 0xffffffff, crc,
                             "Corrupt PNG chunk CRC")
            kinds.append(chunk)
            if chunk == b"IDAT":
                compressed.extend(payload)
            offset = end
            if chunk == b"IEND":
                self.assertEqual(size, 0)
                break
        self.assertEqual(kinds[0], b"IHDR")
        self.assertEqual(kinds[-1], b"IEND", "PNG must have its complete end chunk")
        self.assertEqual(offset, len(data), "Unexpected data after PNG end")
        self.assertTrue(compressed, "PNG pixel data is missing")
        self.assertTrue(zlib.decompress(compressed), "PNG pixel data is empty")
        length, kind, width, height = struct.unpack(">I4sII", data[8:24])
        self.assertEqual((length, kind), (13, b"IHDR"))
        self.assertGreater(width, 0)
        self.assertGreater(height, 0)
        self.assertEqual((int(image["width"]), int(image["height"])), (width, height),
                         "Screenshot HTML dimensions must equal actual PNG dimensions")

    def test_native_screenshots_and_homepage_preview_figures(self):
        for (language, slug), page in self.guides.items():
            with self.subTest(language=language, slug=slug):
                for image in page.images:
                    self.assertIn("alt", image, "Every image needs an alt attribute")
                screenshots = [image for image in page.images
                               if image.get("src", "").startswith("/images/")]
                self.assertTrue(screenshots, "Guide must show its localized native screenshot")
                for image in screenshots:
                    self.check_screenshot(image, language)
        for language, page in self.homes.items():
            with self.subTest(home=language):
                screenshots = [image for image in page.figure_images
                               if image.get("src", "").startswith("/images/")]
                self.assertTrue(screenshots, "Homepage needs a native screenshot preview figure")
                for image in screenshots:
                    self.check_screenshot(image, language)

    def test_sitemap_six_canonical_routes_and_reciprocal_pairs(self):
        root = ET.parse(self.site / "sitemap.xml").getroot()
        self.assertEqual(root.tag, "{" + SITEMAP_NS + "}urlset")
        expected = expected_sitemap_routes()
        entries = root.findall("{" + SITEMAP_NS + "}url")
        self.assertEqual(len(entries), 6)
        locations = []
        for entry in entries:
            locs = entry.findall("{" + SITEMAP_NS + "}loc")
            self.assertEqual(len(locs), 1)
            location = (locs[0].text or "").strip()
            locations.append(location)
            self.assertIn(location, expected)
            links = entry.findall("{" + XHTML_NS + "}link")
            self.assertEqual(len(links), 3)
            self.assertTrue(all(link.get("rel") == "alternate" for link in links))
            self.assertEqual({link.get("hreflang"): link.get("href") for link in links},
                             expected[location])
        self.assertCountEqual(locations, expected)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--site", type=Path, default=WebsiteGuidesTests.site,
                        help="static site directory (default: repository/site)")
    args, unittest_args = parser.parse_known_args()
    WebsiteGuidesTests.site = args.site.expanduser().resolve()
    unittest.main(argv=[sys.argv[0]] + unittest_args)


if __name__ == "__main__":
    main()
