"""Genera la capa del icono de ADHESIVAS: un post-it amarillo realista (Pillow)."""
import math, random, sys
from PIL import Image, ImageDraw, ImageFilter, ImageChops

S = 2048            # trabajamos a 2x y reducimos para suavizar
OUT = sys.argv[1] if len(sys.argv) > 1 else "postit.png"
random.seed(7)

def lerp(a, b, t): return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(len(a)))

side = int(S * 0.66)
x0 = (S - side) // 2
y0 = (S - side) // 2 - int(S * 0.01)
curl = int(side * 0.16)

# Contorno del papel (coordenadas locales), con la esquina inferior derecha doblada
def bez(p0, p1, p2, p3, n=40):
    pts = []
    for i in range(n + 1):
        t = i / n
        a = (1-t)**3; b = 3*(1-t)**2*t; c = 3*(1-t)*t**2; d = t**3
        pts.append((a*p0[0]+b*p1[0]+c*p2[0]+d*p3[0], a*p0[1]+b*p1[1]+c*p2[1]+d*p3[1]))
    return pts

R, B = side, side
edge = bez((R, B - curl), (R - curl*0.30, B - curl*0.55), (R - curl*0.55, B - curl*0.25), (R - curl, B))
paper_poly = [(0, 0), (R, 0)] + edge + [(4, B + 6)]
flap_poly = edge + bez((R - curl, B), (R - curl*0.95, B - curl*0.75), (R - curl*0.55, B - curl*1.05), (R, B - curl))[1:]

def to_canvas(poly): return [(x0 + x, y0 + y) for x, y in poly]

# Máscara del papel
mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(mask).polygon(to_canvas(paper_poly), fill=255)

# Relleno: degradado amarillo canario con luz arriba-izquierda
top = (255, 246, 150); mid = (255, 238, 112); bot = (246, 222, 88)
fill = Image.new("RGB", (S, S))
px = fill.load()
for y in range(y0 - 10, y0 + side + 20):
    for x in range(x0 - 10, x0 + side + 20, 1):
        t = ((x - x0) * 0.35 + (y - y0)) / (side * 1.35)
        t = max(0, min(1, t))
        c = lerp(top, mid, t / 0.5) if t < 0.5 else lerp(mid, bot, (t - 0.5) / 0.5)
        px[x, y] = c
# Franja adhesiva
strip = Image.new("L", (S, S), 0)
sd = ImageDraw.Draw(strip)
sh = int(side * 0.16)
for i in range(sh):
    sd.line([(x0, y0 + i), (x0 + side, y0 + i)], fill=int(34 * (1 - i / sh)))
fill = Image.composite(Image.new("RGB", (S, S), (190, 160, 40)), fill, strip)
# Grano
noise = Image.effect_noise((S, S), 22).convert("L")
fill = ImageChops.add(fill, Image.merge("RGB", [noise.point(lambda v: v // 22)] * 3), scale=1.0, offset=-5)
# Sombreado de la parte levantada (abajo a la derecha)
lift = Image.new("L", (S, S), 0)
ld = ImageDraw.Draw(lift)
for i in range(60):
    a = int(40 * (i / 60) ** 2)
    ld.line([(x0 + side * 0.45 + i * side * 0.009, y0 + side), (x0 + side, y0 + side * 0.45 + i * side * 0.009)], fill=a, width=int(side*0.012)+2)
lift = lift.filter(ImageFilter.GaussianBlur(30))
fill = Image.composite(Image.new("RGB", (S, S), (150, 120, 20)), fill, lift)

# Garabatos de escritura a mano
ink = Image.new("L", (S, S), 0)
idraw = ImageDraw.Draw(ink)
lines = [0.36, 0.50, 0.64]
lens = [0.70, 0.58, 0.40]
for ly, ln in zip(lines, lens):
    yb = y0 + side * ly
    xs = x0 + side * 0.14
    xe = xs + side * ln
    x = xs
    while x < xe:
        wl = side * random.uniform(0.07, 0.17)          # una "palabra"
        we = min(x + wl, xe)
        pts = []
        ph = random.random() * 6
        xx = x
        while xx < we:
            k = (xx - x) / (side * 0.012)
            amp = side * (0.010 + 0.012 * abs(math.sin(k * 0.37 + ph)))
            yy = yb + math.sin(k * 1.0 + ph) * amp - (amp * 0.8 if math.sin(k * 0.23 + ph) > 0.85 else 0)
            pts.append((xx, yy))
            xx += 2
        if len(pts) > 1:
            idraw.line(pts, fill=255, width=int(side * 0.010), joint="curve")
        x = we + side * random.uniform(0.025, 0.04)
ink = ink.filter(ImageFilter.GaussianBlur(1.6))
fill = Image.composite(Image.new("RGB", (S, S), (52, 58, 92)), fill, ink.point(lambda v: int(v * 0.85)))

paper = Image.new("RGBA", (S, S), (0, 0, 0, 0))
paper.paste(fill, (0, 0), mask)

# Sombras
def shadow(blur, off, alpha):
    m = mask.filter(ImageFilter.GaussianBlur(blur))
    m = ImageChops.offset(m, off[0], off[1]).point(lambda v: int(v * alpha))
    s = Image.new("RGBA", (S, S), (40, 30, 10, 0)); s.putalpha(m); return s
canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
# sombra más larga abajo (papel despegado) y de contacto
canvas = Image.alpha_composite(canvas, shadow(46, (8, 46), 0.50))
canvas = Image.alpha_composite(canvas, shadow(6, (0, 6), 0.35))
canvas = Image.alpha_composite(canvas, paper)

# Esquina doblada
flap_mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(flap_mask).polygon(to_canvas(flap_poly), fill=255)
fsh = flap_mask.filter(ImageFilter.GaussianBlur(14))
fsh = ImageChops.offset(fsh, -10, -8).point(lambda v: int(v * 0.45))
s = Image.new("RGBA", (S, S), (60, 45, 0, 0)); s.putalpha(fsh)
canvas = Image.alpha_composite(canvas, s)
fg = Image.new("RGB", (S, S))
fpx = fg.load()
fx0, fy0 = x0 + side - curl, y0 + side - curl
for y in range(fy0 - 5, y0 + side + 5):
    for x in range(fx0 - 5, x0 + side + 5):
        t = max(0, min(1, ((x - fx0) + (y - fy0)) / (2 * curl)))
        fpx[x, y] = lerp((255, 250, 205), (214, 186, 70), t)
flap = Image.new("RGBA", (S, S), (0, 0, 0, 0)); flap.paste(fg, (0, 0), flap_mask)
canvas = Image.alpha_composite(canvas, flap)

# Leve giro para que parezca pegado a mano
canvas = canvas.rotate(4, resample=Image.BICUBIC, center=(S / 2, S / 2))
canvas = canvas.resize((1024, 1024), Image.LANCZOS)
canvas.save(OUT)
print("ok", OUT)
