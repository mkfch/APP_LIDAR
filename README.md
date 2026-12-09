# LiDAR Scanner (iPhone)

App nativa para iPhone (SwiftUI + ARKit) que usa el **sensor LiDAR** para escanear
habitaciones y objetos, genera una **nube de puntos con color** y la exporta para
trabajar con ella en **MicroStation**.

## Requisitos
- iPhone con LiDAR: iPhone 12 Pro / Pro Max o posterior (modelos **Pro**), o iPad Pro con LiDAR.
- iOS 16 o superior.
- Para compilar: un Mac con Xcode 16 o superior y [XcodeGen](https://github.com/yonaskolb/XcodeGen).
  Sin Mac, ver la opción B más abajo.

## Funciones
- **Modo Habitación**: hasta 5 m de profundidad, resolución de 1 cm.
- **Modo Objeto**: hasta 1,2 m de profundidad, resolución de 3 mm.
- Vista previa de la nube de puntos en tiempo real sobre la cámara.
- Solo se guardan los puntos con confianza alta y se eliminan los duplicados por vóxel.
- Exportación:
  | Formato | Contenido | Para |
  |---|---|---|
  | `.las` (LAS 1.2, XYZ + RGB) | Nube de puntos | **MicroStation** (*Reality Modeling › Point Clouds › Attach*), Unreal Engine 5 (plugin *LiDAR Point Cloud*), CloudCompare |
  | `.e57` (ASTM E57) | Nube de puntos | **MicroStation**, Recap, Revit, CloudCompare, UE5 |
  | `_malla.obj` | Malla con color y normales | MicroStation (*File › Import*); en Blender, ver abajo |
  | `_malla.glb` (glTF 2.0) | Malla con color y normales | **Blender** y **Unreal Engine 5** (formato recomendado) |
  | `.usda` (USD) | Malla + nube de puntos | **Blender** (UE5 no muestra la nube de un USD) |
  | `.ply` | Nube de puntos | Blender, CloudCompare, MeshLab |
  | `.xyz` | Nube en texto `x y z r g b` | Universal |
- La malla de superficie del LiDAR se colorea con los colores de la nube capturada.
- Coordenadas en **metros**. Todos los formatos usan **Z hacia arriba** excepto GLB,
  que usa Y arriba como define el estándar glTF (Blender y UE5 lo convierten solos).
- Por defecto el escaneo se exporta con el **suelo en altura 0** y centrado en planta en
  el origen, para que aparezca apoyado en el suelo al abrirlo en Blender o UE5. Para
  conservar las coordenadas originales de ARKit (por ejemplo, al alinear varios escaneos),
  desactiva *Suelo en altura 0 y centrado* al exportar.
- Los archivos se guardan en *Archivos › En mi iPhone › LiDAR Scanner* y se pueden
  enviar por AirDrop, correo, OneDrive…

## Consejos de escaneo
1. Mueve el iPhone despacio y de forma continua; evita giros bruscos.
2. Recorre la habitación a 1–3 m de las paredes; para objetos, rodéalos a 30–80 cm.
3. Con buena luz el color sale mejor (el LiDAR mide igual con poca luz).
4. Las superficies negras, brillantes o de cristal devuelven pocos puntos.

## Usar el escaneo en Blender
- **Malla (.glb, recomendado)**: *File › Import › glTF 2.0*. El color por vértice se
  conecta al material automáticamente.
- **Malla (.obj)**: *File › Import › Wavefront (.obj)* con **Up Axis = Z** y
  **Forward Axis = Y**. Con los valores por defecto (Y arriba) la malla aparece tumbada 90°.
- **Nube de puntos (.ply)**: *File › Import › Stanford PLY* (los ejes por defecto ya son
  Z arriba). Se importa como vértices sueltos; para verlos como puntos usa Geometry Nodes
  (*Mesh to Points*).

## Usar el escaneo en Unreal Engine 5
- **Malla (.glb)**: arrástrala al *Content Browser*. UE5 pasa de metros a centímetros y
  de Y arriba a Z arriba por su cuenta. En las opciones de importación, pon
  *Vertex Color Import Option* en **Replace**.
- El material que crea UE5 no usa el color por vértice: crea un material con un nodo
  **Vertex Color** conectado a **Base Color** y asígnalo a la malla.
- **Nube de puntos (.las / .e57)**: activa el plugin *LiDAR Point Cloud* y arrastra el
  archivo al *Content Browser*.
- No uses el OBJ en UE5: no lleva unidades y UE lo interpreta en centímetros
  (sale 100 veces más pequeño).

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

## Hoja de ruta
- [x] Nube de puntos con color, exportación LAS / PLY / XYZ / OBJ
- [x] **Fase 1:** E57, malla con color, GLB y USD para Blender y Unreal Engine 5
- [ ] **Fase 2:** planos de habitaciones con RoomPlan (paredes, puertas, ventanas)
- [ ] **Fase 3:** puntos de control, limpieza de la nube, guardar y retomar escaneos
- [ ] **Fase 4:** envío directo por Wi-Fi a Blender y Unreal Engine 5

## Pruebas
Cada push compila la app y ejecuta `Tests/ExportSmokeTest`, que genera una nube
y una malla sintéticas, las exporta a todos los formatos y las valida con lectores
independientes (laspy, libE57Format, plyfile, pygltflib y la librería USD de Pixar).

## Estructura
```
project.yml                     Definición del proyecto (XcodeGen)
LidarScanner/
  LidarScannerApp.swift         Punto de entrada
  ContentView.swift             Interfaz (cámara AR, controles, exportación)
  ScanSession.swift             Sesión ARKit y conversión profundidad → puntos 3D
  PointCloud.swift              Nube con filtrado por vóxel y búsqueda de color
  MeshBuilder.swift             Malla de ARKit -> malla coloreada
  Export/                       Exportadores (sin dependencias de ARKit)
    Exporter.swift              Orquestador + LAS / PLY / XYZ
    E57Writer.swift             ASTM E57
    MeshWriters.swift           OBJ / GLB / USD
    ExportFrame.swift           Origen de exportación (suelo en 0, centrado)
Tests/
  ExportSmokeTest/main.swift    Genera datos sintéticos y los exporta
  validate_exports.py           Valida cada formato con lectores independientes
```

## Licencia
MIT: puedes usar, modificar y distribuir este código libremente. Ver [LICENSE](LICENSE).
