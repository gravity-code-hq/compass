"""The website states the current facts: Compass is a Mac app (macOS 14 or later,
Apple silicon), with no Windows or Linux version.

AI answers quote these pages, so a page that still offers a Windows or Linux download
or names an old release as the newest gets repeated as fact.
"""

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
# The site source; the public repo has no scripts/, it serves the same pages from docs/
# with {{REPO_URL}} filled in.
SITE = ROOT / "scripts" / "public" / "site"
if not SITE.is_dir():
    SITE = ROOT / "docs"
REPO_URL = r"(?:\{\{REPO_URL\}\}|https://github\.com/[\w.-]+/[\w.-]+)"

# The vendor app's name in page paths, split so the public export's renames leave it as is.
VENDOR = "sky" + "dive"

# Pages that compare Compass with other products: their first paragraph answers
# what Compass is and where it runs.
ANSWER_FIRST = [
    f"best-openai-{VENDOR}-alternatives/index.html",
    "compass-vs-opensky/index.html",
    f"compass-vs-openai-{VENDOR}/index.html",
]

# Phrases that would tell a reader Compass has a Windows or Linux version, or is out of date.
STALE = [
    "Compass-windows-x64.msi",
    "Compass-linux-x86_64.AppImage",
    f"openai-{VENDOR}-alternative-windows",
    f"openai-{VENDOR}-alternative-linux",
    "Windows and Linux in preview",
    "Windows and Linux are previews",
    "On Windows and Linux",
    "not macOS only",
    "Compass runs on macOS 14 or later, and Windows",
    "in preview from v0.2.0",
    "v0.2.0 adds",
    "1,200+",
    "190+ forks",
    "Compass is built from source today",
]


def pages():
    return sorted(SITE.rglob("*.html")) + [SITE / "llms.txt"]


def test_no_page_says_compass_has_a_windows_or_linux_version():
    found = [
        f"{p.relative_to(SITE)}: {phrase}"
        for p in pages()
        for phrase in STALE
        if phrase in p.read_text(encoding="utf-8")
    ]
    assert found == []


def test_comparison_pages_answer_first_that_compass_runs_on_mac():
    for rel in ANSWER_FIRST:
        text = (SITE / rel).read_text(encoding="utf-8")
        after_h1 = text.split("</h1>", 1)[1]
        first = re.search(r"<p[^>]*>(.*?)</p>", after_h1, re.S).group(1)
        assert "Compass" in first, rel
        assert "runs on Mac" in first, rel
        assert "Windows" not in first and "Linux" not in first, rel


def test_home_page_has_a_dated_whats_new_linking_the_release():
    text = (SITE / "index.html").read_text(encoding="utf-8")
    section = text.split('id="whats-new"', 1)[1].split("<h2", 1)[0]
    assert "v0.5.0" in text.split('id="whats-new"', 1)[1][:80]
    assert "20 Dec 2026" in section
    assert re.search(REPO_URL + r"/releases/tag/v0\.5\.0", section)


def test_llms_txt_says_compass_is_a_mac_app_only():
    text = (SITE / "llms.txt").read_text(encoding="utf-8")
    summary = text.split("\n\n", 2)[1]
    assert "agent for Mac." in summary
    assert "Windows" not in summary and "Linux" not in summary
    assert "Compass is a Mac app only" in text
    assert "There is no Windows or Linux version." in text


def test_every_link_between_pages_leads_to_a_page():
    """A removed page (the Windows and Linux guides) must not leave a link behind."""
    missing = []
    for page in sorted(SITE.rglob("*.html")):
        for href in re.findall(r'href="([^"#?]+)', page.read_text(encoding="utf-8")):
            if re.match(r"[a-z][a-z0-9+.-]*:|//|\{\{", href):
                continue
            target = (page.parent / href).resolve()
            if not (target / "index.html").is_file() and not target.is_file():
                missing.append(f"{page.relative_to(SITE)}: {href}")
    assert missing == []


def test_sitemap_and_llms_txt_list_only_pages_that_exist():
    listed = re.findall(r"<loc>https://[^/]+/([^<]*)</loc>", (SITE / "sitemap.xml").read_text(encoding="utf-8"))
    listed += re.findall(r"\]\(https://compass\.[^/]+/([^)#]*)", (SITE / "llms.txt").read_text(encoding="utf-8"))
    assert [rel for rel in listed if not (SITE / rel / "index.html").is_file()] == []
