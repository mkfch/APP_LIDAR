"""Valida los archivos de Tests/ExportSmokeTest con lectores independientes.

Uso: python3 Tests/validate_exports.py <carpeta>
Requiere: pip install numpy laspy pye57 plyfile pygltflib usd-core
"""
import json
import sys
from pathlib import Path

import numpy as np

d = Path(sys.argv[1] if len(sys.argv) > 1 else "export-test")
ref = json.loads((d / "reference.json").read_text())
center = np.array(ref["center_zup"])
failures = []


def check(name, cond, detail=""):
    print(("OK   " if cond else "FAIL ") + name + (f"  ({detail})" if detail else ""))
    if not cond:
        failures.append(name)


def check_cloud(fmt, xyz, rgb, rgb_scale=1.0):
    n = len(xyz)
    check(f"{fmt}: número de puntos", n == ref["points"], f"{n} vs {ref['points']}")
    r = np.linalg.norm(xyz - center, axis=1)
    check(f"{fmt}: puntos sobre la esfera (Z arriba)", np.abs(r - 1).max() < 2e-3,
          f"error máx {np.abs(r - 1).max():.5f} m")
    # El color codifica la dirección en coordenadas ARKit: R=x, G=y(arriba), B=z
    dirs = (xyz - center) / r[:, None]
    ark = np.stack([dirs[:, 0], dirs[:, 2], -dirs[:, 1]], axis=1)
    expected = (ark + 1) * 127.5
    err = np.abs(rgb / rgb_scale - expected).max()
    check(f"{fmt}: color correcto", err < 2.5, f"error máx {err:.2f}")


# LAS
import laspy
las = laspy.read(d / "prueba.las")
las_xyz = np.stack([las.x, las.y, las.z], 1)
check_cloud("LAS", las_xyz,
            np.stack([las.red, las.green, las.blue], 1).astype(float), 257.0)

# Origen: suelo (percentil 1 de la altura) en 0 y centro en planta en (0, 0).
# Se comprueba con los datos del archivo, sin usar el desplazamiento del exportador.
floor = np.percentile(las_xyz[:, 2], 1)
check("Origen: suelo en z = 0", abs(floor) < 0.005, f"percentil 1 de z = {floor:.4f} m")
mid = (las_xyz[:, :2].min(0) + las_xyz[:, :2].max(0)) / 2
check("Origen: centrado en planta", np.abs(mid).max() < 0.005, f"centro XY {mid.round(4)}")
# Esfera de radio 1: su centro debe quedar ~1 m sobre el suelo (no en la z original de ARKit)
check("Origen: esfera apoyada en el suelo", 0.9 < center[2] < 1.0, f"centro z = {center[2]:.3f}")
check("LAS: versión 1.2 formato 2",
      str(las.header.version) == "1.2" and las.header.point_format.id == 2)

# E57
import pye57
e = pye57.E57(str(d / "prueba.e57"))
check("E57: un escaneo", e.scan_count == 1)
s = e.read_scan_raw(0)
check_cloud("E57", np.stack([s["cartesianX"], s["cartesianY"], s["cartesianZ"]], 1),
            np.stack([s["colorRed"], s["colorGreen"], s["colorBlue"]], 1).astype(float))

# PLY
from plyfile import PlyData
v = PlyData.read(str(d / "prueba.ply"))["vertex"]
check_cloud("PLY", np.stack([v["x"], v["y"], v["z"]], 1).astype(float),
            np.stack([v["red"], v["green"], v["blue"]], 1).astype(float))

# XYZ
a = np.loadtxt(d / "prueba.xyz")
check_cloud("XYZ", a[:, :3], a[:, 3:6])

# OBJ (malla Z arriba con color por vértice)
verts, cols, faces, norms, fnorms = [], [], [], [], []
for line in (d / "prueba_malla.obj").read_text().splitlines():
    p = line.split()
    if not p:
        continue
    if p[0] == "v":
        verts.append([float(x) for x in p[1:4]])
        cols.append([float(x) for x in p[4:7]])
    elif p[0] == "vn":
        norms.append([float(x) for x in p[1:4]])
    elif p[0] == "f":
        faces.append([int(x.split("/")[0]) for x in p[1:4]])
        fnorms.append([int(x.split("/")[-1]) for x in p[1:4]])
verts, cols, faces = np.array(verts), np.array(cols), np.array(faces)
norms, fnorms = np.array(norms), np.array(fnorms)
check("OBJ: vértices", len(verts) == ref["vertices"], f"{len(verts)}")
check("OBJ: caras", len(faces) == ref["triangles"], f"{len(faces)}")
check("OBJ: índices válidos", faces.min() == 1 and faces.max() == len(verts))
check("OBJ: normales", len(norms) == len(verts) and np.array_equal(faces, fnorms), f"{len(norms)} vn")
check("OBJ: normales hacia fuera (Z arriba)",
      np.abs(norms - (verts - center)).max() < 2e-3)
check("OBJ: vértices sobre la esfera",
      np.abs(np.linalg.norm(verts - center, axis=1) - 1).max() < 1e-3)
dirs = (verts - center)
ark = np.stack([dirs[:, 0], dirs[:, 2], -dirs[:, 1]], axis=1)
err = np.abs(cols * 255 - (ark + 1) * 127.5)
check("OBJ: malla coloreada desde la nube", np.percentile(err, 95) < 12,
      f"p95 error {np.percentile(err, 95):.1f}, coloreados {ref['colored_vertices']}/{ref['vertices']}")

# GLB (Y arriba según glTF)
import pygltflib
g = pygltflib.GLTF2().load(str(d / "prueba_malla.glb"))
blob = g.binary_blob()
prim = g.meshes[0].primitives[0]


def accessor(i, dtype, comps):
    acc = g.accessors[i]
    bv = g.bufferViews[acc.bufferView]
    start = (bv.byteOffset or 0) + (acc.byteOffset or 0)
    arr = np.frombuffer(blob, dtype=dtype, count=acc.count * comps, offset=start)
    return acc, arr.reshape(acc.count, comps) if comps > 1 else arr


pa, pos = accessor(prim.attributes.POSITION, "<f4", 3)
ca, col = accessor(prim.attributes.COLOR_0, "<u2", 4)
check("GLB: tiene NORMAL", prim.attributes.NORMAL is not None)
na, nrm = accessor(prim.attributes.NORMAL, "<f4", 3)
ia, idx = accessor(prim.indices, "<u4", 1)
c_yup = np.array([center[0], center[2], -center[1]])
check("GLB: vértices", pa.count == ref["vertices"])
check("GLB: triángulos", ia.count == ref["triangles"] * 3)
check("GLB: índices válidos", idx.max() < pa.count)
check("GLB: geometría (Y arriba)", np.abs(np.linalg.norm(pos - c_yup, axis=1) - 1).max() < 1e-3)
check("GLB: min/max del accessor",
      np.allclose(pa.min, pos.min(0), atol=1e-5) and np.allclose(pa.max, pos.max(0), atol=1e-5))
check("GLB: normales unitarias", na.count == pa.count
      and np.abs(np.linalg.norm(nrm, axis=1) - 1).max() < 1e-4)
check("GLB: normales hacia fuera (Y arriba)", np.abs(nrm - (pos - c_yup)).max() < 1e-3)
check("GLB: color normalizado", ca.normalized and col[:, 3].min() == 65535)
check("GLB: longitud total", (d / "prueba_malla.glb").stat().st_size % 4 == 0)

# USD
from pxr import Usd, UsdGeom
stage = Usd.Stage.Open(str(d / "prueba.usda"))
check("USD: eje Z arriba", UsdGeom.GetStageUpAxis(stage) == UsdGeom.Tokens.z)
check("USD: metros", UsdGeom.GetStageMetersPerUnit(stage) == 1.0)
m = UsdGeom.Mesh(stage.GetPrimAtPath("/Escaneo/Malla"))
mp = np.array(m.GetPointsAttr().Get())
check("USD: malla", len(mp) == ref["vertices"]
      and len(m.GetFaceVertexIndicesAttr().Get()) == ref["triangles"] * 3)
un = np.array(m.GetNormalsAttr().Get())
check("USD: normales", len(un) == ref["vertices"] and np.abs(un - (mp - center)).max() < 2e-3)
check("USD: color de la malla", len(m.GetDisplayColorAttr().Get()) == ref["vertices"])
pts = UsdGeom.Points(stage.GetPrimAtPath("/Escaneo/NubeDePuntos"))
pp = np.array(pts.GetPointsAttr().Get())
check("USD: nube de puntos", len(pp) == ref["points"]
      and np.abs(np.linalg.norm(pp - center, axis=1) - 1).max() < 2e-3)

print()
if failures:
    print(f"{len(failures)} comprobaciones fallidas")
    sys.exit(1)
print("Todas las comprobaciones correctas")
