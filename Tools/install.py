"""Paired, local installation. No Lightroom catalog access. No running app is terminated."""
from contextlib import contextmanager, nullcontext
import datetime
import os
from pathlib import Path
import plistlib
import re
import shutil
import sqlite3
import stat
import subprocess
import sys
import tempfile
import uuid
import zipfile

ROOT = Path(__file__).resolve().parents[1]
APP = Path("/Applications/光屿.app")
PLUGIN = Path.home() / "Library/Application Support/Adobe/Lightroom/Modules/Guangyu.lrplugin"
INDEX = Path.home() / "Library/Application Support/GuangyuStudio/Library/Guangyu.sqlite3"
BACKUPS = ROOT / "Backups"
ARCHIVE = APP.name + ".zip"


def zip_name(entry):
    # ditto writes UTF-8 names, including on systems which omit the ZIP UTF-8 bit.
    name = entry.filename
    if not entry.flag_bits & 0x800:
        name = name.encode("cp437").decode("utf-8")
    parts = name.rstrip("/").split("/")
    if parts[0] == "__MACOSX":
        parts = parts[1:]
    if (parts and parts[0] not in (APP.name, "._" + APP.name)
            or any(p in ("", ".", "..") for p in parts)
            or "\\" in name or stat.S_ISLNK(entry.external_attr >> 16)):
        raise ValueError("安装包包含不受支持的路径。")
    return name


def archive_info(path):
    if not path.is_file() or path.is_symlink():
        raise ValueError("找不到光屿压缩包。")
    with zipfile.ZipFile(path) as archive:
        entries = archive.infolist()
        if sum(e.file_size for e in entries) > 512 * 1024 * 1024:
            raise ValueError("安装包过大。")
        items = {zip_name(e): e for e in entries}
        if len(items) != len(entries):
            raise ValueError("安装包存在重名文件。")
        info = plistlib.loads(archive.read(items[APP.name + "/Contents/Info.plist"]))
        if info.get("CFBundleIdentifier") != "local.guangyu.studio":
            raise ValueError("压缩包不是光屿。")
        return info["CFBundleShortVersionString"], info["CFBundleVersion"]


@contextmanager
def unpack(path):
    archive_info(path)
    with tempfile.TemporaryDirectory(prefix="GuangyuInstall-") as tmp:
        subprocess.run(["/usr/bin/ditto", "-x", "-k", str(path), tmp], check=True)
        app = Path(tmp) / APP.name
        subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)], check=True)
        yield app


def pack(app, folder):
    if app.name != APP.name or app.is_symlink() or not app.is_dir():
        raise ValueError("找不到待压缩的光屿应用。")
    folder.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        path = Path(tmp) / ARCHIVE
        subprocess.run(["/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent",
                        str(app), str(path)], check=True)
        with unpack(path) as restored:
            subprocess.run(["/usr/bin/diff", "-qr", str(app), str(restored)], check=True)
        path.replace(folder / ARCHIVE)


def prune_archives(backups, latest):
    # Only rotate the installer’s own app ZIPs. Database and module backups stay put.
    seen = set()
    candidates = []
    for folder in backups.iterdir():
        if (not re.fullmatch(r"[0-9]{8}-[0-9]{6}-[a-f0-9]{6}", folder.name)
                or folder.is_symlink() or not folder.is_dir()):
            continue
        path = folder / ARCHIVE
        if path.is_file() and not path.is_symlink():
            candidates.append(path)
    # The timestamp in a backup folder name only resolves to seconds.
    candidates.sort(key=lambda p: (p.parent == latest, p.stat().st_mtime_ns), reverse=True)
    for path in candidates:
        try:
            version = archive_info(path)
            if version in seen or len(seen) >= 2:
                path.unlink()
            else:
                seen.add(version)
        except (OSError, KeyError, ValueError, plistlib.InvalidFileException, zipfile.BadZipFile):
            print("保留无法核实的旧压缩包", path.parent.name, file=sys.stderr)


def quiet():
    running = subprocess.run(["/usr/bin/pgrep", "-x", "Guangyu|Lightroom|Adobe Lightroom Classic"], capture_output=True)
    if running.returncode != 1:
        raise RuntimeError("无法确认光屿和 Lightroom 已退出。原安装保持不变。")


def package_check(app, plugin, release):
    for name in ("Bridge.lua", "Grade.lua", "Info.lua"):
        if not (plugin / name).is_file():
            raise RuntimeError("插件文件不完整。")
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    with (app / "Contents/Info.plist").open("rb") as f:
        info = plistlib.load(f)
    if info.get("CFBundleIdentifier") != "local.guangyu.studio":
        raise RuntimeError("应用标识不匹配。")
    if release:
        assert info["CFBundleShortVersionString"] == "0.6.0" and info["CFBundleVersion"] == "10"
        assert (app / "Contents/Resources/Skills/guangyu-photography/SKILL.md").is_file()
        bundled = app / "Contents/Resources/Guangyu.lrplugin"
        assert "minor = 5, revision = 0" in (plugin / "Info.lua").read_text()
        for name in ("Catalog.lua", "Mask.lua", "ExportProof.lua", "Desk.lua", "Foreground.lua", "DevelopState.lua", "PhotoSession.lua"):
            assert (plugin / name).is_file()
        assert {p.name: p.read_bytes() for p in bundled.glob("*.lua")} == {
            p.name: p.read_bytes() for p in plugin.glob("*.lua")
        }


def copy_index(src, dest):
    if dest.exists():
        raise RuntimeError("备份文件已存在。")
    with sqlite3.connect(src.as_uri() + "?mode=ro", uri=True) as previous, sqlite3.connect(dest) as target:
        previous.backup(target)
        if target.execute("PRAGMA quick_check").fetchone() != ("ok",):
            raise RuntimeError("索引备份核对失败。")
    target.close()
    previous.close()
    dest.chmod(0o600)


def deploy(app, plugin, index, backups, source, restore=False, check=quiet, simulate=False):
    check()
    archive = source / ARCHIVE
    bundle = unpack(archive) if archive.exists() else nullcontext(source / APP.name)
    with bundle as incoming:
        saved = install_pair(app, plugin, index, backups, source, incoming, restore, check, simulate)
    if (saved / ARCHIVE).is_file() and not restore:
        try:
            prune_archives(backups, saved)
        except OSError:
            print("安装已完成，旧压缩包未清理。", file=sys.stderr)
    return saved


def install_pair(app, plugin, index, backups, source, incoming, restore, check, simulate):
    plugin_src = source / "Guangyu.lrplugin" if restore else incoming / "Contents/Resources/Guangyu.lrplugin"
    package_check(incoming, plugin_src, not restore)
    if any(p.is_symlink() for p in (app, plugin, index, backups)):
        raise RuntimeError("安装位置为符号链接，未更改。")
    key = datetime.datetime.now().strftime("%Y%m%d-%H%M%S") + "-" + uuid.uuid4().hex[:6]
    destination = backups / key
    destination.mkdir(parents=True, mode=0o700)
    # Keep the Lightroom module in place for app-only releases. Still include it in the backup.
    same_plugin = (
        not restore and plugin.is_dir()
        and {f.name for f in plugin.iterdir()} == {f.name for f in plugin_src.iterdir()}
        and all(f.is_file() and not f.is_symlink() and f.read_bytes() == (plugin_src / f.name).read_bytes()
                for f in plugin.iterdir())
    )
    pairs = [(app, incoming)]
    if same_plugin:
        subprocess.run(["/usr/bin/ditto", str(plugin), str(destination / plugin.name)], check=True)
    else:
        pairs.append((plugin, plugin_src))
    if index.is_file():
        copy_index(index, destination / index.name)
    if restore and (source / index.name).is_file():
        if any(Path(str(index) + ext).exists() for ext in ("-shm", "-wal", "-journal")):
            raise RuntimeError("索引仍有未合并的写入。")
        pairs.append((index, source / index.name))
    stages, prior = {}, {}
    try:
        for target, src in pairs:
            target.parent.mkdir(parents=True, exist_ok=True)
            stage = target.with_name(".guangyu-" + key + "-" + target.name)
            if stage.exists():
                raise RuntimeError("临时目录已存在。")
            stages[target] = stage
            if target == index:
                copy_index(src, stage)
            else:
                subprocess.run(["/usr/bin/ditto", str(src), str(stage)], check=True)
                if target == app and target.exists():
                    pack(target, destination)
                elif target.exists():
                    subprocess.run(["/usr/bin/ditto", str(target), str(destination / target.name)], check=True)
        package_check(stages[app], stages.get(plugin, plugin), not restore)
        check()
        for target, _ in pairs:
            parked = target.with_name(".guangyu-old-" + key + "-" + target.name)
            if target.exists():
                target.rename(parked)
                prior[target] = parked
            else:
                prior[target] = None
            stages[target].rename(target)
            if simulate and target == app:
                raise RuntimeError("rollback fixture")
        package_check(app, plugin, not restore)
    except BaseException:
        for target, parked in reversed(list(prior.items())):
            if target.exists():
                target.rename(stages[target])
            if parked:
                parked.rename(target)
        raise
    finally:
        # Paths here are unique to this run. Original installations have independent backups.
        for path in stages.values():
            if path.is_dir():
                shutil.rmtree(path)
            elif path.is_file():
                path.unlink()
    for path in prior.values():
        if path and path.is_dir():
            shutil.rmtree(path)
        elif path and path.is_file():
            path.unlink()
    return destination


def main():
    os.umask(0o077)
    build = ROOT / "build"
    if len(sys.argv) == 4 and sys.argv[1] == "--pack":
        pack(Path(sys.argv[2]), Path(sys.argv[3]))
        return
    if sys.argv[1:] == ["--self-test"]:
        with tempfile.TemporaryDirectory() as test:
            fake = Path(test)
            app, plugin, index = fake / "光屿.app", fake / "Guangyu.lrplugin", fake / "Library.sqlite3"
            with sqlite3.connect(index) as connection:
                connection.execute("CREATE TABLE sample(i)")
                connection.execute("INSERT INTO sample VALUES (1)")
            connection.close()
            args = app, plugin, index, fake / "backups"
            deploy(*args, build, check=lambda: None)
            before = plugin.stat().st_ino
            same = deploy(*args, build, check=lambda: None)
            assert plugin.stat().st_ino == before and (same / plugin.name / "Info.lua").is_file()
            assert (same / ARCHIVE).is_file() and not (same / app.name).exists()
            (plugin / "preserve").write_text("ok")
            try:
                deploy(*args, build, check=lambda: None, simulate=True)
            except RuntimeError as e:
                assert str(e) == "rollback fixture"
            else:
                raise AssertionError("no simulated failure")
            assert (plugin / "preserve").read_text() == "ok"
            saved = deploy(*args, build, check=lambda: None)
            assert len(list(args[3].glob("*/" + ARCHIVE))) == 1
            assert (same / plugin.name / "Info.lua").is_file() and (same / index.name).is_file()
            assert not list(args[3].rglob("*.app"))
            with sqlite3.connect(index) as connection:
                connection.execute("INSERT INTO sample VALUES (2)")
            connection.close()
            saved2 = deploy(*args, saved, restore=True, check=lambda: None)
            assert sqlite3.connect(index).execute("SELECT count(*) FROM sample").fetchone()[0] == 1
            assert sqlite3.connect(saved2 / index.name).execute("SELECT count(*) FROM sample").fetchone()[0] == 2
            assert not list(args[3].rglob("*.app"))
            print("PASS isolated ZIP install, injected failure, automatic rollback, rotation, restore and index backup")
        return
    if sys.argv[1:] == ["--install"]:
        backup = deploy(APP, PLUGIN, INDEX, BACKUPS, build)
    elif len(sys.argv) == 3 and sys.argv[1] == "--restore":
        source = (BACKUPS / sys.argv[2]).resolve()
        if source.parent != BACKUPS or not source.is_dir():
            raise RuntimeError("备份目录不正确。")
        backup = deploy(APP, PLUGIN, INDEX, BACKUPS, source, restore=True)
    else:
        raise SystemExit("install.py --install | --restore BACKUP_NAME | --self-test")
    print("Backup", backup)
    print("Verified", app_version(APP))


def app_version(app):
    with (app / "Contents/Info.plist").open("rb") as f:
        return plistlib.load(f)["CFBundleShortVersionString"]


if __name__ == "__main__":
    main()
