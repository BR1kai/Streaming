# Chat de la guía (Worker de Cloudflare)

El chat de «Ayuda e ideas» necesita este mini servidor para hablar con Claude sin dejar la clave de API dentro de la página.

1. En https://console.anthropic.com crea una clave de API y **pon un límite de gasto mensual bajo** (Settings > Limits).
2. En https://dash.cloudflare.com > Workers y Pages > Create > Worker. Ponle un nombre (por ejemplo `guia-bcn-chat`) y despliégalo.
3. Edit code: borra lo que haya y pega el contenido de `chat.js`. Deploy.
4. Settings > Variables and Secrets > Add, tipo **Secret**:
   - `ANTHROPIC_API_KEY`: tu clave de API.
   - `CHAT_TOKEN`: el token que enseña la guía en Ayuda e ideas > «Configurar el chat».
5. Copia la URL del Worker (`https://guia-bcn-chat.<tu-cuenta>.workers.dev`) y pégala en esa misma pantalla de la guía.

Solo contesta a peticiones que vienen de `https://br1kai.github.io` y que llevan el token. Si cambias de dominio, cambia `ORIGEN` en `chat.js`.
