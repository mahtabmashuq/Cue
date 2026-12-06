#!/usr/bin/env python3
"""Generates the app icon as an Icon Composer bundle (AppIcon.icon) for macOS 26 Liquid Glass.

Each concept is a single hero object made of flat vector layers. macOS renders the glass
itself (specular edges, translucency, refraction between stacked layers, the squircle mask,
the shadow) and derives the Dark, Clear and Tinted appearances. Xcode compiles the same
bundle into an .icns fallback for macOS 14 and 15.

Usage: python3 Scripts/make-icon.py <concept> <output AppIcon.icon dir>
Concepts: prism, aperture, echo
"""
import json
import math
import os
import sys

C = 512  # canvas centre; the icon canvas is 1024 x 1024 points


# ---------- geometry ----------

def tri_points(cx, cy, R, rot=0.0):
    """Equilateral triangle pointing right (rot 0), circumradius R."""
    return [(cx + R * math.cos(rot + k * 2 * math.pi / 3), cy + R * math.sin(rot + k * 2 * math.pi / 3)) for k in range(3)]


def rounded_poly_path(pts, r):
    """Closed polygon with every corner rounded by a tangent arc of radius r."""
    n = len(pts)
    segs = []
    for i, p in enumerate(pts):
        a, b = pts[i - 1], pts[(i + 1) % n]
        v1 = ((a[0] - p[0]), (a[1] - p[1])); v2 = ((b[0] - p[0]), (b[1] - p[1]))
        l1, l2 = math.hypot(*v1), math.hypot(*v2)
        cosang = (v1[0] * v2[0] + v1[1] * v2[1]) / (l1 * l2)
        ang = math.acos(max(-1, min(1, cosang)))
        d = min(r / math.tan(ang / 2), l1 / 2.05, l2 / 2.05)
        rr = d * math.tan(ang / 2)
        p1 = (p[0] + v1[0] / l1 * d, p[1] + v1[1] / l1 * d)
        p2 = (p[0] + v2[0] / l2 * d, p[1] + v2[1] / l2 * d)
        cross = v1[0] * v2[1] - v1[1] * v2[0]
        segs.append((p1, p2, rr, 0 if cross > 0 else 1))
    path = f"M {segs[0][1][0]:.2f} {segs[0][1][1]:.2f} "
    for i in range(1, n + 1):
        p1, p2, rr, sweep = segs[i % n]
        path += f"L {p1[0]:.2f} {p1[1]:.2f} A {rr:.2f} {rr:.2f} 0 0 {sweep} {p2[0]:.2f} {p2[1]:.2f} "
    return path + "Z"


def play(cx, cy, R, corner):
    return rounded_poly_path(tri_points(cx, cy, R), corner)


def svg(paths, evenodd=False):
    rule = ' fill-rule="evenodd"' if evenodd else ''
    body = "".join(f'<path d="{d}" fill="#000"{rule}/>' for d in paths)
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">{body}</svg>\n'


# ---------- fills ----------

def p3(r, g, b, a=1.0):
    return f"display-p3:{r:.5f},{g:.5f},{b:.5f},{a:.5f}"


def grad(top, bottom, angle_deg=90):
    """Linear gradient; 90 degrees runs top to bottom."""
    t = math.radians(angle_deg)
    dx, dy = math.cos(t) / 2, math.sin(t) / 2
    return {"linear-gradient": [top, bottom],
            "orientation": {"start": {"x": 0.5 - dx, "y": 0.5 - dy}, "stop": {"x": 0.5 + dx, "y": 0.5 + dy}}}


WHITE = grad("gray:1.00000,1.00000", "gray:0.90000,1.00000")
NIGHT = grad(p3(0.13, 0.12, 0.30), p3(0.02, 0.02, 0.08))


# ---------- concepts ----------
# Each returns (background fill, groups front-to-back). A group: (name, [(svg, fill)], translucency, shadow).

def prism():
    # Three play triangles stacked in depth, decreasing in size and shifting toward the tip,
    # so each glass layer refracts the one behind it.
    cy = C
    back = play(468, cy, 400, 70)
    mid = play(512, cy, 300, 54)
    front = play(552, cy, 196, 38)
    return NIGHT, [
        ("front", [(svg([front]), WHITE)], 0.0, 0.6),
        ("middle", [(svg([mid]), grad(p3(1.00, 0.45, 0.62), p3(0.62, 0.22, 0.95)))], 0.35, 0.45),
        ("back", [(svg([back]), grad(p3(1.00, 0.74, 0.20), p3(1.00, 0.36, 0.10)))], 0.25, 0.35),
    ]


def aperture():
    # A six-blade camera iris with a circular outline, opening onto a white play triangle.
    # Neighbouring blades share their straight seams exactly; the outer edge of each blade is
    # an arc of the same circle, so together they form a perfect disc. The glass specular
    # highlights then draw the seams, like a real lens iris.
    n, Ro, Ri, twist = 6, 360, 196, math.radians(50)
    def pt(r, a):
        return (C + r * math.cos(a), C + r * math.sin(a))
    blades = []
    for i in range(n):
        a0 = i * 2 * math.pi / n - math.pi / 2
        a1 = a0 + 2 * math.pi / n
        q0, q1 = pt(Ri, a0), pt(Ri, a1)
        q2, q3 = pt(Ro, a1 + twist), pt(Ro, a0 + twist)
        blades.append(f"M {q0[0]:.2f} {q0[1]:.2f} L {q1[0]:.2f} {q1[1]:.2f} L {q2[0]:.2f} {q2[1]:.2f} "
                      f"A {Ro} {Ro} 0 0 0 {q3[0]:.2f} {q3[1]:.2f} Z")
    light = grad(p3(1.00, 0.76, 0.24), p3(1.00, 0.46, 0.10), 60)
    dark = grad(p3(1.00, 0.52, 0.14), p3(0.90, 0.26, 0.10), 60)
    blade_layers = [(svg([b]), light if i % 2 == 0 else dark) for i, b in enumerate(blades)]
    return NIGHT, [
        ("play", [(svg([play(C + 16, C, 132, 24)]), WHITE)], 0.0, 0.6),
        ("iris", blade_layers, 0.1, 0.45),
    ]


# Lens magnification of the far slab where it is seen through the near slab's glass.
# 1.0 turns the effect off; overridable from the environment to compare renders.
LENS = float(os.environ.get("ECHO_LENS", "1.22"))


def echo():
    # A solid glass play with two larger glass echoes trailing behind it: the trail grows
    # toward the viewer, which gives the icon its depth. Each echo is a "glass slab" outline,
    # thick on its back edge and thin on its slanted edges, so the Liquid Glass renderer has
    # real edges to catch light on.
    # Alignment rules (the original look, made consistent):
    #  - Sizes grow by one constant ratio per step back (k).
    #  - Stroke and corner radius scale with each triangle's size, so all three share proportions.
    #  - The three tips are evenly spaced, giving the trail a steady rhythm.
    #  - The whole group (back echo's left edge to the play's tip) is centred on the canvas.
    # Refraction: Apple's app-icon renderer does not bend one layer through another (its
    # "refractivity" keys are legacy and have no visible effect), so the lens is drawn into the
    # far slab: where it lies under the near slab's glass it is magnified about the centre line,
    # which shifts its edges like a curved glass bar would. macOS adds translucency on top.
    k, tip_step = 1.18, 80
    R = [250, 250 * k, 250 * k * k]            # play, near echo, far echo
    span = tip_step * 2 + R[2] * 1.5           # far echo's left edge to the play's tip
    tip = C + span / 2
    centres = [tip - i * tip_step - R[i] for i in range(3)]

    def slab_path(cx, r):
        w, corner = 0.187 * r, 0.19 * r
        return play(cx, C, r, corner) + " " + play(cx + w * 0.5, C, r - w, max(corner - w * 0.6, 8))

    near, far = slab_path(centres[1], R[1]), slab_path(centres[2], R[2])

    def far_through_lens():
        if LENS == 1.0:
            return svg([far], evenodd=True)
        lens = (f'<clipPath id="lens"><path d="{near}" clip-rule="evenodd"/></clipPath>'
                f'<clipPath id="clear"><path d="M0 0H1024V1024H0Z {near}" clip-rule="evenodd"/></clipPath>')
        magnified = f"translate(0 {C}) scale(1 {LENS}) translate(0 {-C})"
        body = (f'<defs>{lens}</defs>'
                f'<path d="{far}" fill="#000" fill-rule="evenodd" clip-path="url(#clear)"/>'
                f'<g clip-path="url(#lens)"><path d="{far}" fill="#000" fill-rule="evenodd" transform="{magnified}"/></g>')
        return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">{body}</svg>\n'

    return grad(p3(1.00, 0.62, 0.16), p3(0.92, 0.28, 0.10)), [
        ("play", [(svg([play(centres[0], C, R[0], 0.19 * R[0])]), WHITE)], 0.0, 0.6),
        ("echo1", [(svg([near], evenodd=True), grad("gray:1.00000,0.85000", "gray:1.00000,0.65000"))], 0.45, 0.3),
        ("echo2", [(far_through_lens(), grad("gray:1.00000,0.55000", "gray:1.00000,0.35000"))], 0.6, 0.0),
    ]


CONCEPTS = {"prism": prism, "aperture": aperture, "echo": echo}


def build_group(name, layers, translucency, shadow, out, refraction=None):
    """refraction: (strength, depth) to make this group's glass bend what is behind it."""
    built = []
    for i, (svg_text, fill) in enumerate(layers):
        fname = f"{name}-{i}.svg" if len(layers) > 1 else f"{name}.svg"
        with open(os.path.join(out, "Assets", fname), "w") as f:
            f.write(svg_text)
        built.append({"name": fname[:-4], "image-name": fname, "glass": True, "hidden": False,
                      "blend-mode": "normal", "fill": fill, "opacity": 1,
                      "position": {"scale": 1, "translation-in-points": [0, 0]}})
    return {"name": name, "blend-mode": "normal", "blur-material": 0.5, "hidden": False,
            "lighting": "individual", "specular": True,
            "shadow": {"kind": "neutral" if shadow > 0 else "none", "opacity": max(shadow, 0.01)},
            "translucency": {"enabled": translucency > 0, "value": translucency},
            "refractivity": ({"enabled": True, "strength": refraction[0], "depth": refraction[1]}
                             if refraction else {"enabled": False, "strength": 0, "depth": 0.5}),
            "position": {"scale": 1, "translation-in-points": [0, 0]},
            "layers": built}


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in CONCEPTS:
        sys.exit(__doc__)
    out = sys.argv[2]
    os.makedirs(os.path.join(out, "Assets"), exist_ok=True)
    background, groups = CONCEPTS[sys.argv[1]]()
    icon = {
        "color-space-for-untagged-svg-colors": "display-p3",
        "fill-specializations": [{"value": background}, {"appearance": "dark", "value": "automatic"}],
        "groups": [build_group(*g[:4], out, *g[4:]) for g in groups],
        "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
    }
    with open(os.path.join(out, "icon.json"), "w") as f:
        json.dump(icon, f, indent=2)
    print(f"Wrote {out} ({sys.argv[1]})")


if __name__ == "__main__":
    main()
