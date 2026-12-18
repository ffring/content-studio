#!/usr/bin/env python3
"""Управление файлами и карточками «Контент» для агентов. Python 3.9+, macOS/Linux."""
import argparse
import contextlib
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import sys
import tempfile
import unicodedata

VIDEOS = {".mp4", ".mov", ".m4v"}
SLIDES = {".jpg", ".jpeg", ".png", ".webp", ".heic", ".gif", ".avif", ".tiff"}
STAGES = ("plan", "ready", "published", "archive")
FIELDS = ("title", "category", "pipeline", "description", "caption")


def require(test, message):
    if not test:
        raise ValueError(message)


def component(value):
    require(isinstance(value, str) and value.strip() and value == value.strip()
            and value not in {".", ".."} and not value.startswith(".")
            and "/" not in value and "\\" not in value
            and not any(unicodedata.category(c) == "Cc" for c in value),
            f"Недопустимый идентификатор {value!r}")
    return unicodedata.normalize("NFC", value)


def read(path, default=None):
    if not path.exists():
        return default
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (ValueError, UnicodeError) as exc:
        raise ValueError(f"Не удалось прочитать JSON в {path} ({exc})") from exc


def save(path, value):
    payload = (json.dumps(value, ensure_ascii=False, indent=2, allow_nan=False) + "\n").encode()
    if path.is_file() and path.read_bytes() == payload:
        return
    fd, name = tempfile.mkstemp(prefix=".content-", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(payload)
            f.flush()
            os.fsync(f.fileno())
        os.replace(name, path)
    finally:
        Path(name).unlink(missing_ok=True)


def safe(root, *parts):
    """Managed targets never pass through links. Explicit input paths may be external."""
    path = root.joinpath(*parts)
    require(path.is_relative_to(root) and ".." not in path.parts, f"Путь вне библиотеки {path}")
    cursor = root
    for part in path.relative_to(root).parts:
        cursor /= part
        require(not cursor.is_symlink(), f"Символическая ссылка в пути записи {cursor}")
    return path


@contextlib.contextmanager
def lock(path):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd = os.open(path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        yield
    finally:
        os.close(fd)


def files_kind(files):
    kinds = [f.suffix.lower() for f in files]
    if not files:
        return "idea"
    if len(files) == 1 and kinds[0] in VIDEOS:
        return "video"
    if len(files) >= 2 and set(kinds) <= SLIDES and len(set(files)) == len(files):
        return "carousel"
    raise ValueError("Нужен один MP4/MOV/M4V или минимум два разных изображения")


def local_file(path, directory=False):
    require(isinstance(path, str) and path.strip() and "://" not in path, f"Неправильный путь {path!r}")
    f = Path(path).expanduser().resolve(strict=True)
    require((f.is_file() and (directory or f.stat().st_size > 0)) or (directory and f.is_dir()),
            f"Нет подходящего файла {f}")
    return f


def digest(src):
    """Cover names, bytes and folder structure. Do not follow embedded symlinks."""
    h = hashlib.sha256()
    entries = sorted(src.rglob("*")) if src.is_dir() else [src]
    h.update(b"D" if src.is_dir() else b"F")
    for p in entries:
        require(not p.is_symlink() and (p.is_file() or p.is_dir()), f"Нельзя копировать {p}")
        h.update(os.fsencode(p.relative_to(src)) + b"\x00")
        if p.is_file():
            h.update(b"F" + p.stat().st_size.to_bytes(8, "big"))
            with p.open("rb") as f:
                for chunk in iter(lambda: f.read(1024 * 1024), b""):
                    h.update(chunk)
        else:
            h.update(b"D")
    return h.hexdigest()


def store(root, base, kind, src, link):
    if link:
        return str(src)
    folder = safe(root, base, kind)
    require(not folder.is_relative_to(src), f"Нельзя копировать папку внутрь неё самой {src}")
    key = digest(src)
    dest = safe(root, folder, key, src.name)
    if not dest.exists():
        dest.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=dest.parent, prefix=".stage-") as tmp:
            child = Path(tmp) / src.name
            if src.is_dir():
                shutil.copytree(src, child, symlinks=True)
            else:
                shutil.copy2(src, child)
            require(digest(child) == key, f"Во время копирования изменился {src}")
            os.replace(child, dest)
    else:
        require(digest(dest) == key, f"Локальная копия изменена, не перезаписываю {dest}")
    return dest.relative_to(base).as_posix()


def configured(root):
    """Match the app's fallback on an existing installation before its first project write."""
    path = root / "media/projects.json"
    if path.exists():
        return read(path)
    initial = []
    if (root / "studio/catalog.json").exists() or (root / "native/Seeds/moonia.json").exists():
        initial.append({"id": "moonia", "name": "Moonia", "folder": "Готово"})
    if (root / "native/Seeds/iskra.json").exists():
        initial.append({"id": "iskra", "name": "Искра", "folder": "Проекты/Искра/Готово"})
    return initial


def projects(root):
    out, folders = {}, set()
    for legacy, path in enumerate((root / "media/projects.json", root / "data/library/projects.json")):
        rows = read(path, []) if legacy else configured(root)
        require(isinstance(rows, list), f"{path} должен содержать массив")
        for obj in rows:
            require(isinstance(obj, dict), f"Некорректный проект в {path}")
            uid = component(obj.get("id"))
            require(uid.casefold() != "projects", f"Зарезервированный код проекта {uid}")
            name = obj.get("name")
            require(isinstance(name, str) and name.strip(), f"У проекта {uid} нет названия")
            folder = obj.get("folder") or f"media/{uid}/ready"
            require(isinstance(folder, str) and folder.strip() and "://" not in folder, f"Папка проекта {uid}")
            resolved = (root / folder).resolve()
            if uid.casefold() in out or resolved in folders:
                require(legacy, f"Повтор проекта или папки {uid}")
                continue
            folders.add(resolved)
            out[uid.casefold()] = dict(obj, id=uid, folder=folder)
    return out


def register(root, a):
    uid = component(a.id)
    name = a.name.strip()
    require(name and uid.casefold() != "projects", "Нужно название и незарезервированный id проекта")
    home = safe(root, "media", uid)
    index = safe(root, "media/projects.json")
    with lock(safe(root, "media/projects.json.lock")):
        known = projects(root)
        prev = known.get(uid.casefold())
        folder = a.folder if a.folder is not None else (prev or {}).get("folder", f"media/{uid}/ready")
        require(folder.strip() and "://" not in folder, "Нужна локальная папка готовых файлов")
        path = Path(folder).expanduser()
        directory = path.resolve() if path.is_absolute() else safe(root, path)
        require(directory != root, "Укажи отдельную папку для готовых файлов")
        obj = {"id": uid, "name": name, "folder": str(path)}
        if prev:
            require(prev["id"] == uid and prev["name"] == name and
                    directory == (root / prev["folder"]).resolve(), f"Уже есть другой проект с id {uid}")
            return prev
        for item in known.values():
            require(item["name"].casefold() != name.casefold() and
                    (root / item["folder"]).resolve() != directory, "Название или папка уже используются")
        for d in [safe(root, home, role) for role in ("items", "sources", "references")] + [directory]:
            d.mkdir(parents=True, exist_ok=True)
        save(index, configured(root) + [obj])
        return obj


def records(root, home):
    folder = safe(root, home, "items")
    for sub in sorted(folder.glob("*")):
        if sub.name.startswith(".") or not sub.is_dir():
            continue
        path = safe(root, sub, "item.json")
        if path.exists():
            obj = read(path)
            require(isinstance(obj, dict), f"Нужен объект в {path}")
            obj.setdefault("id", sub.name)
            yield path, obj


def paths_of(obj, role, folder):
    values = obj.get(role, [])
    require(isinstance(values, list), f"{role} должно быть массивом")
    result = []
    for v in values:
        require(isinstance(v, str) and v.strip() and "://" not in v, f"Некорректный путь в {role}")
        result.append(local_file(str(folder / v), role != "files"))
    require(len(result) == len(set(result)), f"Повтор файла в {role}")
    return result


def check_record(obj, folder):
    uid = component(obj.get("id"))
    for field in FIELDS:
        require(isinstance(obj.get(field, ""), str), f"{field} должно быть строкой")
    files = paths_of(obj, "files", folder)
    assets = paths_of(obj, "sources", folder) + paths_of(obj, "references", folder)
    if not files and assets and "status" not in obj and not obj.get("title"):
        return "attachment", files
    require(files or obj.get("title", "").strip(), f"Нет заголовка {uid}")
    require(obj.get("status", "ready") in STAGES, f"Неизвестный статус {uid}")
    if not files:
        require(obj.get("status") == "plan", f"Нет готового материала {uid}")
    return files_kind(files), files


def unique(values):
    return list(dict.fromkeys(values))


def put(root, home, a):
    shared = a.cmd == "assets"
    uid = None if shared else component(a.id)
    # Serialize writers within a project, then publish the manifest atomically last.
    with lock(safe(root, home, ".content.lock")):
        src = unique(local_file(s, True) for s in a.source)
        refs = unique(local_file(s, True) for s in a.reference)
        if shared or a.cmd == "attach":
            require(src or refs, "Добавь хотя бы один --source или --reference")
        if shared:
            require(not a.link, "Для общих материалов используются только копии")
            return {k: [store(root, home, k, path, False) for path in values]
                    for k, values in (("sources", src), ("references", refs))}
        incoming = [local_file(s) for s in getattr(a, "files", [])]
        if a.cmd != "attach":
            require(files_kind(incoming) == a.cmd, "Формат материала не совпадает с командой")
        folder = safe(root, home, "items", uid)
        prior = {}
        incoming_hashes = None
        for path, row in records(root, home):
            if component(row.get("id")).casefold() == uid.casefold():
                require(not prior and row["id"] == uid, f"Повтор идентификатора {uid}")
                prior, folder = row, path.parent
            elif incoming and row.get("files"):
                known = {str((path.parent / p).resolve()) for p in row["files"]}
                require(known != set(map(str, incoming)), f"Эти файлы уже привязаны к {row['id']}")
                if len(known) == len(incoming) and all(Path(f).is_file() for f in known):
                    existing = [Path(f) for f in known]
                    if sorted(f.stat().st_size for f in existing) == sorted(f.stat().st_size for f in incoming):
                        incoming_hashes = incoming_hashes or sorted(map(digest, incoming))
                        require(sorted(map(digest, existing)) != incoming_hashes,
                                f"Материал уже есть под id {row['id']}")
        dest = safe(root, folder, "item.json")
        require(not dest.exists() or prior, f"Папка занята другой карточкой {folder}")
        obj = dict(prior, id=uid)
        if a.cmd != "attach":
            require(a.cmd != "idea" or not obj.get("files"), "Нельзя заменить готовый файл идеей")
            for key in FIELDS:
                val = getattr(a, key)
                if val is not None:
                    obj[key] = val
            if a.caption_file:
                obj["caption"] = Path(a.caption_file).expanduser().read_text(encoding="utf-8")
            obj.setdefault("title", incoming[0].stem if incoming else "")
            require(obj["title"].strip(), "Укажи --title для идеи")
            for key in ("description", "category", "caption"):
                obj.setdefault(key, "")
            default = {"idea": "Идея", "video": "Ролик", "carousel": "Карусель"}[a.cmd]
            if "pipeline" not in obj or (incoming and a.pipeline is None and obj["pipeline"] == "Идея"):
                obj["pipeline"] = default
            if not obj.get("status") or (incoming and obj.get("status") == "plan" and not prior.get("files")):
                obj["status"] = "ready" if incoming else "plan"
            obj["files"] = [store(root, folder, "files", f, a.link) for f in incoming]
        for k, inputs in (("sources", src), ("references", refs)):
            if inputs or k in obj or a.cmd != "attach":
                require(isinstance(obj.get(k, []), list), f"Некорректное поле {k}")
                obj[k] = unique(obj.get(k, []) + [store(root, folder, k, f, a.link) for f in inputs])
        check_record(obj, folder)
        folder.mkdir(parents=True, exist_ok=True)
        save(dest, obj)
        return obj


def existing_cards(root, project, state):
    """Read GUI-owned cards for list output. Preserve the identifiers generated by Swift."""
    pid, ready = project["id"], root / project["folder"]
    result, used = {}, {}

    def add(row, key=None, prefix="v-", allow_idea=False):
        require(isinstance(row, dict), "Некорректная карточка в каталоге")
        file = row.get("file", "")
        if key is None:
            key = row.get("id") or prefix + hashlib.sha256(
                unicodedata.normalize("NFC", file).encode()).hexdigest()[:20]
        entry = {**row, **state.get("changes", {}).get(key, {})}
        files = ([ready / entry["file"]] if entry.get("file") else
                 [Path(v) for v in entry.get("files", [])])
        if not files and not allow_idea:
            return
        try:
            files_kind(files)
        except ValueError:
            return
        paths = frozenset(f.resolve() for f in files)
        if paths:
            if paths in used:
                return
            used[paths] = key
        entry.update(id=key, project=pid, files=[str(f) for f in files])
        entry.setdefault("title", files[0].stem if files else "Идея")
        entry.setdefault("status", "ready" if files else "plan")
        if key not in state.get("deleted", []):
            result[key] = entry

    if pid == "moonia":
        for row in read(root / "studio/catalog.json", []):
            add(row, allow_idea=True)
    for uid, row in state.get("plans", {}).items():
        add(row, uid, allow_idea=True)
    for row in read(root / f"native/Seeds/{pid}.json", []):
        add(row)
    for uid, row in state.get("imported", {}).items():
        add(row, uid)
    if ready.is_dir():
        for f in sorted(ready.iterdir()):
            if (f.suffix.lower() in VIDEOS and not f.name.startswith(".")
                    and f.is_file() and not f.is_symlink()):
                prefix = "v-" if pid == "moonia" and f.suffix.lower() == ".mp4" else "f-"
                add({"file": f.name}, prefix=prefix)
    return result, used


def inventory(root, known, a):
    rows, errors = [], []
    for project in known:
        pid = project["id"]
        home = safe(root, "media", pid)
        state_file = root / ("data/board.json" if pid == "moonia" else f"data/library/{pid}.json")
        state = read(state_file, {})
        require(isinstance(state, dict), f"Повреждён файл {state_file}")
        for field in ("changes", "plans", "imported"):
            require(isinstance(state.get(field, {}), dict), f"Неверное поле {field} в {state_file}")
        cards, matched = existing_cards(root, project, state) if a.cmd == "list" else ({}, {})
        seen, used = set(), set()
        if a.cmd == "validate" and not (root / project["folder"]).is_dir():
            errors.append(f"{pid} — не найдена папка {project['folder']}")
        for path, obj in records(root, home):
            try:
                uid = component(obj.get("id"))
                require(uid.casefold() not in seen, f"Повтор идентификатора {uid}")
                seen.add(uid.casefold())
                if a.cmd == "validate":
                    _, files = check_record(obj, path.parent)
                    key = frozenset(files)
                    require(not key or key not in used, f"Повтор готовых файлов {uid}")
                    used.add(key)
                    rows.append(uid)
                    continue
                if uid in state.get("deleted", []):
                    continue
                paths = frozenset((path.parent / f).resolve() for f in obj.get("files", []))
                key = uid if uid in cards else matched.get(paths, uid)
                current = cards.get(key, {})
                if current.get("files") or (current and not paths):
                    visible = {**obj, **current}
                else:
                    visible = {**current, **obj}
                    if paths:
                        visible["status"] = obj.get("status", "ready")
                visible.update(state.get("changes", {}).get(key, {}))
                cards[key] = {**visible, "id": key, "project": pid, "manifest": str(path)}
            except (OSError, ValueError) as exc:
                errors.append(f"{path} — {exc}")
        rows.extend(c for c in cards.values()
                    if not getattr(a, "status", None) or c.get("status") == a.status)
    if a.cmd == "validate":
        return {"ok": not errors, "checked": len(rows), "errors": errors}
    require(not errors, "\n".join(errors))
    require(a.offset >= 0 and a.limit > 0, "Нужны --offset ≥ 0 и --limit > 0")
    return {"projects": known, "total": len(rows), "items": rows[a.offset:a.offset + a.limit]}


def trends(root, project, status, as_json):
    """Feed from the trend collector joined with Denis's marks (data/library/<id>-trends.json)."""
    pid = project["id"]
    feed = read(safe(root, "media", pid, "trends", "feed.json"), {"items": []})
    require(isinstance(feed, dict) and isinstance(feed.get("items"), list),
            "Не удалось прочитать ленту трендов (feed.json)")
    marks = read(root / f"data/library/{pid}-trends.json", {})
    require(isinstance(marks, dict), "Не удалось прочитать отметки по трендам")
    keys = ("id", "platform", "url", "author", "title", "titleRu", "type", "views", "ratio",
            "publishedAt", "ideaTitle", "idea", "summary", "why")
    items, seen = [], set()
    for row in feed["items"]:
        if not isinstance(row, dict) or not isinstance(row.get("id"), str) or row["id"] in seen:
            continue
        seen.add(row["id"])
        mark = marks.get(row["id"]) if isinstance(marks.get(row["id"]), dict) else {}
        state = mark.get("status") if mark.get("status") in ("work", "skip") else "new"
        if status and state != status:
            continue
        item = {k: row.get(k) for k in keys}
        item.update(status=state, at=mark.get("at"), card="t-" + row["id"] if state == "work" else None)
        items.append(item)
    items.sort(key=lambda i: (-(i["ratio"] or 0), -(i["views"] or 0)))
    result = {"project": pid, "updatedAt": feed.get("updatedAt"), "total": len(items), "items": items}
    if as_json:
        return result
    lines = [f"{pid}: {len(items)} шт., лента от {feed.get('updatedAt') or 'нет данных'}"]
    for i in items:
        ratio = f" ×{i['ratio']:g}" if i["ratio"] else ""
        lines.append(f"[{i['status']}] {i['id']} · {i['platform']} · {i['views'] or 0}{ratio} · "
                     f"{i['titleRu'] or i['title']} · {i['url']}")
    return "\n".join(lines)


def cli(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    groups = parser.add_subparsers(dest="cmd", required=True)
    for cmd in ("project", "idea", "video", "carousel", "attach", "assets", "list", "validate", "trends"):
        sub = groups.add_parser(cmd)
        sub.add_argument("--root", type=Path, default=argparse.SUPPRESS)
        if cmd == "trends":
            sub.add_argument("project")
            sub.add_argument("--status", choices=("new", "work", "skip"))
            sub.add_argument("--json", action="store_true")
        elif cmd == "project":
            sub.add_argument("id")
            sub.add_argument("--name", required=True)
            sub.add_argument("--folder")
        elif cmd in ("list", "validate"):
            sub.add_argument("project", nargs="?")
            if cmd == "list":
                sub.add_argument("--status", choices=STAGES)
                sub.add_argument("--limit", type=int, default=100)
                sub.add_argument("--offset", type=int, default=0)
        else:
            sub.add_argument("project")
            if cmd != "assets":
                sub.add_argument("id")
            if cmd in ("video", "carousel"):
                sub.add_argument("files", nargs="+")
            if cmd in ("idea", "video", "carousel"):
                for field in FIELDS:
                    if field != "caption":
                        sub.add_argument("--" + field)
                caption = sub.add_mutually_exclusive_group()
                caption.add_argument("--caption")
                caption.add_argument("--caption-file")
            sub.add_argument("--source", action="append", default=[])
            sub.add_argument("--reference", action="append", default=[])
            sub.add_argument("--link", action="store_true")
    args = parser.parse_args(argv)
    root = args.root.expanduser().resolve()
    if args.cmd == "project":
        return register(root, args)
    known = projects(root)
    if args.project is not None:
        pid = component(args.project)
        require(pid.casefold() in known, f"Сначала зарегистрируй проект {pid}")
        known = {pid.casefold(): known[pid.casefold()]}
    if args.cmd == "trends":
        return trends(root, next(iter(known.values())), args.status, args.json)
    if args.cmd in ("list", "validate"):
        return inventory(root, list(known.values()), args)
    project = next(iter(known.values()))
    if args.cmd == "video" and not args.link:
        ready = (root / project["folder"]).resolve()
        require(not any(Path(v).expanduser().resolve().parent == ready for v in args.files),
                "Ролик уже виден в папке проекта. Привяжи исходники через attach или укажи --link")
    return put(root, safe(root, "media", project["id"]), args)


if __name__ == "__main__":
    try:
        result = cli()
    except (OSError, ValueError, RuntimeError, TypeError) as error:
        print(json.dumps({"error": str(error)}, ensure_ascii=False), file=sys.stderr)
        sys.exit(2)
    print(result if isinstance(result, str) else json.dumps(result, ensure_ascii=False, indent=2))
    if isinstance(result, str):
        sys.exit(0)
    sys.exit(1 if result.get("ok") is False else 0)
