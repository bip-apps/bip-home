"""Optional browser regression with an entirely synthetic admin server.

Run: python web/tests/test_layout.py (Playwright + Chromium needed for development only).
No real server, network requests, credentials, or job execution.
"""
import os
from pathlib import Path
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright

STATIC = Path(__file__).resolve().parents[1] / "app" / "static"
NOW = 1760000000
FACTS = {
    "done": ["1"], "apps": ["bippic bipplay"], "access": ["lan tailscale"],
    "version": ["test-version"], "disk_gb": ["820"], "mem_gb": ["16"],
    "last_backup": [str(NOW - 3600)], "last_backup_status": ["ok"],
    "backup_dir": ["/mnt/backup-disk/bip"], "email": ["test@example.invalid"],
    "address": ["bippic lan https://test.local.invalid"],
}
STATIC_FILES = {
    "/": ("index.html", "text/html"), "/static/style.css": ("style.css", "text/css"),
    "/static/app.js": ("app.js", "application/javascript"), "/static/icon.svg": ("icon.svg", "image/svg+xml"),
}
def mock(route):
    path = urlparse(route.request.url).path
    if path in STATIC_FILES:
        filename, mime = STATIC_FILES[path]
        return route.fulfill(body=(STATIC / filename).read_text(encoding="utf-8"), content_type=mime)
    if path == "/api/run":
        # Only the dashboard's simulated read-only doctor job may be requested.
        if route.request.post_data_json.get("action") != "doctor":
            raise AssertionError("Unexpected job")
        response = {"ok": True, "job": "doctor-fixture"}
    else:
        response = {
            "/api/me": {"auth": True, "hasPassword": True, "csrf": "test-only", "box": "test"},
            "/api/jobs": {"jobs": []},
            "/api/facts": {"emits": FACTS},
            "/api/job": {"ok": True, "done": True, "rc": 0, "offset": 40, "data": "[ok] Test checks reported no issues"},
            "/api/backups": {"emits": {"backup": [f"{NOW - 3600} 120008 bip-home-test.tar.gz"]}},
            "/api/buddy": {"emits": {
                "buddy_to": [f"1|Example|lan|{NOW-3600}|{NOW-3500}||4000000000|200|0||0|1"],
                "buddy_warn": ["1|No recovery kit yet."]}},
        }.get(path)
    if response is None:
        return route.fulfill(status=404, content_type="application/json", body='{"error":"Fixture unavailable"}')
    route.fulfill(json=response)

def bounds(page):
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth + 1"), "Horizontal page overflow"
    assert page.locator("#tabs a").count() == 7
    for item in page.locator("#tabs a").all():
        box = item.bounding_box()
        assert box and box["x"] >= -1 and box["x"] + box["width"] <= page.viewport_size["width"] + 1, item.inner_text()
        assert box["height"] >= 48, item.inner_text()

def run():
    with sync_playwright() as pw:
        executable = os.environ.get("CHROMIUM_PATH")
        browser = pw.chromium.launch(executable_path=executable, headless=True)
        for width, height, fontsize in [(320,640,100), (390,844,100), (768,900,100), (1280,900,100), (390,844,200)]:
            page = browser.new_page(viewport={"width": width, "height": height}, reduced_motion="reduce")
            page.route("**/*", mock)
            page.add_init_script("Date.now = () => 1760000000000")
            page.goto("http://bip-layout.test/#status")
            page.locator(".service-tile").first.wait_for()
            page.locator("text=No issues reported by these checks.").wait_for()
            if fontsize != 100:
                page.add_style_tag(content=f"html {{ font-size: {fontsize}%; }}")
            bounds(page)
            assert page.locator('#tabs a[aria-current="page"]').inner_text() == "Status"
            page.locator("#tabs a").first.focus()
            page.keyboard.press("Tab")
            assert page.evaluate("getComputedStyle(document.activeElement).outlineStyle") == "solid", "Missing keyboard focus"
            page.keyboard.press("Enter")
            page.locator('#tabs a[href="#invite"][aria-current="page"]').wait_for()
            assert page.evaluate("document.activeElement.getAttribute('href')") == "#invite"
            page.locator('#tabs a[href="#status"]').click()
            page.locator(".service-tile").first.wait_for()
            page.evaluate("document.activeElement.blur()")
            screenshot_dir = os.environ.get("BIP_SCREENSHOTS")
            if screenshot_dir and fontsize == 100 and width in (390,1280):
                page.screenshot(path=str(Path(screenshot_dir) / f"status-{width}.png"), full_page=True)
            for section in ["backups", "invite", "connect", "updates", "access", "settings"]:
                page.locator(f'#tabs a[href="#{section}"]').click()
                page.wait_for_function("(section) => document.querySelector('#tabs a[aria-current=page]')?.getAttribute('href') === '#' + section", arg=section)
                if section == "backups":
                    page.locator("text=Archive reported OK").wait_for()
                    page.locator("text=Not checked yet").wait_for()
                bounds(page)
                if screenshot_dir and section == "backups" and fontsize == 100 and width == 390:
                    page.screenshot(path=str(Path(screenshot_dir) / f"backups-{width}.png"), full_page=True)
            page.close()
            print(f"{width}px, {fontsize}%: all seven admin pages and keyboard focus passed")
        browser.close()

if __name__ == "__main__":
    run()
