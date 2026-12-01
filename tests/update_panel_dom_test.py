# Run with Playwright and its Chromium, or set X4_QA_CHROME to a local Chrome executable.
import base64
import os
from pathlib import Path
import subprocess
import unittest

from playwright.sync_api import sync_playwright


PANEL_FILE = Path(__file__).resolve().parents[1] / "extensions/tubes/studiox4_tubes/update_panel.rb"
UPDATED = {
    "id": "tubes", "name": "X4 線轉管", "installed": "1.4.0", "version": "1.5.0",
    "phase": "available", "message": "", "notes": "<img src=x onerror='window.injected=true'>\n修復轉角",
}
CURRENT = {"id": "fillet", "name": "X4 圓角倒角", "installed": "2.3.1", "phase": "current"}


class UpdatePanelDomTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        raw_html = subprocess.check_output([
            "ruby", "-r", str(PANEL_FILE), "-e", "STDOUT.write(StudioX4::ModelingUpdatesV1::Panel::HTML)"
        ])
        cls.url = "data:text/html;charset=utf-8;base64," + base64.b64encode(raw_html).decode("ascii")
        cls.playwright = sync_playwright().start()
        browser_path = os.environ.get("X4_QA_CHROME")
        options = {"executable_path": browser_path} if browser_path else {}
        try:
            cls.browser = cls.playwright.chromium.launch(headless=True, **options)
        except Exception:
            cls.playwright.stop()
            raise

    @classmethod
    def tearDownClass(cls):
        cls.browser.close()
        cls.playwright.stop()

    def setUp(self):
        self.page = self.browser.new_page(viewport={"width": 610, "height": 480})
        self.addCleanup(self.page.close)
        self.errors = []
        self.page.on("pageerror", lambda error: self.errors.append(error))
        self.page.add_init_script("""
          window.calls = [];
          window.sketchup = {
            update_panel_ready: () => calls.push(['ready']),
            check_updates: () => calls.push(['check']),
            install_update: (id) => calls.push(['install', id])
          };
        """)
        self.page.goto(self.url)
        self.check = self.page.locator("#check-updates")
        self.update = self.page.locator('button[data-product="tubes"]')

    def render(self, rows, **state):
        data = {"rows": rows, "checking": False, "installing": None}
        data.update(state)
        self.page.evaluate("(state) => window.X4ModelingUpdates.receive(JSON.stringify(state))", data)

    def calls(self):
        return self.page.evaluate("window.calls")

    def focused(self):
        return self.page.evaluate(
            """() => document.activeElement.id || document.activeElement.dataset.product ||
                      document.activeElement.tagName"""
        )

    def test_keyboard_refresh_and_install_preserve_focus(self):
        self.assertEqual([["ready"]], self.calls())
        self.render([UPDATED, CURRENT, {"id": "louvres", "name": "未載入", "installed": None}])
        self.assertEqual(2, self.page.locator("article[data-product-row]").count())
        self.page.keyboard.press("Tab")
        self.assertEqual("check-updates", self.focused())
        self.page.keyboard.press("Enter")
        self.page.keyboard.press("Enter")
        self.assertEqual([["ready"], ["check"]], self.calls())
        self.assertEqual("true", self.check.get_attribute("aria-disabled"))

        self.render([CURRENT, UPDATED])
        self.assertEqual("check-updates", self.focused())
        self.page.keyboard.press("Tab")
        self.assertEqual("tubes", self.focused())
        self.page.keyboard.press("Enter")
        self.assertEqual(["install", "tubes"], self.calls()[-1])
        self.render([UPDATED | {"phase": "downloading"}, CURRENT], installing="tubes")
        self.assertEqual("tubes", self.focused())
        self.assertEqual("true", self.update.get_attribute("aria-disabled"))
        self.page.keyboard.press("Enter")
        self.assertEqual(3, len(self.calls()))
        self.render([UPDATED | {"phase": "installing"}, CURRENT], installing="tubes")
        self.assertEqual("tubes", self.focused())
        self.render([UPDATED | {"phase": "installed"}, CURRENT])
        self.assertTrue(self.page.locator("#restart-notice").is_visible())
        self.assertIn("儲存模型", self.page.locator("#restart-notice").inner_text())
        self.assertEqual("H2", self.focused())
        self.assertTrue(self.update.is_hidden())
        self.assertFalse(self.errors)

    def test_release_text_errors_and_narrow_dark_layout(self):
        self.page.set_viewport_size({"width": 375, "height": 430})
        self.page.emulate_media(color_scheme="dark")
        self.render([UPDATED, CURRENT])
        self.page.locator('article[data-product-row="tubes"] summary').focus()
        self.page.keyboard.press("Enter")
        notes = self.page.locator('article[data-product-row="tubes"] .release-notes')
        self.assertTrue(notes.is_visible())
        self.assertEqual(UPDATED["notes"], notes.text_content())
        self.assertEqual(0, notes.locator("img").count())
        self.assertFalse(self.page.evaluate("Boolean(window.injected)"))
        self.assertTrue(self.page.evaluate("document.documentElement.scrollWidth <= innerWidth"))

        error = "網路逾時 <b>請重試</b>"
        self.render([UPDATED | {"phase": "error", "message": error}], panel_error=error)
        self.assertEqual(error, self.page.locator("#panel-error").text_content())
        self.assertEqual(0, self.page.locator("#panel-error b").count())
        self.assertEqual("false", self.check.get_attribute("aria-disabled"))
        self.check.click()
        self.assertEqual(["check"], self.calls()[-1])
        self.render([])
        self.assertIn("沒有已載入", self.page.locator("#status").inner_text())
        self.assertTrue(self.page.locator("#updates").is_hidden())
        self.assertFalse(self.errors)


if __name__ == "__main__":
    unittest.main()
