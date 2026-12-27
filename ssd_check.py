#claude
"""SSD-Check: scannt den ganzen Mac und schlägt nach Kategorien vor, was weg kann.

Gelöscht wird nichts direkt: Nur was du selbst ankreuzt und mit "ja" bestätigst,
wird in den Papierkorb gelegt. Den leerst du selbst im Finder.

    python3 ssd_check.py              alles scannen, mit Übersicht
    python3 ssd_check.py ~/Movies /Applications     bestimmte Ordner scannen
    python3 ssd_check.py --report     nur Textbericht, ohne Oberfläche
"""

import argparse
import ctypes
import curses
import datetime
import locale
import os
import shlex
import shutil
import signal
import stat
import subprocess
import sys
import time
import unicodedata

MB = 1024 ** 2
GB = 1024 ** 3

TRASH_TOOL = "/usr/bin/trash"   # gibt es ab macOS 15
DATA_VOLUME = "/System/Volumes/Data"
SMALL_FILE = 64 * 1024          # kleinere Dateien pro Ordner zusammenfassen (spart RAM)
SF_DATALESS = 0x40000000        # macOS: Inhalt liegt nur in der Cloud
MARKERS = {"package.json", "Cargo.toml", "pyvenv.cfg"}

SAFE = "sicher"                 # wird bei Bedarf automatisch neu erzeugt
CHECK = "prüfen"                # könnte noch gebraucht werden

CACHES = "Caches & Logs"
DEV = "Entwicklung"
APPS = "Große Apps"
APP_DATA = "App-Daten & VMs"
MODELS = "KI-Modelle"
BACKUPS = "Geräte-Backups"
FILES = "Große alte Dateien"
INSTALL = "Installationsdateien"
TRASH = "Papierkorb"


# ---------------------------------------------------------------- Scanner

class Node:
    """Ein Eintrag im Baum. kind: d = Ordner, f = Datei, p = viele kleine Dateien."""

    __slots__ = ("name", "parent", "kind", "size", "used", "children", "markers", "error")

    def __init__(self, name, parent, kind, size=0, used=0):
        self.name = name
        self.parent = parent
        self.kind = kind
        self.size = size
        self.used = used        # letzter bekannter Zeitpunkt der Nutzung (nur Dateien)
        self.children = []
        self.markers = ()
        self.error = False

    def path(self):
        parts = []
        node = self
        while node is not None:
            parts.append(node.name)
            node = node.parent
        return os.path.join(*reversed(parts))


class ScanResult:
    def __init__(self, root, starts):
        self.root = root
        self.starts = starts    # die gescannten Startordner
        self.files = 0
        self.errors = 0


def scan(paths, progress=None):
    """Liest die Ordner ein. Zählt belegte Blöcke, folgt keinen Symlinks,
    bleibt je Startordner auf demselben Volume und zählt Hardlinks nur einmal."""
    if len(paths) == 1:
        root = Node(paths[0], None, "d")
        starts = [root]
    else:
        root = Node("", None, "d")      # gemeinsames Dach über allen Startordnern
        starts = [Node(path, root, "d") for path in paths]
        root.children = list(starts)
    result = ScanResult(root, starts)
    seen_links = set()
    order = []
    if root not in starts:
        order.append(root)
    stack = [(node, node.name, os.lstat(node.name).st_dev) for node in starts]
    last_update = 0.0

    while stack:
        node, path, device = stack.pop()
        order.append(node)
        try:
            with os.scandir(path) as iterator:
                entries = list(iterator)
        except OSError:
            node.error = True
            result.errors += 1
            continue

        node.markers = tuple(e.name for e in entries if e.name in MARKERS)
        small_count = small_size = 0

        for entry in entries:
            try:
                info = entry.stat(follow_symlinks=False)
            except OSError:
                result.errors += 1
                continue

            size = info.st_blocks * 512
            if stat.S_ISDIR(info.st_mode):
                if info.st_dev != device:
                    continue
                child = Node(entry.name, node, "d", size)
                node.children.append(child)
                # Reine Cloud-Ordner nicht öffnen, das würde Downloads auslösen.
                if not getattr(info, "st_flags", 0) & SF_DATALESS:
                    stack.append((child, entry.path, device))
                continue

            result.files += 1
            if info.st_nlink > 1:
                link = (info.st_dev, info.st_ino)
                if link in seen_links:
                    continue
                seen_links.add(link)
            if size < SMALL_FILE:
                small_count += 1
                small_size += size
            else:
                used = max(info.st_mtime, info.st_atime, getattr(info, "st_birthtime", 0))
                node.children.append(Node(entry.name, node, "f", size, used))

        if small_count:
            node.children.append(Node(f"<{small_count} kleine Dateien>", node, "p", small_size))

        now = time.monotonic()
        if progress and now - last_update > 0.2:
            last_update = now
            progress(result.files, path)

    # Eltern stehen in "order" immer vor ihren Kindern, rückwärts also von unten nach oben.
    for node in reversed(order):
        node.size += sum(child.size for child in node.children)
        node.children.sort(key=lambda child: child.size, reverse=True)
    return result


# ------------------------------------------------------------- Vorschläge

class Suggestion:
    def __init__(self, node, path, category, level, title, hint, command=None):
        self.node = node
        self.path = path
        self.size = node.size
        self.category = category
        self.level = level
        self.title = title
        self.hint = hint
        self.command = command


# Pfad relativ zum Home-Ordner: (Kategorie, Stufe, Titel, Hinweis, Befehl)
# Befehl "rm" = Ordner löschen, None = nur im Finder ansehen.
KNOWN = {
    ".Trash": (TRASH, CHECK, "Papierkorb", "Kurz durchsehen, dann im Finder leeren.", None),
    ".npm/_cacache": (DEV, SAFE, "npm-Cache", "Wird bei Bedarf neu geladen.",
                      "npm cache clean --force"),
    ".gradle/caches": (DEV, SAFE, "Gradle-Cache", "Wird beim nächsten Build neu geladen.", "rm"),
    ".cargo/registry": (DEV, SAFE, "Cargo-Registry", "Wird beim nächsten Build neu geladen.", "rm"),
    ".m2/repository": (DEV, CHECK, "Maven-Repository",
                       "Meist neu ladbar, selbst installierte Pakete gehen verloren.", None),
    ".ollama/models": (MODELS, CHECK, "Ollama-Modelle", "Papierkorb entfernt alle Modelle. Einzelne mit 'ollama rm' entfernen.",
                       "ollama list"),
    ".cache/huggingface": (MODELS, CHECK, "Hugging-Face-Modelle",
                           "Modelle müssten neu geladen werden.", None),
    "Library/Caches/Homebrew": (CACHES, SAFE, "Homebrew-Cache", "Alte Downloads von Homebrew.",
                                "brew cleanup -s --prune=all"),
    "Library/Caches/pip": (CACHES, SAFE, "pip-Cache", "Wird bei Bedarf neu geladen.",
                           "python3 -m pip cache purge"),
    "Library/Caches/Yarn": (CACHES, SAFE, "Yarn-Cache", "Wird bei Bedarf neu geladen.",
                            "yarn cache clean"),
    "Library/pnpm/store": (DEV, CHECK, "pnpm-Store", "Papierkorb entfernt alle Pakete. Schonender ist der Befehl:",
                           "pnpm store prune"),
    "Library/Logs": (CACHES, SAFE, "App-Logs", "Nur Protokolle, höchstens für Fehlersuche nötig.", None),
    "Library/Developer/Xcode/DerivedData": (
        DEV, SAFE, "Xcode DerivedData", "Wird beim nächsten Build neu erzeugt.", "rm"),
    "Library/Developer/Xcode/iOS DeviceSupport": (
        DEV, SAFE, "iOS DeviceSupport", "Wird beim Anschließen des Geräts neu erzeugt.", "rm"),
    "Library/Developer/Xcode/Archives": (
        DEV, CHECK, "Xcode-Archive", "Enthält Builds und Symbole veröffentlichter Apps.", None),
    "Library/Developer/CoreSimulator/Devices": (
        DEV, CHECK, "iOS-Simulatoren", "Papierkorb entfernt ALLE Simulatoren! Schonender ist der Befehl:",
        "xcrun simctl delete unavailable"),
    "Library/Application Support/MobileSync/Backup": (
        BACKUPS, CHECK, "iPhone-/iPad-Backups", "Papierkorb entfernt ALLE Backups! Einzelne im Finder löschen.",
        None),
    "Library/Application Support/Autodesk/webdeploy": (
        APP_DATA, CHECK, "Autodesk webdeploy",
        "Enthält auch die installierte Fusion-App! Nur alte Versionsordner entfernen.", None),
    "Library/Application Support/Claude/vm_bundles": (
        APP_DATA, CHECK, "Claude VM-Bundles",
        "Claude vorher beenden. Muss neu geladen werden, lokale VM-Daten gehen verloren.", None),
    "Library/Containers/com.docker.docker": (
        DEV, CHECK, "Docker", "Papierkorb entfernt ALLE Container und Daten! Schonender ist der Befehl:",
        "docker system prune"),
}

SYSTEM_DIRS = {"System", "Library", "private", "usr", "opt", "Applications", "bin", "sbin", "cores"}
PACKAGES = (".app", ".photoslibrary", ".musiclibrary", ".tvlibrary", ".fcpbundle",
            ".logicx", ".band", ".imovielibrary", ".sparsebundle", ".git")
INSTALLERS = (".dmg", ".pkg", ".iso", ".xip")


def real_path(path):
    """Beim Scan von / läuft alles über das Daten-Volume; hier wieder normale Pfade."""
    if path == DATA_VOLUME:
        return "/"
    if path.startswith(DATA_VOLUME + "/"):
        return path[len(DATA_VOLUME):]
    return path


def relative_to(path, base):
    if path == base:
        return ""
    if path.startswith(base.rstrip("/") + "/"):
        return path[len(base.rstrip("/")) + 1:]
    return None


def known_folder(node, path, rel):
    """Feste, bekannte Orte im Home-Ordner."""
    if rel is None:
        return None
    if rel in KNOWN:
        category, level, title, hint, command = KNOWN[rel]
        if command == "rm":
            command = "rm -rf " + shlex.quote(path)
        return Suggestion(node, path, category, level, title, hint, command)

    folder, name = os.path.split(rel)
    if folder in ("Library/Caches", ".cache") and not name.startswith("com.apple."):
        return Suggestion(node, path, CACHES, SAFE, f"App-Cache: {name}",
                          "App vorher beenden. Der Cache wird neu aufgebaut.",
                          "rm -rf " + shlex.quote(path))
    return None


def project_folder(node, path):
    """Neu erzeugbare Ordner in Programmierprojekten."""
    siblings = node.parent.markers if node.parent else ()
    remove = "rm -rf " + shlex.quote(path)
    if node.name == "node_modules" and "package.json" in siblings:
        return Suggestion(node, path, DEV, SAFE, "node_modules",
                          "Mit 'npm install' wiederherstellbar.", remove)
    if node.name == "target" and "Cargo.toml" in siblings:
        return Suggestion(node, path, DEV, SAFE, "Rust-Build", "Mit 'cargo build' neu erzeugbar.", remove)
    if "pyvenv.cfg" in node.markers:
        return Suggestion(node, path, DEV, CHECK, "Python-venv",
                          "Nur löschen, wenn es eine aktuelle requirements-Datei gibt.", None)
    return None


def loose_file(node, path, min_size, max_age_days):
    if node.size >= min_size and node.name.lower().endswith(INSTALLERS):
        return Suggestion(node, path, INSTALL, CHECK, "Installationsdatei",
                          "Nach der Installation meist überflüssig.")
    days = int((time.time() - node.used) / 86400)
    if node.size >= max(min_size, 500 * MB) and days >= max_age_days:
        return Suggestion(node, path, FILES, CHECK, "Große alte Datei", f"Seit {days} Tagen nicht benutzt.")
    return None


def find_suggestions(starts, home, min_size, max_age_days):
    """Geht den Baum durch. Unter einem Treffer wird nicht weitergesucht,
    deshalb zählt die Summe nichts doppelt."""
    found = []
    stack = [(node, real_path(node.path())) for node in starts]
    while stack:
        node, path = stack.pop()
        if node.size < min_size or node.kind == "p":
            continue

        rel = relative_to(path, home)
        top = path.split("/")[1]
        if rel is None and top in SYSTEM_DIRS:
            continue
        parts = (path.strip("/") if rel is None else rel).split("/")
        # In Library und versteckten Ordnern gelten nur die festen Regeln.
        private = parts[0] == "Library" or any(p.startswith(".") for p in parts[:-1])

        if node.kind == "f":
            hit = None
            if not private:
                hit = loose_file(node, path, min_size, max_age_days)
            if hit:
                found.append(hit)
            continue

        hit = known_folder(node, path, rel)
        if hit is None and not private:
            hit = project_folder(node, path)
        if hit:
            found.append(hit)
            continue
        if node.name.lower().endswith(PACKAGES):
            continue
        stack.extend((child, os.path.join(path, child.name)) for child in node.children)

    found.extend(find_apps(starts, home, max(min_size, 500 * MB), max_age_days))
    found.sort(key=lambda s: (s.level != SAFE, -s.size))
    return found


def last_opened(paths):
    """Fragt Spotlight, wann Apps zuletzt geöffnet wurden. None = unbekannt."""
    unknown = [None] * len(paths)
    if not paths:
        return unknown
    try:
        done = subprocess.run(["mdls", "-raw", "-name", "kMDItemLastUsedDate", *paths],
                              capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.SubprocessError):
        return unknown
    values = done.stdout.rstrip("\0").split("\0")
    if len(values) != len(paths):
        return unknown
    dates = []
    for value in values:
        try:
            dates.append(datetime.datetime.strptime(value, "%Y-%m-%d %H:%M:%S %z").timestamp())
        except ValueError:
            dates.append(None)
    return dates


def find_apps(starts, home, min_size, max_age_days):
    """Große Apps, die nachweislich lange nicht oder unbekannt zuletzt benutzt wurden."""
    app_folders = ("/Applications", os.path.join(home, "Applications"))
    apps = []
    stack = [(node, real_path(node.path())) for node in starts]
    while stack:
        node, path = stack.pop()
        if node.kind != "d" or node.size < min_size:
            continue
        inside = any(relative_to(path, folder) is not None for folder in app_folders)
        above = any(relative_to(folder, path) is not None for folder in app_folders)
        if inside and node.name.lower().endswith(".app"):
            apps.append((node, path))
        elif inside or above:
            stack.extend((child, os.path.join(path, child.name)) for child in node.children)

    found = []
    for (node, path), opened in zip(apps, last_opened([path for _, path in apps])):
        if opened is None:
            hint = "Letzte Nutzung unbekannt."
        else:
            days = int((time.time() - opened) / 86400)
            if days < max_age_days:
                continue
            hint = f"Seit {days} Tagen nicht geöffnet."
        found.append(Suggestion(node, path, APPS, CHECK, node.name[:-4],
                                hint + " Falls nicht mehr gebraucht: deinstallieren."))
    return found


class Group:
    """Eine Zeile der Übersicht: alle Vorschläge einer Kategorie."""

    def __init__(self, name, items):
        self.name = name
        self.items = items
        self.size = sum(item.size for item in items)
        self.safe = total(items, SAFE)


def group_suggestions(suggestions):
    by_name = {}
    for item in suggestions:
        by_name.setdefault(item.category, []).append(item)
    groups = [Group(name, items) for name, items in by_name.items()]
    return sorted(groups, key=lambda group: -group.size)


# -------------------------------------------------------------- Papierkorb

def running_programs():
    """Volle Pfade aller laufenden Programme, direkt vom System (ps kürzt und
    verändert Umlaute)."""
    system = ctypes.CDLL("/usr/lib/libproc.dylib")
    pids = (ctypes.c_int * 20000)()
    count = system.proc_listallpids(pids, ctypes.sizeof(pids))
    if count <= 0:
        raise OSError("Laufende Programme konnten nicht geprüft werden.")
    paths = []
    buffer = ctypes.create_string_buffer(4096)
    for pid in pids[:count]:
        if system.proc_pidpath(pid, buffer, 4096) > 0:
            paths.append(os.fsdecode(buffer.value))
    return paths


def why_not(item, home, programs):
    """Grund, warum ein Vorschlag nicht verschoben werden darf, sonst None."""
    path = item.path
    if item.category == TRASH:
        return "Der Papierkorb wird im Finder geleert."
    if relative_to(home, path) is not None or path.count("/") < 2:
        return "Dieser Ordner ist geschützt."
    if not os.path.lexists(path):
        return "Nicht mehr vorhanden."
    if os.path.realpath(path) != path:
        return "Der Pfad führt inzwischen woanders hin."
    if os.path.isdir(path) != (item.node.kind == "d"):
        return "Hat sich seit dem Scan verändert."
    if any(program.startswith(path + "/") for program in programs):
        return "Läuft gerade. Erst beenden."
    return None


def move_to_trash(item, home):
    """Legt einen Vorschlag in den Papierkorb. Gibt None oder den Fehler zurück."""
    try:
        problem = why_not(item, home, running_programs())
        if problem:
            return problem
        done = subprocess.run([TRASH_TOOL, "-s", item.path], capture_output=True,
                              text=True, errors="replace")
    except FileNotFoundError:
        return "Das Werkzeug 'trash' fehlt (ab macOS 15 dabei)."
    except (OSError, subprocess.SubprocessError) as error:
        return clean(str(error))
    if done.returncode != 0 or os.path.lexists(item.path):
        return clean(" ".join(done.stderr.split())) or "macOS hat das Verschieben abgelehnt."
    return None


def remove_from_tree(node):
    """Verschobenen Eintrag auch aus dem Scan-Ergebnis nehmen."""
    parent = node.parent
    if parent is None:
        return
    parent.children.remove(node)
    while parent is not None:
        parent.size -= node.size
        parent = parent.parent


# ---------------------------------------------------------------- Ausgabe

def human(size):
    if size >= GB:
        return f"{size / GB:.1f} GB"
    if size >= MB:
        return f"{size / MB:.0f} MB"
    return f"{size / 1024:.0f} KB"


def clean(text):
    """Steuerzeichen aus Dateinamen entfernen, damit sie das Terminal nicht stören."""
    text = unicodedata.normalize("NFC", text)
    return "".join(c if c.isprintable() else "?" for c in text)


def short_path(path, home):
    rel = relative_to(path, home)
    if rel is None:
        return clean(path)
    return clean("~/" + rel if rel else "~")


def total(suggestions, level):
    return sum(s.size for s in suggestions if s.level == level)


def label(node, home):
    """Startordner mit ganzem Pfad anzeigen, alles andere nur mit Namen."""
    if node.name.startswith("/"):
        return short_path(real_path(node.name), home)
    return clean(node.name) or "Ausgewählte Ordner"


def disk_line(result):
    """Freier Platz, je Volume einmal."""
    volumes = {}
    for node in result.starts:
        try:
            volumes[os.lstat(node.name).st_dev] = shutil.disk_usage(node.name)
        except OSError:
            pass                # z. B. externe Platte inzwischen ausgeworfen
    return "   ".join(f"{human(u.free)} frei von {human(u.total)}" for u in volumes.values())


def blocked_folders(result, home):
    """Wichtige Ordner im Home-Ordner, die macOS für dieses Terminal sperrt."""
    important = {"Documents", "Desktop", "Downloads", "Movies", "Music", "Pictures", ".Trash"}
    found = []
    stack = [(node, real_path(node.path())) for node in result.starts]
    while stack:
        node, path = stack.pop()
        rel = relative_to(path, home)
        if node.error and rel in important:
            found.append("~/" + rel)
        elif rel == "" or relative_to(home, path) is not None:
            stack.extend((child, os.path.join(path, child.name)) for child in node.children)
    return sorted(found)


def resolve_folders(texts):
    """Eingaben in echte Ordnerpfade umwandeln. Ordner, die schon in einem
    anderen enthalten sind, fallen weg, damit nichts doppelt zählt."""
    paths = []
    for text in texts:
        path = os.path.realpath(os.path.expanduser(text))
        if not os.path.isdir(path):
            raise ValueError(f"Ordner nicht gefunden: {text}")
        if path == "/" and os.path.isdir(DATA_VOLUME):
            path = DATA_VOLUME
        if path not in paths:
            paths.append(path)

    def inside(path, other):
        return (path != other and relative_to(real_path(path), real_path(other)) is not None
                and os.lstat(path).st_dev == os.lstat(other).st_dev)

    return [p for p in paths if not any(inside(p, other) for other in paths)]


def shown_command(suggestion):
    """Befehl nur zeigen, wenn er unverändert dargestellt werden kann."""
    command = suggestion.command
    return command if command and command.isprintable() else None


def print_report(result, suggestions, home, color, moved=(), failed=()):
    def paint(code, text):
        return f"\033[{code}m{text}\033[0m" if color else text

    def size_color(size):
        return "31" if size >= 5 * GB else "33" if size >= GB else "32"

    root = result.root
    print(paint("1", "\nSSD-Check"))
    print(disk_line(result))
    print(f"Gescannt: {', '.join(label(n, home) for n in result.starts)}  {human(root.size)} in {result.files} Dateien")

    if suggestions:
        print(paint("1", "\nÜbersicht"))
        for group in group_suggestions(suggestions):
            print(f"  {paint(size_color(group.size), human(group.size).rjust(9))}  "
                  f"{group.name:<22}davon sicher: {human(group.safe)}")

    print(paint("1", "\nGrößte Einträge"))
    for node in root.children[:10]:
        print(f"  {paint(size_color(node.size), human(node.size).rjust(9))}  {label(node, home)}")

    for level, headline in ((SAFE, "Sicher löschbar (wird neu erzeugt)"),
                            (CHECK, "Erst prüfen")):
        items = [s for s in suggestions if s.level == level]
        if not items:
            continue
        print(paint("1", f"\n{headline}: {human(total(items, level))}"))
        for item in items:
            print(f"  {paint(size_color(item.size), human(item.size).rjust(9))}  {clean(item.title)}")
            print(f"             {short_path(item.path, home)}")
            print(f"             {item.hint}")
            command = shown_command(item)
            if command:
                print(f"             $ {command}")

    if not suggestions:
        print("\nKeine Vorschläge gefunden.")
    blocked = blocked_folders(result, home)
    if blocked:
        print(paint("31", f"\nKein Zugriff, fehlt im Ergebnis: {', '.join(blocked)}"))
    if result.errors:
        print(f"\nNicht lesbare Einträge: {result.errors}. Für einen vollständigen Scan deinem Terminal")
        print("Festplattenvollzugriff geben: Systemeinstellungen > Datenschutz & Sicherheit.")
    if failed:
        print(paint("1", "\nNicht verschoben"))
        for item, reason in failed:
            print(f"  {short_path(item.path, home)}\n             {reason}")
    if moved:
        size = sum(item.size for item in moved)
        print(paint("1", f"\nIn den Papierkorb gelegt: {human(size)}"))
        for item in moved:
            print(f"  {human(item.size):>9}  {short_path(item.path, home)}")
        print("Der Platz wird erst frei, wenn du den Papierkorb leerst.\n")
    else:
        print("\nEs wurde nichts gelöscht.\n")


# -------------------------------------------------------------- Oberfläche

class Browser:
    """Ansichten: overview (Kategorien), list (Vorschläge einer Kategorie),
    confirm (alles Angekreuzte) und folders (ncdu-ähnlich)."""

    def __init__(self, screen, result, suggestions, home, analyse):
        self.screen = screen
        self.home = home
        self.analyse = analyse  # Funktion: (Pfade, Fortschritt) -> (Ergebnis, Vorschläge)
        self.message = ""
        self.moved = []
        self.failed = []
        self.load(result, suggestions)

    def load(self, result, suggestions):
        self.result = result
        self.suggestions = suggestions
        self.groups = group_suggestions(suggestions)
        self.blocked = blocked_folders(result, self.home)
        self.group = None
        self.marked = set()
        self.folder = result.root
        self.view = "overview"
        self.cursor = 0
        self.offset = 0

    def items(self):
        if self.view == "overview":
            return self.groups
        if self.view == "confirm":
            return [item for item in self.suggestions if item in self.marked]
        return self.group.items if self.view == "list" else self.folder.children

    def show(self, view, cursor=0):
        self.view = view
        self.cursor = cursor
        self.offset = 0

    def put(self, row, text, attr=0):
        height, width = self.screen.getmaxyx()
        if 0 <= row < height and width > 1:
            try:
                self.screen.addnstr(row, 0, text, width - 1, attr)
            except curses.error:
                pass

    def color(self, size):
        return curses.color_pair(1 if size >= 5 * GB else 2 if size >= GB else 3)

    def draw(self):
        self.screen.erase()
        height, width = self.screen.getmaxyx()
        items = self.items()
        bar = curses.A_REVERSE

        if self.view == "overview":
            title = (f" SSD-Check   sicher löschbar: {human(total(self.suggestions, SAFE))}"
                     f"   erst prüfen: {human(total(self.suggestions, CHECK))}")
        elif self.view == "list":
            title = f" {self.group.name}   {human(self.group.size)}"
        elif self.view == "confirm":
            title = f" In den Papierkorb legen?   {len(items)} ausgewählt   {human(self.marked_size())}"
        else:
            path = self.folder.path()
            name = short_path(real_path(path), self.home) if path else label(self.folder, self.home)
            title = f" {name}   {human(self.folder.size)}"
        self.put(0, title.ljust(width), bar)

        rows = max(1, height - 5)
        self.cursor = max(0, min(self.cursor, len(items) - 1))
        if self.cursor < self.offset:
            self.offset = self.cursor
        elif self.cursor >= self.offset + rows:
            self.offset = self.cursor - rows + 1

        biggest = max((item.size for item in items), default=0) or 1
        for i, item in enumerate(items[self.offset:self.offset + rows]):
            if self.view == "overview":
                filled = round(10 * item.size / biggest)
                count = sum(entry in self.marked for entry in item.items)
                text = (f" {human(item.size):>9}  [{'#' * filled:<10}]  {item.name:<22}"
                        f"davon sicher: {human(item.safe)}   angekreuzt: {count} von {len(item.items)}")
            elif self.view in ("list", "confirm"):
                box = "[x]" if item in self.marked else "[ ]"
                text = (f" {box} {human(item.size):>9}  {item.level:<6}  {clean(item.title)}"
                        f"  {short_path(item.path, self.home)}")
            else:
                filled = round(10 * item.size / biggest)
                suffix = "/" if item.kind == "d" else ""
                warning = "  (nicht lesbar)" if item.error else ""
                text = (f" {human(item.size):>9}  [{'#' * filled:<10}]  "
                        f"{label(item, self.home)}{suffix}{warning}")
            attr = self.color(item.size)
            if self.offset + i == self.cursor:
                attr |= curses.A_REVERSE
            self.put(1 + i, text, attr)
        if not items:
            empty = "Keine Vorschläge gefunden." if self.view == "overview" else "(leer)"
            self.put(1, "  " + empty)

        if self.view in ("list", "confirm") and items:
            item = items[self.cursor]
            self.put(height - 4, " " + item.hint, curses.A_BOLD)
            command = shown_command(item)
            if command:
                self.put(height - 3, " $ " + command)
        if self.view == "overview" and self.blocked:
            self.put(height - 4, f" Kein Zugriff, fehlt hier: {', '.join(self.blocked)}",
                     curses.color_pair(1) | curses.A_BOLD)
            self.put(height - 3, " Terminal freigeben: Systemeinstellungen > Datenschutz & Sicherheit"
                                 " > Festplattenvollzugriff")
        status = self.message or disk_line(self.result)
        if not self.message and self.marked:
            status = f"Angekreuzt: {human(self.marked_size())}   " + status
        if not self.message and self.result.errors:
            status += f"   Nicht lesbar: {self.result.errors}"
        self.put(height - 2, " " + status)
        if self.view == "confirm":
            keys = " Leertaste: abwählen   d: jetzt verschieben   Links: abbrechen   o: Finder   q: Ende"
        elif self.view == "folders":
            keys = " Enter: öffnen   Links: zurück   v: Übersicht   g: anderer Ordner   o: Finder   q: Ende"
        else:
            space = "Sicheres wählen" if self.view == "overview" else "ankreuzen"
            keys = (f" Leertaste: {space}   d: Papierkorb   Enter: öffnen   Links: zurück"
                    "   v: Ordner   g: Scannen   q: Ende")
        self.put(height - 1, keys.ljust(width), bar)
        self.screen.refresh()

    def marked_size(self):
        return sum(item.size for item in self.marked)

    def toggle(self):
        """Kreuz setzen oder entfernen. In der Übersicht nur für sichere Vorschläge."""
        items = self.items()
        if not items or self.view == "folders":
            self.message = "Ankreuzen geht nur bei Vorschlägen (v)."
            return
        item = items[self.cursor]
        if self.view == "overview":
            safe = {entry for entry in item.items if entry.level == SAFE}
            if not safe:
                self.message = "Hier musst du selbst prüfen: mit Enter öffnen und einzeln ankreuzen."
            elif safe <= self.marked:
                self.marked -= safe
            else:
                self.marked |= safe
        elif item.category == TRASH:
            self.message = "Der Papierkorb wird im Finder geleert."
        else:
            self.marked ^= {item}
            if self.view == "list":
                self.cursor += 1
            elif not self.marked:
                self.show("overview")

    def move_marked(self):
        """Erst alles Angekreuzte zeigen, dann nach getipptem "ja" verschieben."""
        if self.view == "folders":
            self.message = "Verschieben geht nur bei Vorschlägen (v)."
            return
        if not self.marked:
            self.message = "Noch nichts angekreuzt (Leertaste)."
            return
        if self.view != "confirm":
            self.show("confirm")
            return
        answer = self.ask(f" {len(self.marked)} Einträge in den Papierkorb? ja + Enter: ")
        if answer is None:
            return
        if answer.lower() != "ja":
            self.message = "Abgebrochen, nichts verschoben."
            return

        done = 0
        size = 0
        errors = []
        # Ctrl+C würde sonst offen lassen, ob der aktuelle Eintrag schon verschoben ist.
        previous = signal.signal(signal.SIGINT, signal.SIG_IGN)
        try:
            for item in self.items():
                self.status(f" Verschiebe {clean(item.title)} ...")
                problem = move_to_trash(item, self.home)
                if problem:
                    errors.append((item, problem))
                    continue
                self.moved.append(item)
                self.marked.discard(item)
                self.suggestions.remove(item)
                remove_from_tree(item.node)
                done += 1
                size += item.size
        finally:
            signal.signal(signal.SIGINT, previous)
        self.failed = errors
        self.marked.clear()
        self.groups = group_suggestions(self.suggestions)
        self.folder = self.result.root
        self.show("overview")
        self.message = f"{done} verschoben ({human(size)}). Platz wird erst nach dem Leeren des Papierkorbs frei."
        if errors:
            item, problem = errors[0]
            self.message = (f"{done} verschoben, {len(errors)} nicht. {clean(item.title)}: {problem}"
                            "  (alle Gründe nach q)")

    def jump_to(self, node):
        """Ordneransicht dort öffnen, wo der Eintrag liegt."""
        self.folder = node.parent or node
        self.show("folders", self.folder.children.index(node) if node.parent else 0)

    def open_selected(self):
        items = self.items()
        if not items:
            return
        item = items[self.cursor]
        if self.view == "overview":
            self.group = item
            self.show("list")
        elif self.view in ("list", "confirm"):
            self.jump_to(item.node)
        elif item.kind == "d":
            self.folder = item
            self.show("folders")

    def go_back(self):
        if self.view == "folders" and self.folder.parent:
            self.jump_to(self.folder)
        elif self.view == "list":
            self.show("overview", self.groups.index(self.group))
        elif self.view != "overview":
            self.show("overview")

    def ask(self, prompt):
        """Eine Zeile eingeben lassen. Leer bei Abbruch mit Esc oder Ctrl+C,
        None, wenn das Fenster zu klein ist."""
        curses.flushinp()       # vorher getippte Tasten zählen nicht als Antwort
        text = ""
        while True:
            height, width = self.screen.getmaxyx()
            room = width - len(prompt) - 2
            if room < 4 or height < 3:
                self.message = "Fenster zu klein."
                return None
            self.status(prompt + text[-room:] + "_")
            try:
                key = self.screen.get_wch()
            except KeyboardInterrupt:
                return ""
            except curses.error:
                continue
            if key in ("\n", "\r", curses.KEY_ENTER):
                return text.strip()
            if key == "\x1b":
                return ""
            if key in ("\x7f", "\b", curses.KEY_BACKSPACE):
                text = text[:-1]
            elif isinstance(key, str) and key.isprintable():
                text += key

    def ask_folder(self):
        """Nach einem Ordner fragen und ihn neu scannen."""
        text = self.ask(" Ordner scannen (leer = abbrechen): ")
        if not text:
            return
        # Aus dem Finder gezogene Ordner kommen mit \ vor Leerzeichen oder in Anführungszeichen an.
        if not os.path.isdir(os.path.expanduser(text)):
            try:
                text = " ".join(shlex.split(text))
            except ValueError:
                pass
        try:
            self.load(*self.analyse(resolve_folders([text]), self.scan_progress))
        except (ValueError, OSError) as error:
            self.message = clean(str(error))
        except KeyboardInterrupt:
            self.message = "Scan abgebrochen."

    def scan_progress(self, files, path):
        self.status(f" Scanne... {files} Dateien  {clean(path)}   (Ctrl+C: abbrechen)")

    def status(self, text):
        height, width = self.screen.getmaxyx()
        self.put(height - 2, text.ljust(width))
        self.screen.refresh()

    def reveal(self):
        items = self.items()
        if not items:
            return
        item = items[self.cursor]
        if self.view == "overview":
            self.message = "Erst mit Enter eine Kategorie öffnen."
            return
        if self.view in ("list", "confirm"):
            path = item.path
        else:
            node = item.parent if item.kind == "p" else item
            path = real_path(node.path())
        done = subprocess.run(["open", "-R", path], stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL)
        self.message = "Im Finder gezeigt." if done.returncode == 0 else "Finder konnte das nicht öffnen."

    def run(self):
        try:
            curses.curs_set(0)
        except curses.error:
            pass
        curses.use_default_colors()
        for number, shade in ((1, curses.COLOR_RED), (2, curses.COLOR_YELLOW), (3, curses.COLOR_GREEN)):
            curses.init_pair(number, shade, -1)

        while True:
            self.draw()
            key = self.screen.getch()
            self.message = ""
            page = max(1, self.screen.getmaxyx()[0] - 5)
            if key == ord("q"):
                return
            if key in (curses.KEY_DOWN, ord("j")):
                self.cursor += 1
            elif key in (curses.KEY_UP, ord("k")):
                self.cursor -= 1
            elif key == curses.KEY_NPAGE:
                self.cursor += page
            elif key == curses.KEY_PPAGE:
                self.cursor -= page
            elif key in (curses.KEY_ENTER, 10, 13, curses.KEY_RIGHT, ord("l")):
                self.open_selected()
            elif key in (curses.KEY_LEFT, curses.KEY_BACKSPACE, 127, ord("h")):
                self.go_back()
            elif key == ord("v"):
                self.show("overview" if self.view == "folders" else "folders")
            elif key == ord(" "):
                self.toggle()
            elif key == ord("d"):
                self.move_marked()
            elif key == ord("g"):
                self.ask_folder()
            elif key == ord("o"):
                self.reveal()
            self.cursor = max(0, min(self.cursor, len(self.items()) - 1))


# ------------------------------------------------------------------- Start

def show_progress(files, path):
    width = shutil.get_terminal_size().columns
    text = f"Scanne... {files} Dateien  {clean(path)}"
    sys.stderr.write("\r\033[K" + text[:max(10, width - 1)])
    sys.stderr.flush()


def main():
    parser = argparse.ArgumentParser(
        description="Durchsucht die SSD und schlägt vor, was weg kann. Angekreuztes kommt in den Papierkorb.")
    parser.add_argument("paths", nargs="*", metavar="ordner",
                        help="ein oder mehrere Ordner (Standard: der ganze Mac)")
    parser.add_argument("--report", action="store_true", help="nur Textbericht, ohne Oberfläche")
    parser.add_argument("--min-mb", type=int, default=50, help="Vorschläge erst ab dieser Größe (Standard: 50)")
    parser.add_argument("--days", type=int, default=180, help="ab wann eine große Datei als alt gilt (Standard: 180)")
    args = parser.parse_args()

    locale.setlocale(locale.LC_ALL, "")
    home = os.path.realpath(os.path.expanduser("~"))
    try:
        paths = resolve_folders(args.paths or ["/"])
    except ValueError as error:
        parser.error(str(error))

    def analyse(folders, progress):
        found = scan(folders, progress)
        return found, find_suggestions(found.starts, home, max(1, args.min_mb) * MB, args.days)

    live = sys.stderr.isatty()
    result, suggestions = analyse(paths, show_progress if live else None)
    if live:
        sys.stderr.write("\r\033[K")

    moved, failed = [], []
    interactive = sys.stdin.isatty() and sys.stdout.isatty()
    if interactive and not args.report:
        def start(screen):
            browser = Browser(screen, result, suggestions, home, analyse)
            browser.run()
            return browser.result, browser.suggestions, browser.moved, browser.failed

        result, suggestions, moved, failed = curses.wrapper(start)
    print_report(result, suggestions, home, color=sys.stdout.isatty(), moved=moved, failed=failed)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit("\nAbgebrochen.")
