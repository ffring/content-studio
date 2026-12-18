import concurrent.futures
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

TOOL = Path(__file__).resolve().with_name("content.py")


class TestContent(unittest.TestCase):
    def setUp(self):
        context = tempfile.TemporaryDirectory()
        self.addCleanup(context.cleanup)
        self.temp = Path(context.name).resolve()
        self.root = self.temp / "Выдача"
        self.project = self.root / "media/moon"
        self.video = self.temp / "роль.mp4"
        self.video.write_bytes(b"fixture")
        self.run_cli("project", "moon", "--name", "Луна")

    def run_cli(self, *args, code=0):
        run = subprocess.run([sys.executable, "-B", str(TOOL), "--root", str(self.root),
                              *map(str, args)], capture_output=True, text=True)
        self.assertEqual(run.returncode, code, (run.stderr, run.stdout))
        return json.loads(run.stderr if code == 2 else run.stdout)

    def test_registration_and_concurrency(self):
        with concurrent.futures.ThreadPoolExecutor(4) as pool:
            list(pool.map(lambda i: self.run_cli("project", "demo"+str(i), "--name", "Тест "+str(i)), range(6)))
        self.run_cli("project", "moon", "--name", "Луна")
        self.run_cli("project", "moon", "--name", "Изменённое", code=2)
        self.run_cli("project", "test", "--name", "Тест", "--folder", "media/moon/ready", code=2)
        self.assertEqual(len(self.run_cli("list")["projects"]), 7)
        for directory in ["ready", "sources", "references", "items"]:
            self.assertTrue((self.project / directory).is_dir())

    def test_workflow(self):
        args = ("moon", "v1")
        item = self.project / "items/v1"
        src = self.temp / "Исходники"
        src.mkdir()
        (src / "script.py").write_text("code")
        cap = self.temp / "подпись.txt"
        cap.write_text("Звёзды\n✨")
        idea = self.run_cli("idea", *args, "--title", "Проверка", "--source", src, "--reference", cap)
        self.assertEqual(idea["status"], "plan")
        self.assertEqual((item / idea["sources"][0] / "script.py").read_text(), "code")
        result = self.run_cli("video", *args, self.video, "--caption-file", cap)
        self.assertEqual((result["status"], result["title"], result["caption"]),
                         ("ready", "Проверка", cap.read_text()))
        self.assertEqual(result, self.run_cli("video", *args, self.video))
        self.assertEqual(len(list(item.rglob("*.mp4"))), 1)
        state = self.root / "data/library/moon.json"
        state.parent.mkdir(parents=True)
        raw = '{"plans":{},"changes":{"v1":{"status":"published","likes":12}},"deleted":[]}'
        state.write_text(raw)
        self.video.write_bytes(b"revision")
        new = self.run_cli("video", *args, self.video, "--title", "Версия 2")
        self.video.unlink()
        self.assertEqual((item / new["files"][0]).read_bytes(), b"revision")
        result = self.run_cli("list", "moon", "--status", "published")
        self.assertEqual(result["total"], 1)
        self.assertEqual(result["items"][0]["likes"], 12)
        self.assertEqual(state.read_text(), raw)
        self.assertTrue(self.run_cli("validate")["ok"])
        self.run_cli("idea", *args, "--title", "Новое", code=2)

    def test_carousel(self):
        slides = [self.temp / "слайд.png", self.temp / "фото.JPG"]
        for i, f in enumerate(slides):
            f.write_bytes(bytes([i+1]))
        args = ("carousel", "moon", "c")
        self.run_cli(*args, slides[0], code=2)
        self.run_cli(*args, slides[0], slides[0], code=2)
        self.run_cli(*args, slides[0], self.video, code=2)
        row = self.run_cli(*args, *slides)
        self.assertEqual([Path(p).name for p in row["files"]], [f.name for f in slides])
        self.assertEqual(self.run_cli(*args, *reversed(slides))["files"], list(reversed(row["files"])))
        self.run_cli("idea", "moon", "next", "--title", "Следующая")
        self.assertEqual(len(self.run_cli("list", "moon", "--offset", 1, "--limit", 1)["items"]), 1)

    def test_paths(self):
        for uid in (".", "..", "../escape", "a/b", "test\t"):
            self.run_cli("idea", "moon", uid, "--title", "Тест", code=2)
        self.run_cli("project", "escape", "--name", "Проба", "--folder", "../x", code=2)
        bad = self.project / "items/bad"
        bad.symlink_to(self.temp, target_is_directory=True)
        self.run_cli("video", "moon", "bad", self.video, code=2)
        self.assertFalse((self.temp / "item.json").exists())
        bad.unlink()
        self.run_cli("assets", "moon", "--source", self.temp, code=2)
        self.run_cli("video", "moon", "bad", "https://example.com/test.mp4", code=2)
        self.run_cli("video", "moon", "bad", self.temp / "missing.mp4", code=2)

    def test_sources_and_validation(self):
        stored = self.run_cli("assets", "moon", "--reference", self.video)
        self.assertEqual((self.project / stored["references"][0]).read_bytes(), b"fixture")
        extra = self.run_cli("attach", "moon", "existing", "--source", self.video, "--link")
        self.assertEqual(extra, {"id": "existing", "sources": [str(self.video)]})
        self.run_cli("attach", "moon", "existing", "--source", self.video, "--link")
        self.assertTrue(self.run_cli("validate", "moon")["ok"])
        self.video.unlink()
        self.assertFalse(self.run_cli("validate", "moon", code=1)["ok"])

    def test_legacy_and_automatic(self):
        ready = self.project / "ready"
        auto = ready / "ролик.mp4"
        auto.write_bytes(b"auto")
        old = self.root / "data/library/projects.json"
        old.parent.mkdir(parents=True)
        old.write_text('[{"id":"new","name":"Проект","folder":"other"},'
                       '{"id":"moon","name":"Старая запись","folder":"old"}]')
        result = self.run_cli("list")
        self.assertEqual(len(result["projects"]), 2)
        key = result["items"][0]["id"]
        self.run_cli("attach", "moon", key, "--source", self.video)
        self.assertEqual(self.run_cli("list", "moon")["total"], 1)
        self.run_cli("video", "moon", "alias", auto, code=2)

    def test_rerun_and_preserve(self):
        self.run_cli("video", "moon", "item", self.video)
        self.run_cli("video", "moon", "copy", self.video, code=2)
        path = self.project / "items/item/item.json"
        obj = json.loads(path.read_text())
        obj.update(status="archive", notes="оставить")
        path.write_text(json.dumps(obj))
        changed = self.run_cli("video", "moon", "item", self.video, "--caption", "Текст")
        self.assertEqual((changed["status"], changed["notes"]), ("archive", "оставить"))

    def test_bad_json_untouched(self):
        path = self.project / "items/broken/item.json"
        path.parent.mkdir(parents=True)
        path.write_text("[oops")
        self.run_cli("video", "moon", "broken", self.video, code=2)
        self.assertEqual(path.read_text(), "[oops")

    def test_trends(self):
        feed = self.project / "trends/feed.json"
        feed.parent.mkdir(parents=True)
        feed.write_text(json.dumps({"updatedAt": "2026-12-18T14:20:00", "items": [
            {"id": "a1", "platform": "youtube", "url": "https://y.example/a1", "titleRu": "Первый",
             "views": 1000, "ratio": 5, "idea": "Сделать так"},
            {"id": "b2", "platform": "tiktok", "url": "https://t.example/b2", "title": "Second",
             "views": 5000, "ratio": 12}, "мусор", {"title": "без id"}]}, ensure_ascii=False))
        out = self.run_cli("trends", "moon", "--json")
        self.assertEqual([i["id"] for i in out["items"]], ["b2", "a1"])
        self.assertEqual({i["status"] for i in out["items"]}, {"new"})
        marks = self.root / "data/library/moon-trends.json"
        marks.parent.mkdir(parents=True, exist_ok=True)
        marks.write_text('{"a1":{"status":"work","at":"2026-12-18"},"b2":{"status":"skip","at":"2026-12-18"}}')
        work = self.run_cli("trends", "moon", "--status", "work", "--json")
        self.assertEqual([(i["id"], i["card"]) for i in work["items"]], [("a1", "t-a1")])
        self.assertEqual(self.run_cli("trends", "moon", "--status", "new", "--json")["total"], 0)
        run = subprocess.run([sys.executable, "-B", str(TOOL), "--root", str(self.root), "trends", "moon"],
                             capture_output=True, text=True)
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertIn("a1", run.stdout)
        feed.write_text("[oops")
        self.run_cli("trends", "moon", code=2)
        feed.unlink()
        self.assertEqual(self.run_cli("trends", "moon", "--json")["total"], 0)

    def test_list_shows_trend_card(self):
        state = self.root / "data/library/moon.json"
        state.parent.mkdir(parents=True, exist_ok=True)
        state.write_text(json.dumps({"plans": {"t-a1": {"title": "Идея", "status": "plan",
            "reference": "https://y.example/a1", "trend": "a1"}}, "changes": {}, "deleted": []}))
        item = self.run_cli("list", "moon")["items"][0]
        self.assertEqual((item["id"], item["reference"], item["trend"]), ("t-a1", "https://y.example/a1", "a1"))


if __name__ == "__main__":
    unittest.main()
