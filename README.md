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

El **margen adaptativo** requiere 2304 MiB de base. Mantiene los objetivos por categoría y permite admitir nuevas cargas en pasos de 128 MiB hasta 2560 MiB. Tras 45 muestras de calentamiento exige 10 muestras consecutivas con al menos 2560 MiB libres para el primer paso y 3584 MiB para el segundo. Si quedan menos de 2560 MiB de RAM libre, solo baja de 2560 a 2432 MiB cuando el nuevo límite deja al menos 64 MiB para reemplazos. Con menos de 1792 MiB libres o sin datos de RAM retira el margen de inmediato. Las páginas en uso se liberan normalmente.

En este modo, si quedan menos de 32 MiB en el espacio de streaming, se pide un nivel menos de detalle para texturas lejanas. Si persisten los rechazos con menos de 64 MiB de margen, se aplica también a la distancia intermedia. La banda más cercana conserva el detalle solicitado por el juego y el usuario. Cada diez muestras consecutivas sin rechazos y con 128 MiB libres se recupera un nivel de calidad. Para comparar con el comportamiento fijo, desactivá el margen y reiniciá.

En `logs/play.log.err` durante la partida y `logs/play.log` al salir, `stream detail` muestra las bandas solicitadas de menor a mayor detalle y cuántas se redujeron. `streamed mip events` cuenta solicitudes y cambios de textura por separado. Llegar a `mip0` indica la máxima resolución de esa cadena, sin identificar el objeto visible ni garantizar que el cuadro ya se haya presentado.

## Medir tiempos de cuadro

Ejecutá `target\rx6600\Medir MS.cmd` con el juego cerrado. Usa tus ajustes, guardados, caché y la protección de 500 MiB. Los tiempos de GPU suman trabajo extra. Usá el arranque normal para jugar y compará sesiones de medición en la misma escena.

Para reproducir la prueba de detalle en la RX 6600, configurá 1920 × 1080, 30 FPS, sombras dinámicas activadas, FSR y generación desactivados, tres hilos, streaming de 3072 MiB y margen adaptativo desactivado. Los valores iniciales del launcher siguen siendo los de la tabla. El perfil fijo de 3072 MiB puede dejar menos RAM libre y no usa el ajuste por distancia del modo adaptativo.

Cada medición crea una carpeta en `logs\ms-*`. El [analizador de cuadros](tools/frame-report/README.md) lee `play.log.err` durante la sesión o `play.log` al terminar. `ram-*.csv` registra la RAM disponible y la residente del juego. Durante la medición, `procesos-*.csv` toma una referencia inicial y vuelve a muestrear cuando quedan 2560 MiB o menos. Contiene nombres, identificadores y consumo de memoria de procesos locales. Revisá esos datos antes de compartirlos.

## Colaborar

Abrí un [issue](https://github.com/IsidroEmirPelli/FernetLarp/issues) o enviá un pull request a `main`. Incluí revisión, GPU, controlador, RAM, ajustes, escena, estado de caché y pasos de reproducción. Para investigar streaming, compará el mismo recorrido con y sin margen, y anotá RAM mínima, tiempos de cuadro y rechazos por minuto. Los rechazos pueden incluir reintentos del mismo recurso. Revisá los registros antes de compartir fragmentos y quitá rutas personales. No adjuntes volcados de memoria ni archivos del juego.

```powershell
cargo test --locked -p larp-gpu --lib
cargo test --locked -p larp-shader --lib --test shadow_tile_count
cargo test --locked -p larp --bin larp
powershell -NoProfile -ExecutionPolicy Bypass -File .\windows\launcher\test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\test-ram-guard.ps1
python -m unittest discover -s tools/frame-report
```

Para trabajar solo en la interfaz, ejecutá `windows\launcher\build.ps1`. La opción `FernetLarp.exe --preview` genera vistas previas sin iniciar el juego. Los registros se guardan en `target\rx6600\logs`.

## Procedencia

Basado en [LarpCity 5abf5e33](https://github.com/larpcity/larp/commit/5abf5e339654a07935ed4b27d3a696c1d3f61f0c) bajo [GPL-3.0-or-later](LICENSE). Se conservan [créditos y documentación](README-LarpCity.md). El conteo de sombras y su prueba proceden de [lysergia25, cambio eab552ed](https://github.com/larpcity/larp/commit/eab552ed5b1be104bc93aa27ed0525c599ad01df). La portada es una ilustración original generada para el launcher. FernetLarp es un proyecto independiente.
