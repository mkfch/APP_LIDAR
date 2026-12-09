# LiDAR Scanner (iPhone)

App nativa para iPhone (SwiftUI + ARKit) que usa el **sensor LiDAR** para escanear
habitaciones y objetos, genera una **nube de puntos con color** y la exporta para
trabajar con ella en **MicroStation**.

## Requisitos
- iPhone con LiDAR: iPhone 12 Pro / Pro Max o posterior (modelos **Pro**), o iPad Pro con LiDAR.
- iOS 16 o superior.

## Funciones
- **Modo Habitación**: hasta 5 m de profundidad, resolución de 1 cm.
- **Modo Objeto**: hasta 1,2 m de profundidad, resolución de 3 mm.
- Vista previa de la nube de puntos en tiempo real sobre la cámara.
- Solo se guardan los puntos con confianza alta y se eliminan los duplicados por vóxel.
- Exportación:
  | Formato | Uso |
  |---|---|
  | `.las` (LAS 1.2, XYZ + RGB) | **Recomendado.** En MicroStation se adjunta como nube de puntos (se convierte a POD). |
  | `.ply` (binario) | Para CloudCompare, MeshLab, Blender… |
  | `.xyz` (texto `x y z r g b`) | Formato universal de texto. |
  | `_malla.obj` | Malla de superficie reconstruida por el LiDAR. |
- Coordenadas en **metros** con **Z hacia arriba** (sistema de MicroStation).
- Los archivos se guardan en *Archivos › En mi iPhone › LiDAR Scanner* y se pueden
  enviar por AirDrop, correo, OneDrive…

## Consejos de escaneo
1. Mueve el iPhone despacio y de forma continua; evita giros bruscos.
2. Recorre la habitación a 1–3 m de las paredes; para objetos, rodéalos a 30–80 cm.
3. Con buena luz el color sale mejor (el LiDAR mide igual con poca luz).
4. Las superficies negras, brillantes o de cristal devuelven pocos puntos.

## Usar el escaneo en MicroStation
- **Nube de puntos (.las)**: pestaña *Reality Modeling* › *Point Clouds* › *Attach*
  y selecciona el `.las`. MicroStation lo convierte a `.pod` y lo adjunta.
- **Malla (.obj)**: *File › Import* (u *Open*) y selecciona el `.obj`.
- Las unidades del archivo son metros; ajusta las unidades de trabajo del DGN si hace falta.

## Compilar e instalar
El proyecto se genera con [XcodeGen](https://github.com/yonaskolb/XcodeGen) a partir de `project.yml`.

### Opción A: con un Mac
```bash
brew install xcodegen
xcodegen generate
open LidarScanner.xcodeproj
```
En Xcode: selecciona el target *LidarScanner* › *Signing & Capabilities* › elige tu
equipo (vale un Apple ID gratuito) y cambia el *Bundle Identifier* si da conflicto.
Conecta el iPhone, actívale el *Modo desarrollador* y pulsa ▶︎.

### Opción B: sin Mac (GitHub Actions + TestFlight)
El workflow `.github/workflows/build.yml` ya compila la app en un Mac en la nube
en cada push. Para instalarla vía TestFlight hace falta una cuenta de Apple
Developer (99 $/año) y añadir sus certificados como *secrets* del repositorio.

## Estructura
```
project.yml                     Definición del proyecto (XcodeGen)
LidarScanner/
  LidarScannerApp.swift         Punto de entrada
  ContentView.swift             Interfaz (cámara AR, controles, exportación)
  ScanSession.swift             Sesión ARKit y conversión profundidad → puntos 3D
  PointCloud.swift              Almacenamiento de la nube con filtrado por vóxel
  Exporter.swift                Exportadores LAS / PLY / XYZ / OBJ
```

## Licencia
MIT: puedes usar, modificar y distribuir este código libremente. Ver [LICENSE](LICENSE).
