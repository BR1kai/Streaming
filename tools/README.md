# Herramientas (no contienen nada secreto)

- `build_gate.py`: cifra la guía y los PDF. `GUIDE_PASSWORD=... python3 tools/build_gate.py <carpeta_fuente> <carpeta_salida>`
- `decrypt_guide.py`: recupera el index.html original de la guía a partir de la página publicada.
- `fetch_services.py`: lo ejecuta GitHub Actions cada día para bajar los datos de Services y cifrarlos.

Secrets del repositorio: `PCO_APP_ID`, `PCO_SECRET`, `GUIDE_PASSWORD`.
Variables opcionales: `PCO_SERVICE_TYPE` (por defecto «Domingo»), `PCO_SERVICE_TYPE_ID`.

## tools/vmix (se ejecuta en el PC de vMix)
`Sincronizar_vMix.bat` lee `http://127.0.0.1:8088/api` (solo lectura), guarda una instantánea y la compara con `esperado.json` (lo que dice la guía). `--adoptar` guarda lo leído como nuevo esperado tras revisar el informe.

## Documentos cifrados
`GUIDE_PASSWORD=... python3 tools/seal_doc.py origen.json docs/nombre.enc` cifra un documento para la pestaña Documentos. El JSON en claro no se sube: solo el `.enc` (carpeta `docs/`).

## Agente vMix (tools/vmix/agente.ps1)
Programa oculto del PC de vMix. Solo lee la API de vMix y solo actúa si vMix está abierto con el proyecto de `agente.json`. Compara con `esperado.json` (lo baja del repositorio), y manda el estado cifrado (gzip + AES-CBC + HMAC, clave derivada de la clave de la guía) al canal `gbcn-…` de ntfy.sh, que la guía lee en Pendientes. `Instalar_agente.bat` guarda la clave (cifrada para el usuario de Windows) y lo deja arrancando al inicio. `Detener_agente.bat` lo quita. `Estado_agente.bat` muestra su registro.

## Copiador de grabaciones del ATEM (tools/grabaciones, PC de escritorio)
`copiar_grabaciones.ps1` vigila el SSD del ATEM (`\\ATEM-Mini-Extreme-ISO\SSD_TV`), espera a que termine cada grabación y la copia (robocopy, verificada) a «Subidos Ordenador» en Google Drive. Busca el ATEM por nombre, `.local` o IP (campo `ip` de `grabaciones.json`, opcional), recuerda lo copiado en `copiadas.json` y registra en `copiar.log`. `Instalar_copiador.bat` lo deja oculto al iniciar sesión; `Probar_conexion_ATEM.bat` diagnostica la conexión; `Detener_copiador.bat` lo quita.

## App de bandeja (tools/app, PC de streaming)
`GuiaBCN.ps1` es el icono junto al reloj. Arranca y vigila el agente de vMix y el copiador de grabaciones, y tiene menú: Abrir la guía, Iniciar con el PC, Reiniciar servidor, Actualizar desde GitHub (solo 4 archivos, con comprobación de sintaxis), Ver registros y Cerrar todo. `Instalar_app.bat` quita los arranques sueltos anteriores y la deja arrancando con el PC; `Desinstalar_app.bat` lo deshace. El seguimiento de la escaleta lo calcula la guía con lo que manda el agente (`live.emi`: emisión en marcha, inicio, momento en que STREAMING entra en Program).
