"""Arma la página del instalador de placas y, con --publicar, la sube a GitHub Pages (rama gh-pages).

    python tool/publicar_instalador.py             # solo arma build/instalador para revisarla
    python tool/publicar_instalador.py --servir    # la arma y la abre en http://localhost:8765/#prueba
    python tool/publicar_instalador.py --publicar  # la arma y la publica

También arma las dos páginas de la feria, las que abren los QR (tool/qr_feria.py): /casa/ y /robot/, con la
guía animada y el botón para bajar la app (sale de web/feria/; el enlace es el de la versión de lib/version.dart).

Qué versión instala cada placa se elige en web/instalador/placas.fuente.json. Los programas salen de
firmware/versiones/<versión>/ (bootloader.bin, partitions.bin, boot_app0.bin y app.bin), con las mismas
direcciones que usa tool/cargar_esp32.ps1. La página comprueba el tamaño y la huella MD5 de cada archivo
antes de instalarlo.
"""
import argparse
import datetime
import functools
import hashlib
import http.server
import json
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "web" / "instalador"
FERIA = ROOT / "web" / "feria"
REPO = "Samestves/Domotica-Control-App"
OUT = ROOT / "build" / "instalador"
PARTS = [("bootloader.bin", 0x1000), ("partitions.bin", 0x8000), ("boot_app0.bin", 0xE000), ("app.bin", 0x10000)]
BRANCH = "gh-pages"


def build() -> dict:
    if OUT.exists():
        shutil.rmtree(OUT)
    OUT.mkdir(parents=True)
    # El código lleva su huella en el nombre pedido (app.js?v=...): así el navegador nunca mezcla un
    # index.html nuevo con un app.js viejo guardado en su caché.
    def stamp(name: str) -> str:
        return hashlib.md5((SRC / name).read_bytes()).hexdigest()[:10]
    icons_v = stamp("icons.js")
    app = (SRC / "app.js").read_text(encoding="utf-8").replace("'./icons.js'", f"'./icons.js?v={icons_v}'")
    (OUT / "app.js").write_text(app, encoding="utf-8", newline="")
    app_v = hashlib.md5(app.encode("utf-8")).hexdigest()[:10]
    html = (SRC / "index.html").read_text(encoding="utf-8").replace('src="app.js"', f'src="app.js?v={app_v}"')
    (OUT / "index.html").write_text(html, encoding="utf-8", newline="")
    shutil.copy2(SRC / "icons.js", OUT / "icons.js")
    shutil.copytree(SRC / "lib", OUT / "lib")
    (OUT / "fonts").mkdir()
    for name in ("D-DIN.otf", "D-DIN-Bold.otf", "OFL-D-DIN.txt"):
        shutil.copy2(ROOT / "assets" / "fonts" / name, OUT / "fonts" / name)
    (OUT / ".nojekyll").write_text("")  # GitHub Pages sirve los archivos tal cual

    source = json.loads((SRC / "placas.fuente.json").read_text(encoding="utf-8"))
    boards = []
    for b in source["boards"]:
        version = b["version"]
        src_dir = ROOT / "firmware" / "versiones" / version
        if not src_dir.is_dir():
            sys.exit(f"No existe firmware/versiones/{version}")
        dst = OUT / "firmware" / version
        dst.mkdir(parents=True)
        files = []
        for name, address in PARTS:
            data = (src_dir / name).read_bytes()
            if name == "bootloader.bin" and (data[0] != 0xE9 or data[2] != 2 or data[3] != 0x2F):
                sys.exit(f"{version}/bootloader.bin no tiene el encabezado esperado (DIO, 80 MHz, 4 MB)")
            (dst / name).write_bytes(data)
            files.append({
                "name": name,
                "url": f"firmware/{version}/{name}",
                "address": address,
                "size": len(data),
                "md5": hashlib.md5(data).hexdigest(),
            })
        boards.append({k: v for k, v in b.items() if k != "comentario"} | {"files": files})

    manifest = {"updated": datetime.date.today().strftime("%d-%m-%Y"), "boards": boards}
    (OUT / "placas.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
    manifest["app"] = build_feria()
    print(f"Armada en {OUT}: " + ", ".join(b["version"] for b in boards) + f" y las páginas de la feria ({manifest['app']['version']})")
    return manifest


def letras_js() -> str:
    """Las letras del robot, de lib/models/letras.dart (las mismas que dibuja la placa), para la página del robot."""
    dart = (ROOT / "lib" / "models" / "letras.dart").read_text(encoding="utf-8")
    tabla = dict(re.findall(r"^\s*'(.)': '([^']*)',", dart, re.M))
    ancho, alto, espacio = map(int, re.search(r"ancho = (\d+), alto = (\d+), espacio = (\d+)", dart).groups())
    maximo = int(re.search(r"maxLetras = (\d+)", dart).group(1))
    if len(tabla) < 40 or "A" not in tabla or "Ñ" not in tabla:
        sys.exit("No pude leer la tabla de lib/models/letras.dart")
    return ("// Armado por tool/publicar_instalador.py desde lib/models/letras.dart: las letras de un trazo del robot.\n"
            f"export const ANCHO = {ancho}, ALTO = {alto}, ESPACIO = {espacio}, MAX_LETRAS = {maximo};\n"
            f"export const TABLA = {json.dumps(tabla, ensure_ascii=False)};\n")


def app_info() -> dict:
    """El enlace a la APK de la versión de lib/version.dart, en su Release de GitHub (con el tamaño, si GitHub lo dice)."""
    dart = (ROOT / "lib" / "version.dart").read_text(encoding="utf-8")
    version = re.search(r"appVersion = 'Alpha ([\d.]+)'", dart).group(1)
    build_no = re.search(r"appBuild = (\d+);", dart).group(1)
    tag = f"v{version}+{build_no}"
    names = {abi: f"Control-Domotica-Alpha-{version}-{abi}.apk" for abi in ("arm64", "armeabi")}
    base = f"https://github.com/{REPO}/releases/download/{tag.replace('+', '%2B')}/"
    sizes, found = {}, False
    try:
        api = f"https://api.github.com/repos/{REPO}/releases/tags/{tag.replace('+', '%2B')}"
        req = urllib.request.Request(api, headers={"Accept": "application/vnd.github+json", "User-Agent": "publicar-instalador"})
        with urllib.request.urlopen(req, timeout=20) as r:
            assets = {a["name"]: a["size"] for a in json.load(r).get("assets", [])}
        found = all(n in assets for n in names.values())
        sizes = {abi: assets.get(n) for abi, n in names.items()}
    except Exception as e:  # sin internet: se arma igual, pero no se publica (ver publish)
        print(f"  (no pude preguntar a GitHub por la Release {tag}: {e})")
    if not found:
        print(f"  ¡Ojo! La Release {tag} no tiene las dos APK en GitHub: el botón de descarga fallaría.")
    return {"version": f"Alpha {version}", "tag": tag, "verified": found,
            **{abi: {"url": base + n, "size": sizes.get(abi)} for abi, n in names.items()}}


def build_feria() -> dict:
    """Las páginas de los QR: /casa/ y /robot/, con lo compartido en /feria/ y el enlace a la app en /app.json."""
    dst = OUT / "feria"
    shutil.copytree(FERIA, dst, ignore=shutil.ignore_patterns("*.html"))
    (dst / "letras.js").write_text(letras_js(), encoding="utf-8", newline="")
    # Una sola huella para todo lo de la feria: el navegador nunca mezcla una página nueva con código viejo.
    h = hashlib.md5()
    for f in sorted(p for p in dst.rglob("*") if p.is_file()):
        h.update(f.name.encode() + f.read_bytes())
    v = h.hexdigest()[:10]
    for f in dst.glob("*.js"):
        js = re.sub(r"'\./([\w-]+\.js)'", lambda m: f"'./{m.group(1)}?v={v}'", f.read_text(encoding="utf-8"))
        f.write_text(js, encoding="utf-8", newline="")
    for page in ("casa", "robot", "pantalla"):   # pantalla: la del televisor del stand
        html = (FERIA / f"{page}.html").read_text(encoding="utf-8")
        html = re.sub(r'"\.\./feria/([\w/.-]+\.(?:js|css|webp|svg))"', lambda m: f'"../feria/{m.group(1)}?v={v}"', html)
        (OUT / page).mkdir()
        (OUT / page / "index.html").write_text(html, encoding="utf-8", newline="")
    info = app_info()
    (OUT / "app.json").write_text(json.dumps({k: info[k] for k in ("version", "arm64", "armeabi")}, ensure_ascii=False, indent=2),
                                  encoding="utf-8")
    return info


def git(*args, cwd=ROOT, check=True):
    return subprocess.run(["git", *args], cwd=cwd, check=check, capture_output=True, text=True)


def publish(manifest: dict):
    if not manifest["app"]["verified"]:
        sys.exit(f"No publico: la Release {manifest['app']['tag']} no tiene sus APK en GitHub (el botón de bajar la app fallaría).")
    versions = ", ".join(b["version"] for b in manifest["boards"]) + f" · feria con {manifest['app']['version']}"
    remote_has = git("ls-remote", "--heads", "origin", BRANCH).stdout.strip() != ""
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp) / "sitio"
        if remote_has:
            git("fetch", "origin", f"{BRANCH}:refs/remotes/origin/{BRANCH}")
            git("worktree", "add", "--detach", str(work), f"origin/{BRANCH}")
            git("checkout", "-B", BRANCH, cwd=work)
        else:
            git("worktree", "add", "--detach", str(work))
            git("checkout", "--orphan", BRANCH, cwd=work)
        try:
            # Reemplaza todo el sitio por lo recién armado.
            for item in work.iterdir():
                if item.name == ".git":
                    continue
                shutil.rmtree(item) if item.is_dir() else item.unlink()
            for item in OUT.iterdir():
                (shutil.copytree if item.is_dir() else shutil.copy2)(item, work / item.name)
            git("add", "-A", cwd=work)
            if git("diff", "--cached", "--quiet", cwd=work, check=False).returncode == 0:
                print("Sin cambios: la página publicada ya es esta.")
                return
            message = f"Instalador de placas: {versions}\n\nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
            git("commit", "-m", message, cwd=work)
            git("push", "origin", f"HEAD:{BRANCH}", cwd=work)
            print(f"Publicada en la rama {BRANCH}: {versions}")
        finally:
            git("worktree", "remove", "--force", str(work), check=False)
            git("branch", "-D", BRANCH, check=False)


def serve():
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(OUT))
    print("Abriendo http://localhost:8765/#prueba (Ctrl+C para cerrar)")
    http.server.ThreadingHTTPServer(("127.0.0.1", 8765), handler).serve_forever()


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--publicar", action="store_true")
    ap.add_argument("--servir", action="store_true")
    a = ap.parse_args()
    m = build()
    if a.publicar:
        publish(m)
    if a.servir:
        serve()
