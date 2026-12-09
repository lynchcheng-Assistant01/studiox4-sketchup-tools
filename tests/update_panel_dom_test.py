# Run with Playwright and its Chromium, or set X4_QA_CHROME to a local Chrome executable.
import base64
import os
from pathlib import Path
import subprocess
import unittest

from playwright.sync_api import sync_playwright


PANEL_FILE = Path(__file__).resolve().parents[1] / "extensions/tubes/studiox4_tubes/update_panel.rb"
PRODUCT_IDS = [
    "renderer", "face_tiles", "fillet", "louvres", "tubes", "shell", "slicer",
    "bezier_line", "material_replacer", "solid_inspector",
]
UPDATED = {
    "id": "tubes", "name": "X4 線轉管", "installed": "1.4.0", "version": "1.5.0",
    "presence": "loaded", "phase": "available", "message": "",
    "notes": "<img src=x onerror='window.injected=true'>\n修復轉角",
}
CURRENT = {"id": "fillet", "name": "X4 圓角倒角", "installed": "2.3.1",
           "presence": "loaded", "phase": "current"}
OPTIONAL = {
    "face_tiles": {"name": "X4 面磁磚分割", "version": "1.11.2"},
    "louvres": {"name": "X4 格柵／百葉", "version": "2.3.2"},
    "tubes": {"name": "X4 線轉管", "version": "1.5.0"},
}


def optional_row(id):
    return OPTIONAL[id] | {"id": id, "installed": None, "presence": "missing", "phase": "installable"}


class UpdatePanelDomTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        raw_html = subprocess.check_output([
            "ruby", "-r", str(PANEL_FILE), "-e", "STDOUT.write(StudioX4::ExtensionConsole::Panel::HTML)"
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
            console_ready: () => calls.push(['ready']),
            console_check_updates: () => calls.push(['check']),
            console_install_update: (id, intent) => calls.push(['apply', id, intent]),
            console_launch_plugin: (id, action) => calls.push(['launch', id, action]),
            console_install_batch: (ids) => calls.push(['batch', JSON.parse(ids)]),
            console_resume_batch: () => calls.push(['resume']),
            console_retry_batch: () => calls.push(['retry'])
          };
        """)
        self.page.goto(self.url)
        self.check = self.page.locator("#check-updates")
        self.update = self.page.locator('button[data-product="tubes"]')

    def render(self, rows, full_catalog=True, **state):
        if full_catalog:
            provided = {row["id"]: row for row in rows}
            rows = [{"id": id, "presence": "unknown", "purpose": "工具用途示意"} | provided.pop(id, {})
                    for id in PRODUCT_IDS] + list(provided.values())
        data = {"rows": rows, "checking": False, "installing": None}
        data.update(state)
        self.page.evaluate("(state) => window.StudioX4ExtensionConsole.receive(JSON.stringify(state))", data)

    def calls(self):
        return self.page.evaluate("window.calls")

    def focused(self):
        return self.page.evaluate(
            """() => document.activeElement.id || document.activeElement.dataset.product ||
                      document.activeElement.tagName"""
        )

    def row(self, id):
        return self.page.locator(f'article[data-product-row="{id}"]')

    def button(self, id):
        return self.row(id).locator(f'button[data-product="{id}"]')

    def test_batch_selection_defaults_empty_and_only_sends_selected_eligible_rows(self):
        additional = {"id": "new_tool", "name": "<img src=x> 新工具", "purpose": "新增用途 <b>示意</b>",
                      "presence": "missing", "phase": "installable", "compatible": True}
        self.render([
            optional_row("face_tiles"), optional_row("louvres") | {"compatible": False},
            UPDATED, additional, {"id": "renderer", "presence": "disabled", "phase": "installable"},
        ], full_catalog=False)
        submit = self.page.get_by_role("button", name="安裝所選 0 款")
        toggle = self.page.get_by_role("button", name="全選未安裝")
        self.assertEqual(1, submit.count())
        self.assertTrue(submit.is_disabled())
        self.assertEqual(2, self.page.get_by_role("checkbox").count())
        self.assertEqual(0, self.page.locator("input:checked").count())
        self.assertEqual("新增用途 <b>示意</b>", self.row("new_tool").locator(".description").text_content())
        self.assertEqual(0, self.row("new_tool").locator("img, b").count())
        self.assertEqual("new_tool", self.page.locator("[data-product-row]").nth(3).get_attribute("data-product-row"))

        toggle.click()
        self.assertEqual(2, self.page.locator("input:checked").count())
        self.page.get_by_role("button", name="取消全選").click()
        self.assertTrue(submit.is_disabled())
        toggle.click()
        self.row("face_tiles").get_by_role("checkbox").uncheck()
        self.page.get_by_role("button", name="安裝所選 1 款").click()
        self.assertEqual([["ready"], ["batch", ["new_tool"]]], self.calls())
        self.assertFalse(self.errors)

    def test_batch_progress_waits_until_finish_and_offers_retry_for_failed_items(self):
        chosen = [optional_row("face_tiles"), optional_row("louvres"), optional_row("tubes")]
        complete = chosen[0] | {"phase": "installed", "presence": "unloaded"}
        failed = chosen[1] | {"phase": "error", "message": "下載未完成 <b>網路逾時</b>"}
        queued = chosen[2]
        def batch(phase, pending, failures):
            return {"phase": phase, "pending": pending, "installed": ["face_tiles"], "failed": failures}

        self.render([complete, failed, queued], batch=batch("running", ["tubes"], ["louvres"]), installing=True)
        self.assertIn("排隊中", self.row("tubes").inner_text())
        self.assertIn("待重開", self.row("face_tiles").inner_text())
        self.assertTrue(self.page.locator("#restart-notice").is_hidden())
        self.render([complete, failed, queued], batch=batch("paused", ["tubes"], ["louvres"]))
        self.assertTrue(self.page.locator("#restart-notice").is_hidden())
        self.assertTrue(self.button("tubes").is_disabled())
        self.page.get_by_role("button", name="繼續安裝").click()
        self.assertEqual(["resume"], self.calls()[-1])

        self.render([complete, failed, queued], batch=batch("finished", [], ["louvres"]))
        self.assertIn(failed["message"], self.row("louvres").inner_text())
        self.assertEqual(0, self.row("louvres").locator("b").count())
        self.assertTrue(self.page.locator("#restart-notice").is_visible())
        self.assertIn("重開一次 SketchUp", self.page.locator("#restart-notice").inner_text())
        self.assertEqual("retry-failed", self.focused())
        self.page.keyboard.press("Enter")
        self.assertEqual(["retry"], self.calls()[-1])
        self.assertFalse(self.errors)

    def test_batch_action_stays_visible_at_bottom_and_selected_row_retains_focus(self):
        self.page.set_viewport_size({"width": 375, "height": 430})
        missing = [{"id": id, "presence": "missing", "version": "2.3.2", "phase": "installable"}
                   for id in PRODUCT_IDS]
        self.render(missing)
        last = self.row("solid_inspector").get_by_role("checkbox")
        last.focus()
        self.page.keyboard.press("Space")
        self.assertTrue(last.is_checked())
        self.render(missing)
        self.assertTrue(last.evaluate("input => input === document.activeElement"))
        self.assertTrue(last.is_checked())
        self.page.evaluate("scrollTo(0, document.documentElement.scrollHeight)")
        action = self.page.get_by_role("button", name="安裝所選 1 款")
        self.assertTrue(action.evaluate("button => button.getBoundingClientRect().bottom <= innerHeight"))
        action.click()
        self.assertEqual(["batch", ["solid_inspector"]], self.calls()[-1])

    def test_warehouse_switch_hides_install_options_and_keeps_native_launch(self):
        loaded = UPDATED | {"actions": [["launch", "啟動線轉管"]]}
        self.render([loaded, optional_row("face_tiles")])
        self.row("face_tiles").get_by_role("checkbox").check()
        self.render([loaded, optional_row("face_tiles")], warehouse=True)
        self.assertEqual(0, self.page.get_by_role("checkbox").count())
        self.assertTrue(self.button("tubes").is_hidden())
        self.assertTrue(self.button("face_tiles").is_hidden())
        self.assertEqual(0, self.page.get_by_role("button", name="安裝所選", exact=False).count())
        self.assertIn("Extension Manager", self.page.locator("#status").inner_text())
        self.row("tubes").get_by_role("button", name="啟動線轉管").click()
        self.assertEqual(["launch", "tubes", "launch"], self.calls()[-1])

    def test_keyboard_refresh_and_install_preserve_focus(self):
        self.assertEqual([["ready"]], self.calls())
        self.render([UPDATED, CURRENT, {"id": "louvres", "installed": None, "presence": "unloaded"}])
        self.assertEqual(10, self.page.locator("article[data-product-row]").count())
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
        self.assertEqual(["apply", "tubes", "update"], self.calls()[-1])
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
        self.assertEqual("title-tubes", self.focused())
        self.assertTrue(self.update.is_hidden())
        self.assertFalse(self.errors)

    def test_three_optional_products_and_one_loaded_choose_exact_target(self):
        choices = [optional_row(id) for id in OPTIONAL]
        self.render([CURRENT, *choices])
        self.assertEqual(10, self.page.locator("article[data-product-row]").count())
        self.assertIn("3 款可安裝", self.page.locator("#status").inner_text())
        self.assertNotIn("可更新", self.page.locator("#status").inner_text())
        for id in OPTIONAL:
            self.assertEqual("missing", self.row(id).get_attribute("data-presence"))
            self.assertIn("未安裝", self.row(id).inner_text())
            self.assertIn("v" + OPTIONAL[id]["version"], self.row(id).inner_text())
            self.assertTrue(self.row(id).locator(".description").is_visible())
            self.assertEqual("安裝", self.button(id).inner_text())
            self.assertEqual("install", self.button(id).get_attribute("data-intent"))

        self.button("louvres").focus()
        self.page.keyboard.press("Enter")
        self.assertEqual([["ready"], ["apply", "louvres", "install"]], self.calls())
        self.page.evaluate("document.querySelector('[data-product=tubes]').click()")
        self.assertEqual(2, len(self.calls()))
        self.assertEqual("louvres", self.focused())

        selected = optional_row("louvres") | {"phase": "downloading"}
        self.render([CURRENT, optional_row("face_tiles"), selected, optional_row("tubes")], installing=True)
        self.assertEqual("louvres", self.focused())
        self.assertNotIn("更新", self.page.locator("#status").inner_text())
        selected |= {"phase": "installed", "presence": "unloaded", "installed": "2.3.2"}
        self.render([CURRENT, optional_row("face_tiles"), selected, optional_row("tubes")])
        self.assertEqual("installed", self.row("louvres").get_attribute("data-phase"))
        self.assertEqual("unloaded", self.row("louvres").get_attribute("data-presence"))
        self.assertNotIn("未安裝", self.row("louvres").inner_text())
        self.assertNotIn("尚未載入", self.row("louvres").inner_text())
        self.assertIn("待重開", self.row("louvres").inner_text())
        self.assertIn("待重開", self.page.locator("#status").inner_text())
        self.assertNotIn("更新", self.page.locator("#restart-notice").inner_text())
        self.assertTrue(self.button("louvres").is_hidden())
        self.assertEqual("title-louvres", self.focused())
        for id in ("face_tiles", "tubes"):
            self.assertEqual("installable", self.row(id).get_attribute("data-phase"))
            self.assertEqual("false", self.button(id).get_attribute("aria-disabled"))
        self.assertEqual([["ready"], ["apply", "louvres", "install"]], self.calls())
        self.assertFalse(self.errors)

    def test_non_actionable_presence_and_mixed_summary(self):
        self.render([
            optional_row("face_tiles") | {"presence": "disabled", "installed": "1.11.1"},
            CURRENT | {"presence": "unloaded", "phase": "available"},
            optional_row("louvres") | {"presence": "unknown"},
            UPDATED,
        ])
        for id, label in (("face_tiles", "已停用"), ("fillet", "尚未載入"), ("louvres", "無法判讀")):
            self.assertIn(label, self.row(id).inner_text())
            self.assertTrue(self.button(id).is_hidden())
        self.assertIn("1 款可更新", self.page.locator("#status").inner_text())
        self.assertNotIn("可安裝", self.page.locator("#status").inner_text())

        self.render([optional_row("face_tiles"), CURRENT, UPDATED])
        self.assertIn("1 款可安裝", self.page.locator("#status").inner_text())
        self.assertIn("1 款可更新", self.page.locator("#status").inner_text())
        self.assertEqual("unknown", self.row("louvres").get_attribute("data-presence"))
        self.assertTrue(self.button("louvres").is_hidden())
        self.assertFalse(self.errors)

    def test_each_catalog_button_sends_only_its_own_install(self):
        missing = [
            {"id": id, "presence": "missing", "installed": None, "version": "2.3.2", "phase": "installable"}
            for id in PRODUCT_IDS
        ]
        self.render(list(reversed(missing)))
        self.assertEqual(PRODUCT_IDS, self.page.locator("[data-product-row]").evaluate_all(
            "(rows) => rows.map((row) => row.dataset.productRow)"
        ))
        self.assertIn("10 款可安裝", self.page.locator("#status").inner_text())
        for choice in missing:
            id = choice["id"]
            self.assertEqual("安裝", self.button(id).inner_text())
            self.assertTrue(self.row(id).locator(".description").is_visible())
            self.assertTrue(self.row(id).locator(".description").inner_text().strip())
            self.button(id).click()
            self.assertEqual(["apply", id, "install"], self.calls()[-1])
            self.assertEqual(10, self.page.locator('button[data-product][aria-disabled="true"]').count())
            self.render(missing)
        self.assertEqual([["ready"], *[["apply", row["id"], "install"] for row in missing]], self.calls())
        self.assertFalse(self.errors)

    def test_all_loaded_products_open_their_registered_native_action(self):
        actions = [
            ("renderer", "render", "啟動 X4 Renderer"), ("face_tiles", "launch", "面磁磚"),
            ("fillet", "launch", "圓角倒角"), ("louvres", "launch", "百葉"),
            ("tubes", "launch", "線轉管"), ("shell", "launch", "建立殼體"),
            ("slicer", "preview", "預覽肋板"), ("bezier_line", "draw", "繪製曲線"),
            ("material_replacer", "pick", "選取材質"), ("solid_inspector", "inspect", "檢查實體"),
        ]
        loaded = [{"id": id, "presence": "loaded", "phase": "checking", "actions": [[action, label]]}
                  for id, action, label in actions]
        loaded[0]["actions"].append(["material_id", "材質 ID"])
        self.render(list(reversed(loaded)), checking=True)
        self.assertEqual("renderer", self.page.locator("[data-product-row]").first.get_attribute("data-product-row"))
        self.assertEqual(2, self.row("renderer").get_by_role("button").count())
        for id, action, label in actions:
            self.row(id).get_by_role("button", name=label).click()
            self.assertEqual(["launch", id, action], self.calls()[-1])
            self.render(loaded, checking=True)
        self.row("renderer").get_by_role("button", name="材質 ID").click()
        self.assertEqual(["launch", "renderer", "material_id"], self.calls()[-1])
        self.assertFalse(self.errors)

    def test_launch_controls_follow_local_state_even_if_actions_were_reported(self):
        launch = ["launch", "啟動線轉管"]
        row = UPDATED | {"actions": [launch]}
        button = self.row("tubes").get_by_role("button", name=launch[1])
        self.render([row], installing=True)
        self.assertEqual("true", button.get_attribute("aria-disabled"))
        button.dispatch_event("click")
        self.assertEqual([["ready"]], self.calls())
        self.render([row | {"phase": "installed"}])
        self.assertTrue(button.is_hidden())
        self.render([row | {"presence": "disabled"}])
        self.assertTrue(button.is_hidden())
        self.render([row | {"actions": [], "phase": "error"}])
        self.assertIn("工具列", self.row("tubes").inner_text())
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
        self.assertEqual(10, self.page.locator('article[data-presence="unknown"]').count())
        self.assertEqual(0, self.page.locator('button[data-product]:visible').count())
        self.assertFalse(self.errors)


if __name__ == "__main__":
    unittest.main()
