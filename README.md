# FernetLarp

Variante comunitaria de LarpCity para Windows x64. El launcher incluye un único perfil, **Key Lento**, orientado a la Radeon RX 6600 de 8 GB. El equipo de referencia tiene un Ryzen 5 5600 y 24 GB de RAM. Es una versión experimental.

![Ilustración de FernetLarp](windows/launcher/coast.png)

## Compilar en Windows

Instalá Git, Rust con rustup, Visual Studio 2022 Build Tools con **Desarrollo para el escritorio con C++**, el SDK de Windows con `dxc.exe` y .NET Framework 4.8 con WPF. Rustup lee la versión de `rust-toolchain.toml`.

```powershell
git clone https://github.com/IsidroEmirPelli/FernetLarp.git
cd FernetLarp
cargo build --locked --release -p larp
```

Para jugar necesitás tu propia instalación y las dependencias de un runtime FULL de LarpCity para Windows AMD compatible con v1.3.0-amd. Reemplazá la ruta por la carpeta del runtime que contiene `bin`. [Guía de dependencias](docs/setup-and-quickstart.md).

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Preparar-RX6600.ps1 -Runtime "D:\Larp"
.\target\rx6600\FernetLarp.exe
```

Elegí **Configurar** y seleccioná el ejecutable de tu instalación. Después pulsá **Jugar**. El primer inicio prepara la caché local. El repo no distribuye el juego, guardados, DLL, SDK, cachés ni ejecutables compilados. El nombre del perfil no desbloquea una misión. El punto de inicio depende de tus guardados.

## Ajustes

Usá las flechas y pulsá **Guardar ajustes**. Los cambios se aplican en el próximo inicio. **Restablecer** recupera los valores iniciales en pantalla. Para confirmarlos, guardalos. El perfil se conserva en `target\rx6600\options.ini`.

| Control | Valor inicial |
|---|---|
| Resolución | 1920 × 1080 |
| Límite de FPS | 30 |
| Escalado FSR | Rendimiento |
| Generación de cuadros | Desactivada |
| Sombras dinámicas RT | Desactivadas, solo para objetos en movimiento |
| Hilos de compilación | Automático, se puede elegir entre 1 y 8 |
| Streaming de texturas y geometría | 2304 MiB |
| Margen adaptativo | Desactivado |

El launcher cierra la sesión si quedan 500 MiB o menos de RAM física. En la PC de referencia se observaron dos apagados de causa desconocida en versiones anteriores. La protección de RAM no previene fallos eléctricos ni del controlador gráfico.

El **margen adaptativo** requiere 2304 MiB de base. Mantiene los objetivos por categoría y permite admitir nuevas cargas en pasos de 128 MiB hasta 2560 MiB. Tras 45 muestras de calentamiento exige 10 muestras consecutivas con al menos 2560 MiB libres para el primer paso y 3584 MiB para el segundo. Reduce el margen debajo de 2560 MiB y lo quita debajo de 1792 MiB. Las páginas que ya se usan se liberan normalmente. No garantiza que desaparezcan los parpadeos.

## Colaborar

Abrí un [issue](https://github.com/IsidroEmirPelli/FernetLarp/issues) o enviá un pull request a `main`. Incluí revisión, GPU, controlador, RAM, ajustes, escena, estado de caché y pasos de reproducción. Para investigar streaming, compará el mismo recorrido con y sin margen, y anotá RAM mínima, tiempos de cuadro y rechazos por minuto. Los rechazos pueden incluir reintentos del mismo recurso. Revisá los registros antes de compartir fragmentos y quitá rutas personales. No adjuntes volcados de memoria ni archivos del juego.

```powershell
cargo test --locked -p larp-gpu --lib
cargo test --locked -p larp-shader --lib --test shadow_tile_count
cargo test --locked -p larp --bin larp
powershell -NoProfile -ExecutionPolicy Bypass -File .\windows\launcher\test.ps1
```

Para trabajar solo en la interfaz, ejecutá `windows\launcher\build.ps1`. La opción `FernetLarp.exe --preview` genera vistas previas sin iniciar el juego. Los registros se guardan en `target\rx6600\logs`.

## Procedencia

Basado en [LarpCity 5abf5e33](https://github.com/larpcity/larp/commit/5abf5e339654a07935ed4b27d3a696c1d3f61f0c) bajo [GPL-3.0-or-later](LICENSE). Se conservan [créditos y documentación](README-LarpCity.md). El conteo de sombras y su prueba proceden de [lysergia25, cambio eab552ed](https://github.com/larpcity/larp/commit/eab552ed5b1be104bc93aa27ed0525c599ad01df). La portada es una ilustración original generada para el launcher. FernetLarp es un proyecto independiente.
