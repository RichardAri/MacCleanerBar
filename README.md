# MacCleanerBar

App nativa de barra de menús para macOS 13+ en Apple Silicon. Muestra qué programas de terceros arrancan con el sistema, permite cerrarlos o desactivarlos, y tiene un monitor de CPU, RAM, GPU y disco.

No usa Python, Electron ni dependencias externas. No envía datos a Internet. Todo el código es Swift y se compila con las Command Line Tools.

## Descargar

La forma más rápida de instalar la app es descargar el compilado desde **[Releases](../../releases/latest)**.

1. Abre la página de Releases y descarga el zip de la última versión, por ejemplo `MacCleanerBar-1.2.0.zip`. El número sube con cada versión.
2. Descomprime el zip y arrastra `MacCleanerBar.app` a **Aplicaciones**.
3. Ábrela. La primera vez, macOS puede bloquearla: haz clic derecho sobre la app, elige **Abrir** y confirma.
4. Si macOS dice que la app está dañada, quita la cuarentena desde la Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/MacCleanerBar.app
open /Applications/MacCleanerBar.app
```

La app no está notarizada. macOS pide ese paso extra a cualquier app descargada que no venga de la App Store ni lleve firma de un desarrollador registrado.

Requisitos: macOS 13 (Ventura) o superior en un Mac con Apple Silicon (M1 o posterior).

## Compilar desde el código

Necesitas las Command Line Tools de Apple. No hace falta Xcode.

```bash
xcode-select --install
make build
open dist/MacCleanerBar.app
```

`make build` crea `dist/MacCleanerBar.app`. Para generar el zip que se publica en Releases:

```bash
make release
```

Queda en `dist/MacCleanerBar-<versión>.zip`. `scripts/build_menubar.sh` usa `swiftc` de las Command Line Tools. El Makefile también acepta `make test`, `make dump` y `make clean`.

Si hay una copia de MacCleanerBar abierta, el script la cierra antes de compilar y lo avisa. Si no, la barra seguiría con la versión anterior. Vuelve a abrir la app al terminar.

### Publicar una versión

El workflow `.github/workflows/release.yml` compila y sube el zip a GitHub Releases. Para publicar, sube el número de versión en `Resources/Info.plist` y empuja una etiqueta:

```bash
git tag v1.2.0
git push origin v1.2.0
```

También se puede lanzar a mano desde la pestaña **Actions** del repositorio.

### Firma estable y Acceso Total al Disco

La app se firma ad-hoc por omisión. macOS ata el permiso **Acceso Total al Disco** a la firma, así que una firma ad-hoc obliga a conceder el permiso en cada compilación.

Para evitarlo, crea una identidad local una sola vez:

```bash
./scripts/make_signing_cert.sh
CODESIGN_IDENTITY="MacCleanerBar Dev" ./scripts/build_menubar.sh
```

`scripts/make_signing_cert.sh` crea el certificado, lo importa y lo marca como de confianza para firma de código en tu cuenta. No necesita contraseña de administrador. Después, el permiso se mantiene entre compilaciones, porque la app siempre lleva la misma identidad.

## Monitor en la barra

La barra superior muestra cuatro mini gráficos en tiempo real: CPU (naranja), RAM (morado), GPU (verde) y disco (azul).

Al abrir el panel, la pestaña **Monitor** muestra cuatro gráficos de los últimos 120 segundos:

| Métrica | Fuente |
|---|---|
| CPU | `host_statistics` (Mach) |
| RAM | `host_statistics64` + presión del sistema |
| GPU | `IOKit` → `IOAccelerator` |
| Disco | espacio del volumen de arranque |

Un solo temporizador de 1 segundo con margen de 200 ms. Sin procesos hijos y sin red.

### Configurar la barra

En la pestaña **Monitor**, pulsa el botón de opciones de la barra (tres líneas). El menú permite:

- Elegir qué métricas se muestran: CPU, RAM, GPU y disco. Siempre queda al menos una.
- Mostrar u ocultar iconos.
- Mostrar u ocultar nombres (CPU, RAM, GPU, disco).
- Mostrar u ocultar los gráficos.
- Mostrar u ocultar los números.
- Elegir el color de cada métrica. CPU, RAM, GPU y disco tienen un color propio; el menú «Color de cada métrica» abre una lista con nueve colores por métrica. Se guarda con el resto de las opciones.

Ejemplo: solo CPU y solo el número. Apaga iconos, nombres y gráficos, y deja activa solo CPU. La barra muestra «15 %».

Las opciones se guardan y siguen activas después de cerrar la app.

## Qué muestra

- Agentes de usuario (`~/Library/LaunchAgents`).
- Agentes del sistema (`/Library/LaunchAgents`).
- Daemons (`/Library/LaunchDaemons`).
- Elementos de inicio modernos, leídos con `sfltool dumpbtm`.

Solo aparecen elementos de terceros. Los de Apple se ocultan y están protegidos.

La lista se agrupa por tipo. Dentro de cada grupo se ordena por memoria. Cada fila indica el estado, la memoria, la CPU y una frase que explica qué hace.

### Ver las apps que se abren al iniciar sesión

macOS guarda esas apps en una base protegida. Sin **Acceso Total al Disco** la app no puede leerlas, y `sfltool` pide contraseña. Por eso la app solo llama a `sfltool` cuando ya tiene el permiso.

1. Abre **Ajustes del Sistema → Privacidad y Seguridad → Acceso Total al Disco**.
2. Pulsa **+** y elige `dist/MacCleanerBar.app`, o arrastra la app a la lista.
3. Activa el interruptor de MacCleanerBar.
4. Vuelve al panel y pulsa **Reintentar**.

## Acciones

| Acción | Permiso |
|---|---|
| Cerrar ahora (SIGTERM) y forzar cierre (SIGKILL) | ninguno |
| Desactivar o reactivar agentes de usuario | ninguno |
| Desactivar o reactivar agentes y daemons del sistema | contraseña de administrador |
| Abrir Ajustes de inicio de macOS | ninguno |

Nada se ejecuta con un solo clic: siempre hay una confirmación, y el comando exacto se muestra antes de pedir la contraseña. Cada cambio se guarda en:

```
~/Library/Application Support/MacCleanerBar/cambios-inicio.json
```

Se puede ver desde el botón «Cambios guardados».

Antes de enviar una señal, la app comprueba que el número de proceso sigue siendo el mismo proceso. Así no cierra un programa distinto que reutilizó el número.

## Desinstalar

La pestaña **Desinstalar** lista las apps de `/Applications` y `~/Applications`. Las apps de Apple no aparecen.

Cada fila muestra el peso total de la app: el bundle y todos los archivos que deja. El número aparece con «…» mientras se mide, porque se calcula en segundo plano. Un «—» significa que macOS no deja leer esos archivos sin contraseña.

La búsqueda de archivos es estricta: usa el bundle ID completo, el prefijo del fabricante (`com.fabricante.*`) o el nombre exacto. Ya no compara subcadenas, así que «Docker» no coincide con «MyDockerTool».

### Eliminar todo un fabricante

Muchas apps dejan una parte de sí mismas con otro nombre. Ejemplo: FortiClient deja `FortiClientUninstaller.app`, la carpeta `/Library/Application Support/Fortinet`, una extensión de sistema y varios recibos.

Para esos casos activa **Todo el fabricante** después de elegir la app. La búsqueda usa las palabras del fabricante (por ejemplo `fortinet` y `forticlient`) y añade:

- Las demás apps del mismo fabricante.
- Sus carpetas y archivos en `~/Library` y `/Library`.
- Sus agentes y daemons de inicio.
- Sus extensiones de sistema y antiguas.
- Sus recibos de instalación.

La palabra debe estar completa o empezar un componente del bundle ID. Un nombre parecido no basta: `Fortissimo` o `Fortitude` no coinciden, y `MyDockerTool` tampoco entra en Docker. Un guion tampoco es límite: `docker-compose` queda fuera. Las apps hermanas y las extensiones aparecen sin marcar.

La vista previa muestra cada ruta y el comando de administrador. La app cierra antes los procesos que usan esos archivos. «Todo» y «Nada» seleccionan o quitan la selección entera.

- Los archivos del usuario van a la Papelera.
- Los del sistema piden la contraseña de administrador.
- Los recibos se quitan con `pkgutil --forget`.
- Las extensiones de sistema se quitan con `systemextensionsctl uninstall`.
- Las extensiones antiguas de `/Library/Extensions` aparecen sin seleccionar por defecto.

Para borrar otra app, macOS pide la contraseña de administrador y además el permiso **Gestión de apps**. Si falta, el primer intento puede fallar: el panel sigue abierto, muestra el motivo y ofrece el botón **Abrir Ajustes**. Activa MacCleanerBar en Ajustes del Sistema > Privacidad y Seguridad > Gestión de apps y repite la eliminación. El permiso se mantiene mientras la app no cambie de firma; al recompilar, macOS puede pedirlo otra vez.
- Las rutas del sistema (`/System`, `/usr`, `/private/var`…) nunca se borran con `rm`.
- Las carpetas del sistema con permiso de administrador se borran con `rm -rf` después de pedir la contraseña.

La app muestra la lista de rutas y el comando exacto antes de borrar.

Si macOS no deja quitar una extensión de sistema, apágala en **Ajustes del Sistema → General → Inicios y extensiones**, o desactiva la extensión de red, y vuelve a intentarlo.

## Espacio

La pestaña **Espacio** muestra cuánto disco queda y qué se puede liberar. Cada grupo viene marcado menos la Papelera, que hay que elegir.

- **Cachés de desarrollo**: descargas de Homebrew, pnpm, npm, bun y `~/.cache`.
- **Actualizaciones descargadas**: instaladores viejos de apps ya actualizadas.
- **Modelo de IA de Chrome**: se vuelve a bajar si Chrome lo necesita.
- **Datos de compilación de Xcode**: se generan otra vez al compilar.
- **Contenedores sin usar (Podman)**: quita imágenes y volúmenes que ningún contenedor usa y compacta la máquina virtual. Los contenedores que usas se quedan.
- **Papelera**: la vacía para siempre. No se puede deshacer.

Las medidas llegan una a una, así que una carpeta grande no bloquea el panel. La búsqueda de archivos grandes y de carpetas pesadas se guarda unos minutos: al volver a la pestaña no se recorre otra vez tu carpeta personal. El botón de recargar la borra y vuelve a medir.

Los archivos grandes se piden a Spotlight, que ya leyó el disco: la respuesta tarda una fracción de segundo. Si Spotlight está apagado o no puede contestar, la app recorre las carpetas, que es más lento pero siempre funciona. Antes de borrar, la app muestra la lista y pide confirmación. Solo vacía carpetas dentro de tu carpeta personal.

### Archivos grandes

Debajo de los grupos aparece **Archivos grandes**: tus archivos de más de 100 MB, ordenados del más pesado al más ligero. Se buscan en tu carpeta personal y se deja fuera `~/Library`, porque los grupos de arriba ya cubren cachés, modelos y contenedores. Los archivos ocultos tampoco aparecen.

Ninguno viene marcado: son tus archivos. Los que marques van a la Papelera, no se borran para siempre. El espacio se libera cuando vacías la Papelera, así que el aviso final dice cuántos archivos se movieron.

Después de mover archivos, el panel muestra un botón **Restaurar** para devolverlos a su sitio. La app apunta dónde quedó cada uno, así que también sirve si cerraste el panel y lo abriste más tarde. Un archivo que ya existe en el lugar de origen no se pisa: queda en la Papelera.

### Carpetas pesadas

Debajo aparece **Carpetas pesadas de tu carpeta personal**: las carpetas de primer nivel que pasan de 100 MB, de la más pesada a la más liviana. `~/Library` y `~/Applications` no aparecen: la primera ya está en los grupos y la segunda se quita desde Desinstalar. Las carpetas ocultas y los enlaces tampoco aparecen.

Ninguna viene marcada. Si marcas una, se mueve **entera** a la Papelera, con todo su contenido. La confirmación muestra su nombre y su peso antes de hacer nada.

Cada carpeta tiene un triángulo. Ábrelo para ver qué ocupa más dentro: subcarpetas y archivos de más de 1 MB, del más pesado al más ligero. Puedes seguir abriendo carpetas, y el título muestra dónde estás (`Carpetas pesadas › Documents › GitHub`). Ahí marcas solo lo que quieras mover. **‹ Volver** sube un nivel.

Lo que marques dentro se suma al botón. Al volver arriba, una nota **También marcado** recuerda lo que elegiste en otras carpetas. Si marcas una carpeta y algo de dentro, solo se mueve la de fuera: el contenido ya va con ella.

## Teclado y accesibilidad

- `⌘1`, `⌘2`, `⌘3`, `⌘4`: cambia de pestaña.
- `⌘W`: cierra el panel.
- `⌘Q`: cierra la app.

El panel se cierra al tocar otra ventana, menos mientras mide, confirma o limpia. En ese rato queda abierto para que el trabajo no se corte a la mitad. Con `⌘W` o con el icono de la barra lo cierras igual.

La barra de menús tiene etiqueta y valor de accesibilidad. Los botones con solo icono tienen descripción.

## Límites

- Sin **Acceso Total al Disco**, la app muestra los elementos de `launchd` y un aviso.
- No borra archivos del sistema sin confirmación y contraseña.
- No desinstala apps de Apple.
- Los daemons del sistema pueden volver al reiniciar si otra app los instala de nuevo.
- La app no está notarizada. Para distribuirla a otros Macs, firma con un certificado de desarrollador y notarízala.
- La CPU de cada proceso es tiempo de CPU sobre tiempo real: cuatro núcleos llenos dan 400 %. El tope es el número de núcleos × 100.

## Prueba en la terminal

```bash
make dump
```

Imprime la misma lista que el panel, sin abrir la interfaz. Si añades una ruta, también escribe el informe en ese archivo:

```bash
dist/MacCleanerBar.app/Contents/MacOS/MacCleanerBar --dump-inicio /tmp/inicio.txt
```

Es útil para comprobar el permiso Acceso Total al Disco, porque la app abierta con `open` no tiene terminal.

Para ver las opciones actuales de la barra:

```bash
dist/MacCleanerBar.app/Contents/MacOS/MacCleanerBar --dump-barra
```

Para ver el menú de opciones y para elegir un color sin usar el ratón:

```bash
dist/MacCleanerBar.app/Contents/MacOS/MacCleanerBar --menu-barra
dist/MacCleanerBar.app/Contents/MacOS/MacCleanerBar --color-barra cpu red
```

Los dos usan el mismo menú y las mismas acciones que el botón del panel.

Para ver lo que ofrece la pestaña Espacio y cuánto puede liberar:

```bash
dist/MacCleanerBar.app/Contents/MacOS/MacCleanerBar --dump-espacio
```

## Pruebas

```bash
make test
```

`scripts/test.sh` compila el código con un ejecutor de pruebas propio, sin dependencias ni SwiftPM. Las pruebas cubren el citado de comandos, los parsers de `launchctl` y `sfltool`, la coincidencia estricta de archivos y las rutas protegidas. GitHub Actions ejecuta las pruebas y compila la app en cada cambio.

## Estructura

```
Sources/MacCleanerBar/   Código Swift
Resources/               Info.plist, icono y traducciones
scripts/                 Compilación, pruebas y certificado local
Tests/                   Ejecutor de pruebas
```
