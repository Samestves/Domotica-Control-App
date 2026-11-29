"""Los QR de la feria: uno para la casa y otro para el robot, que abren sus páginas (tool/publicar_instalador.py).

    python tool/qr_feria.py

Deja en entregas/feria-qr/:
  QR-feria.pdf           los dos carteles para imprimir (A4, uno por hoja)
  cartel-casa.png ...    cada cartel como imagen (para mandarlo por WhatsApp o mostrarlo en una pantalla)
  QR-casa.png ...        solo el código, grande, para pegarlo donde quieran

Antes de guardar nada, lee cada QR de vuelta (formato, máscara, bloques y corrección de errores) y comprueba que dice
exactamente su dirección: si algo no cuadra, se detiene.
"""
import html
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image
from reportlab.graphics.barcode import qrencoder

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "entregas" / "feria-qr"
SITE = "https://samestves.github.io/Domotica-Control-App"
BOARDS = {
    "casa": {"url": f"{SITE}/casa/", "title": "Casa domótica",
             "lead": "Mírala funcionar, manéjala desde tu teléfono y baja la app."},
    "robot": {"url": f"{SITE}/robot/", "title": "Auto Robot",
              "lead": "Hazlo escribir tu nombre, manéjalo y baja la app."},
}
EDGE = [Path(r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"),
        Path(r"C:\Program Files\Google\Chrome\Application\chrome.exe")]


# ------------------------------------------------------------------ Hacer el QR

def make_qr(text: str) -> list[list[bool]]:
    """La matriz del QR (True = oscuro), con corrección de errores Q: se lee aunque se tape o se ensucie un 25 %."""
    qr = qrencoder.QRCode(None, qrencoder.QRErrorCorrectLevel.Q)
    qr.addData(text)
    qr.make()
    n = qr.getModuleCount()
    return [[bool(qr.isDark(r, c)) for c in range(n)] for r in range(n)]


# ------------------------------------------------------------------ Leerlo de vuelta (independiente del que lo hizo)

ECC_PER_BLOCK = {"L": [-1, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18], "M": [-1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26],
                 "Q": [-1, 13, 22, 18, 26, 18, 24, 18, 22, 20, 24], "H": [-1, 17, 28, 22, 16, 22, 28, 26, 26, 24, 28]}
NUM_BLOCKS = {"L": [-1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4], "M": [-1, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5],
              "Q": [-1, 1, 1, 2, 2, 4, 4, 6, 6, 8, 8], "H": [-1, 1, 1, 2, 4, 4, 4, 5, 6, 8, 8]}
FORMAT_ECL = {1: "L", 0: "M", 3: "Q", 2: "H"}
MASKS = [lambda x, y: (x + y) % 2 == 0, lambda x, y: y % 2 == 0, lambda x, y: x % 3 == 0,
         lambda x, y: (x + y) % 3 == 0, lambda x, y: (x // 3 + y // 2) % 2 == 0,
         lambda x, y: x * y % 2 + x * y % 3 == 0, lambda x, y: (x * y % 2 + x * y % 3) % 2 == 0,
         lambda x, y: ((x + y) % 2 + x * y % 3) % 2 == 0]


def gf_mul(x: int, y: int) -> int:
    z = 0
    for i in reversed(range(8)):
        z = (z << 1) ^ ((z >> 7) * 0x11D)
        z ^= ((y >> i) & 1) * x
    return z


def rs_ecc(data: list[int], degree: int) -> list[int]:
    div = [0] * (degree - 1) + [1]
    root = 1
    for _ in range(degree):
        for j in range(degree):
            div[j] = gf_mul(div[j], root)
            if j + 1 < degree:
                div[j] ^= div[j + 1]
        root = gf_mul(root, 2)
    rem = [0] * degree
    for b in data:
        factor = b ^ rem.pop(0)
        rem.append(0)
        for i, coef in enumerate(div):
            rem[i] ^= gf_mul(coef, factor)
    return rem


def read_qr(m: list[list[bool]]) -> str:
    """Lee el texto de la matriz como lo haría un teléfono (sin corregir errores: tiene que estar perfecto)."""
    size = len(m)
    ver = (size - 17) // 4
    if size != 17 + 4 * ver or not 1 <= ver <= 10:
        raise ValueError(f"tamaño raro: {size}")
    dark = lambda x, y: m[y][x]
    # Formato: las dos copias tienen que decir lo mismo y ser un código válido.
    a = [dark(8, i) for i in range(6)] + [dark(8, 7), dark(8, 8), dark(7, 8)] + [dark(14 - i, 8) for i in range(9, 15)]
    b = [dark(size - 1 - i, 8) for i in range(8)] + [dark(8, size - 15 + i) for i in range(8, 15)]
    if a != b:
        raise ValueError("las dos copias del formato no coinciden")
    bits = sum(int(v) << i for i, v in enumerate(a)) ^ 0x5412
    data5 = bits >> 10
    rem = data5
    for _ in range(10):
        rem = (rem << 1) ^ ((rem >> 9) * 0x537)
    if (data5 << 10 | rem) != bits:
        raise ValueError("el formato no es un código válido")
    ecl, mask = FORMAT_ECL[data5 >> 3], data5 & 7
    if not dark(8, size - 8):
        raise ValueError("falta el punto oscuro fijo")
    # Qué módulos son de función (no llevan datos).
    func = [[False] * size for _ in range(size)]
    def box(x0, y0, w, h):
        for y in range(max(0, y0), min(size, y0 + h)):
            for x in range(max(0, x0), min(size, x0 + w)):
                func[y][x] = True
    for x0, y0 in ((-1, -1), (size - 8, -1), (-1, size - 8)):
        box(x0, y0, 9, 9)                      # buscadores con su borde
    box(6, 0, 1, size); box(0, 6, size, 1)    # líneas de tiempo
    box(0, 8, 9, 1); box(8, 0, 1, 9)          # formato
    box(size - 8, 8, 8, 1); box(8, size - 8, 1, 8)
    if ver >= 2:
        num = ver // 7 + 2
        step = (ver * 4 + num * 2 + 1) // (num * 2 - 2) * 2
        pos = [6] + list(range(size - 7, 6, -step))[: num - 1][::-1]
        for i, px in enumerate(pos):
            for j, py in enumerate(pos):
                if (i, j) in ((0, 0), (0, num - 1), (num - 1, 0)):
                    continue
                box(px - 2, py - 2, 5, 5)
    # Los buscadores y las líneas de tiempo tienen que estar bien dibujados.
    for cx, cy in ((3, 3), (size - 4, 3), (3, size - 4)):
        for dy in range(-3, 4):
            for dx in range(-3, 4):
                want = max(abs(dx), abs(dy)) != 2
                if dark(cx + dx, cy + dy) != want:
                    raise ValueError("un buscador está mal dibujado")
    for i in range(8, size - 8):
        if dark(i, 6) != (i % 2 == 0) or dark(6, i) != (i % 2 == 0):
            raise ValueError("una línea de tiempo está mal")
    # Los datos, en zigzag desde abajo a la derecha, sin la máscara.
    raw = []
    right = size - 1
    while right >= 1:
        if right == 6:
            right = 5
        for vert in range(size):
            for j in range(2):
                x = right - j
                y = size - 1 - vert if ((right + 1) & 2) == 0 else vert
                if not func[y][x]:
                    raw.append(dark(x, y) ^ MASKS[mask](x, y))
        right -= 2
    total = len(raw) // 8
    cw = [sum(int(raw[i * 8 + k]) << (7 - k) for k in range(8)) for i in range(total)]
    # Separar los bloques y comprobar la corrección de errores de cada uno.
    nb, ecc = NUM_BLOCKS[ecl][ver], ECC_PER_BLOCK[ecl][ver]
    short_len = total // nb
    n_short = nb - total % nb
    lens = [short_len - ecc + (0 if k < n_short else 1) for k in range(nb)]
    blocks = [[] for _ in range(nb)]
    it = iter(cw)
    for i in range(max(lens)):
        for k in range(nb):
            if i < lens[k]:
                blocks[k].append(next(it))
    eccs = [[] for _ in range(nb)]               # la corrección también va intercalada, un byte de cada bloque
    for _ in range(ecc):
        for k in range(nb):
            eccs[k].append(next(it))
    for blk, e in zip(blocks, eccs):
        if rs_ecc(blk, ecc) != e:
            raise ValueError("la corrección de errores no cuadra")
    data = [b for blk in blocks for b in blk]
    bitstr = "".join(f"{b:08b}" for b in data)
    if bitstr[:4] != "0100":
        raise ValueError("no está en modo de bytes")
    n = int(bitstr[4:12], 2)
    return bytes(int(bitstr[12 + 8 * i: 20 + 8 * i], 2) for i in range(n)).decode("utf-8")


# ------------------------------------------------------------------ Dibujar

def qr_svg(m, quiet=4) -> str:
    n = len(m) + 2 * quiet
    path = "".join(f"M{x + quiet} {y + quiet}h1v1h-1z" for y, row in enumerate(m) for x, d in enumerate(row) if d)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {n} {n}" shape-rendering="crispEdges">'
            f'<rect width="{n}" height="{n}" fill="#fff"/><path d="{path}" fill="#000"/></svg>')


def qr_png(m, path: Path, px=24, quiet=4):
    n = len(m) + 2 * quiet
    img = Image.new("1", (n, n), 1)
    for y, row in enumerate(m):
        for x, d in enumerate(row):
            if d:
                img.putpixel((x + quiet, y + quiet), 0)
    img.resize((n * px, n * px), Image.NEAREST).save(path)


HOUSE = ('<svg viewBox="0 0 120 96" class="art"><path d="M8 46 60 8l52 38" fill="none" stroke="#0A0B0D" stroke-width="3.5" '
         'stroke-linejoin="round" stroke-linecap="round"/><path d="M20 38v52h80V38" fill="none" stroke="#0A0B0D" stroke-width="3.5" '
         'stroke-linejoin="round"/><path d="M20 64h80M60 38v26" stroke="#0A0B0D" stroke-width="2"/>'
         '<circle cx="40" cy="49" r="5" fill="#F5B841"/><path d="M33 44h14l-3-6h-8z" fill="#0A0B0D"/>'
         '<rect x="70" y="44" width="18" height="14" fill="#DDEFF7" stroke="#0A0B0D" stroke-width="2"/>'
         '<rect x="52" y="70" width="16" height="20" fill="#fff" stroke="#0A0B0D" stroke-width="2.5"/></svg>')
EYES = ('<svg viewBox="0 0 150 64" class="art"><rect x="2" y="2" width="68" height="44" rx="9" fill="#0A0B0D"/>'
        '<rect x="80" y="2" width="68" height="44" rx="9" fill="#0A0B0D"/><rect x="21" y="10" width="30" height="28" rx="9" fill="#8FDFFF"/>'
        '<rect x="99" y="10" width="30" height="28" rx="9" fill="#8FDFFF"/><rect x="30" y="54" width="90" height="8" rx="4" fill="#0A0B0D"/></svg>')


def poster(key: str, svg: str) -> str:
    b = BOARDS[key]
    short = b["url"].replace("https://", "").rstrip("/")
    return f'''<section class="page">
  <div class="top"><span class="brand">Control Domótica</span><span class="tag">En la feria</span></div>
  {HOUSE if key == "casa" else EYES}
  <h1>{html.escape(b["title"])}</h1>
  <p class="lead">{html.escape(b["lead"])}</p>
  <div class="qr">{svg}</div>
  <p class="how"><b>Escanéame</b> con la cámara del teléfono</p>
  <p class="url">{html.escape(short)}</p>
</section>'''


def page_html(pages: list[str], fonts: Path) -> str:
    return f'''<!DOCTYPE html><html lang="es"><head><meta charset="utf-8"><style>
@font-face {{ font-family: DDIN; src: url("{(fonts / 'D-DIN.otf').as_uri()}"); font-weight: 400; }}
@font-face {{ font-family: DDIN; src: url("{(fonts / 'D-DIN-Bold.otf').as_uri()}"); font-weight: 700; }}
@page {{ size: A4; margin: 0; }}
* {{ box-sizing: border-box; }}
html, body {{ margin: 0; background: #fff; color: #0A0B0D; font-family: DDIN, sans-serif; -webkit-print-color-adjust: exact; print-color-adjust: exact; }}
.page {{ width: 210mm; height: 297mm; padding: 16mm 18mm 14mm; display: flex; flex-direction: column; align-items: center; text-align: center; page-break-after: always; break-after: page; }}
.page:last-child {{ page-break-after: auto; break-after: auto; }}
.top {{ width: 100%; display: flex; justify-content: space-between; align-items: center; }}
.brand {{ font-weight: 700; font-size: 13pt; letter-spacing: 3.5pt; text-transform: uppercase; }}
.tag {{ font-weight: 700; font-size: 10pt; letter-spacing: 2.5pt; text-transform: uppercase; border: 1.5pt solid #0A0B0D; border-radius: 99pt; padding: 5pt 12pt 4pt; }}
.art {{ width: 44mm; height: auto; margin: 12mm 0 4mm; }}
h1 {{ font-weight: 700; font-size: 48pt; line-height: 1; margin: 0; letter-spacing: .5pt; }}
.lead {{ font-size: 17pt; line-height: 1.3; color: #3A3D44; margin: 5mm 0 0; max-width: 150mm; }}
.qr {{ margin-top: 9mm; padding: 4mm; border: 2.2pt solid #0A0B0D; border-radius: 9mm; }}
.qr svg {{ display: block; width: 112mm; height: 112mm; }}
.how {{ font-size: 18pt; margin: 7mm 0 0; }}
.how b {{ font-weight: 700; letter-spacing: 2pt; text-transform: uppercase; }}
.url {{ margin: auto 0 0; font-size: 11pt; color: #5F646C; letter-spacing: .3pt; }}
</style></head><body>{"".join(pages)}</body></html>'''


def browser() -> Path:
    for p in EDGE:
        if p.exists():
            return p
    sys.exit("No encontré Edge ni Chrome para hacer el PDF")


def run(args: list[str]):
    subprocess.run(args, check=True, capture_output=True, timeout=120)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    fonts = ROOT / "assets" / "fonts"
    exe = browser()
    pages = {}
    for key, b in BOARDS.items():
        m = make_qr(b["url"])
        got = read_qr(m)
        if got != b["url"]:
            sys.exit(f"El QR de {key} dice «{got}» y no «{b['url']}»")
        print(f"{key}: QR de {len(m)}×{len(m)} leído de vuelta: {got}")
        qr_png(m, OUT / f"QR-{key}.png")
        pages[key] = poster(key, qr_svg(m))
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        flags = ["--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check", "--hide-scrollbars",
                 f"--user-data-dir={tmp / 'perfil'}"]
        both = tmp / "carteles.html"
        both.write_text(page_html(list(pages.values()), fonts), encoding="utf-8")
        run([str(exe), *flags, "--no-pdf-header-footer", f"--print-to-pdf={OUT / 'QR-feria.pdf'}", both.as_uri()])
        for key, p in pages.items():
            one = tmp / f"cartel-{key}.html"
            one.write_text(page_html([p], fonts), encoding="utf-8")
            png = tmp / f"cartel-{key}.png"
            # A4 a 96 ppp (794 × 1123) con el doble de puntos: 1588 × 2246.
            run([str(exe), *flags, "--force-device-scale-factor=2", "--window-size=794,1123", f"--screenshot={png}", one.as_uri()])
            shutil.copy2(png, OUT / f"cartel-{key}.png")
    print(f"Listo en {OUT}")


if __name__ == "__main__":
    main()
