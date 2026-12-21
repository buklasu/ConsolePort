import asyncio
import glob
import hashlib
import json
import os
import shutil
import ssl
import tempfile
import urllib.request
import zipfile

try:
    import decky
except ImportError:  # allows running the backend logic outside Decky for testing
    import logging
    import types

    _home = os.path.expanduser("~")
    decky = types.SimpleNamespace(
        logger=logging.getLogger("consoleport-edited"),
        DECKY_USER_HOME=_home,
        DECKY_PLUGIN_SETTINGS_DIR=os.environ.get("CPE_SETTINGS", "/tmp/cpe/settings"),
        DECKY_PLUGIN_RUNTIME_DIR=os.environ.get("CPE_RUNTIME", "/tmp/cpe/runtime"),
    )

REPO = "buklasu/ConsolePort"
PREFIX = "ConsolePortEdited"
API = "https://api.github.com/repos/" + REPO
USER_AGENT = "ConsolePortEdited-Decky"


# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------

def _ssl_context():
    for cafile in ("/etc/ssl/certs/ca-certificates.crt", "/etc/ssl/cert.pem"):
        if os.path.exists(cafile):
            return ssl.create_default_context(cafile=cafile)
    return ssl.create_default_context()


def _http_get(url, accept="application/vnd.github+json", timeout=30):
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": accept})
    with urllib.request.urlopen(req, timeout=timeout, context=_ssl_context()) as resp:
        return resp.read()


def _settings_path():
    os.makedirs(decky.DECKY_PLUGIN_SETTINGS_DIR, exist_ok=True)
    return os.path.join(decky.DECKY_PLUGIN_SETTINGS_DIR, "settings.json")


def _load_settings():
    try:
        with open(_settings_path(), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def _save_settings(data):
    tmp = _settings_path() + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
    os.replace(tmp, _settings_path())


def _runtime(*parts):
    path = os.path.join(decky.DECKY_PLUGIN_RUNTIME_DIR, *parts)
    os.makedirs(path, exist_ok=True)
    return path


# ---------------------------------------------------------------------------
# Finding the World of Warcraft AddOns folder
# ---------------------------------------------------------------------------

def _compatdata_roots():
    home = decky.DECKY_USER_HOME
    roots = [
        os.path.join(home, ".local/share/Steam/steamapps/compatdata"),
        os.path.join(home, ".steam/steam/steamapps/compatdata"),
    ]
    roots += glob.glob("/run/media/*/steamapps/compatdata")
    roots += glob.glob("/run/media/*/*/steamapps/compatdata")
    seen, out = set(), []
    for r in roots:
        real = os.path.realpath(r)
        if os.path.isdir(real) and real not in seen:
            seen.add(real)
            out.append(real)
    return out


def find_addons_dirs():
    found = []
    for root in _compatdata_roots():
        for pf in ("Program Files (x86)", "Program Files"):
            pattern = os.path.join(root, "*", "pfx", "drive_c", pf, "World of Warcraft", "_*_")
            for flavor_dir in glob.glob(pattern):
                if os.path.isdir(os.path.join(flavor_dir, "Interface", "AddOns")) or \
                   os.path.isdir(os.path.join(flavor_dir, "WTF")):
                    found.append(os.path.join(flavor_dir, "Interface", "AddOns"))
    return sorted(set(found))


def _score(addons_dir):
    flavor = os.path.basename(os.path.dirname(os.path.dirname(addons_dir)))
    has_edited = os.path.isdir(os.path.join(addons_dir, PREFIX))
    has_original = os.path.isdir(os.path.join(addons_dir, "ConsolePort"))
    return (has_edited, has_original, flavor == "_forever_", flavor == "_retail_")


def get_addons_dir():
    settings = _load_settings()
    saved = settings.get("addons_dir")
    if saved and os.path.isdir(os.path.dirname(saved)):
        return saved
    candidates = find_addons_dirs()
    if not candidates:
        return None
    best = max(candidates, key=_score)
    settings["addons_dir"] = best
    _save_settings(settings)
    return best


def _flavor_of(addons_dir):
    return os.path.basename(os.path.dirname(os.path.dirname(addons_dir))) if addons_dir else None


# ---------------------------------------------------------------------------
# GitHub releases
# ---------------------------------------------------------------------------

def _addon_asset(release):
    for asset in release.get("assets", []):
        name = asset.get("name", "")
        if name.startswith(PREFIX + "-") and name.endswith(".zip") and "Decky" not in name:
            return asset
    return None


def list_releases():
    data = json.loads(_http_get(API + "/releases?per_page=50"))
    out = []
    for rel in data:
        if rel.get("draft"):
            continue
        asset = _addon_asset(rel)
        if not asset:
            continue
        out.append({
            "tag": rel.get("tag_name"),
            "name": rel.get("name") or rel.get("tag_name"),
            "published": rel.get("published_at"),
            "url": asset.get("browser_download_url"),
            "size": asset.get("size", 0),
            "notes": rel.get("body") or "",
        })
    return out


# ---------------------------------------------------------------------------
# Installing
# ---------------------------------------------------------------------------

def _installed_dirs(addons_dir):
    if not addons_dir or not os.path.isdir(addons_dir):
        return []
    return sorted(d for d in os.listdir(addons_dir)
                  if d.startswith(PREFIX) and os.path.isdir(os.path.join(addons_dir, d)))


def _snapshot(base, dirs):
    """Relative file paths, plus a hash of every .toc, for the given addon folders."""
    files, tocs = set(), {}
    for d in dirs:
        for root, _, names in os.walk(os.path.join(base, d)):
            for n in names:
                full = os.path.join(root, n)
                rel = os.path.relpath(full, base).replace(os.sep, "/")
                files.add(rel)
                if n.lower().endswith(".toc"):
                    with open(full, "rb") as f:
                        tocs[rel] = hashlib.sha1(f.read()).hexdigest()
    return files, tocs


def _validate_zip(zf):
    tops = set()
    for name in zf.namelist():
        norm = name.replace("\\", "/")
        if norm.startswith("/") or ".." in norm.split("/"):
            raise ValueError("Unsafe path in zip: " + name)
        top = norm.split("/", 1)[0]
        if not top.startswith(PREFIX):
            raise ValueError("Unexpected folder in zip: " + top)
        tops.add(top)
    if PREFIX not in tops:
        raise ValueError("The zip does not contain " + PREFIX)
    return sorted(tops)


def install_release(tag=None):
    addons_dir = get_addons_dir()
    if not addons_dir:
        raise RuntimeError("World of Warcraft AddOns folder not found")
    os.makedirs(addons_dir, exist_ok=True)

    releases = list_releases()
    if not releases:
        raise RuntimeError("No packaged releases found on GitHub")
    rel = releases[0] if not tag else next((r for r in releases if r["tag"] == tag), None)
    if not rel:
        raise RuntimeError("Release not found: " + str(tag))

    work = tempfile.mkdtemp(dir=_runtime("tmp"))
    try:
        zip_path = os.path.join(work, "addon.zip")
        with open(zip_path, "wb") as f:
            f.write(_http_get(rel["url"], accept="application/octet-stream", timeout=300))

        staging = os.path.join(work, "staging")
        with zipfile.ZipFile(zip_path) as zf:
            new_dirs = _validate_zip(zf)
            zf.extractall(staging)

        old_dirs = _installed_dirs(addons_dir)
        old_files, old_tocs = _snapshot(addons_dir, old_dirs)
        new_files, new_tocs = _snapshot(staging, new_dirs)

        # Keep the currently installed version as a backup (one previous version).
        settings = _load_settings()
        backup_root = _runtime("backup")
        if old_dirs:
            shutil.rmtree(backup_root, ignore_errors=True)
            os.makedirs(backup_root, exist_ok=True)
            for d in old_dirs:
                shutil.move(os.path.join(addons_dir, d), os.path.join(backup_root, d))
            settings["backup_tag"] = settings.get("installed_tag") or "unknown"

        try:
            for d in new_dirs:
                shutil.move(os.path.join(staging, d), os.path.join(addons_dir, d))
        except Exception:
            # Put the previous version back if the new one could not be moved in.
            for d in _installed_dirs(addons_dir):
                shutil.rmtree(os.path.join(addons_dir, d), ignore_errors=True)
            for d in old_dirs:
                src = os.path.join(backup_root, d)
                if os.path.isdir(src):
                    shutil.move(src, os.path.join(addons_dir, d))
            raise

        restart = bool(old_dirs) and (bool(new_files - old_files) or old_tocs != new_tocs)
        settings["installed_tag"] = rel["tag"]
        _save_settings(settings)
        return {
            "ok": True,
            "tag": rel["tag"],
            "first_install": not old_dirs,
            "restart_required": restart or not old_dirs,
        }
    finally:
        shutil.rmtree(work, ignore_errors=True)


def get_status():
    addons_dir = get_addons_dir()
    settings = _load_settings()
    installed_dirs = _installed_dirs(addons_dir)
    status = {
        "addons_dir": addons_dir,
        "flavor": _flavor_of(addons_dir),
        "installed": bool(installed_dirs),
        "installed_tag": settings.get("installed_tag") if installed_dirs else None,
        "backup_tag": settings.get("backup_tag"),
        "latest_tag": None,
        "error": None,
    }
    try:
        releases = list_releases()
        status["latest_tag"] = releases[0]["tag"] if releases else None
    except Exception as e:  # network problems should not break the panel
        status["error"] = "Brak połączenia z GitHubem: " + str(e)
    status["update_available"] = bool(
        status["latest_tag"] and status["latest_tag"] != status["installed_tag"]
    )
    return status


# ---------------------------------------------------------------------------
# Decky entry point
# ---------------------------------------------------------------------------

class Plugin:
    async def _main(self):
        self.lock = asyncio.Lock()
        decky.logger.info("ConsolePort Edited plugin loaded")

    async def _unload(self):
        pass

    async def get_status(self):
        loop = asyncio.get_event_loop()
        return await loop.run_in_executor(None, get_status)

    async def install(self, tag=None):
        async with self.lock:
            loop = asyncio.get_event_loop()
            try:
                return await loop.run_in_executor(None, install_release, tag or None)
            except Exception as e:
                decky.logger.exception("Install failed")
                return {"ok": False, "error": str(e)}
